// OiOi Earth Watch · the live data store: polling per visible layer, cache-first cold start,
// background pause, incremental versions for the map renderer.
// Two modes: with a Worker URL configured it reads the Worker's API; without one (the 1.0 default)
// it reads each public source directly through DirectClient (EarthWatchCore/DirectSources.swift).
// Copyright (c) 2026 Lixin Yin. MIT License.

import Foundation
import Observation
import EarthWatchCore

struct LayerStatus: Equatable {
    var updatedAt: Date?
    var source: String?
    var isLoading = false
    var isStale = false
    var failed = false
}

@MainActor
@Observable
final class LiveData {
    // MARK: published data
    private(set) var ships: [Int: Vessel] = [:]
    private(set) var naval: [Int: Vessel] = [:]
    private(set) var satellites: SatelliteField?
    private(set) var quakes: [Earthquake] = []
    private(set) var incidents: [Incident] = []
    private(set) var channels: [LiveChannel] = []
    private(set) var cameras: [TrafficCamera] = []
    private(set) var seaLanes: [LineFeature] = []
    private(set) var airLanes: [LineFeature] = []
    private(set) var status: [LayerID: LayerStatus] = [:]

    /// Bumped whenever a layer's content changes; the renderer compares against what it drew.
    private(set) var versions: [LayerID: Int] = [:]
    /// Ship-level diff of the last update (lets the renderer patch only what changed).
    private(set) var lastShipDiff = SnapshotDiff<Int>(added: [], removed: [], changed: [])

    // MARK: inputs
    private var enabled: Set<LayerID> = []
    private var viewport: GeoBounds = .world
    private var active = true
    private var tasks: [LayerID: Task<Void, Never>] = [:]
    private let api: APIClient?
    private let direct = DirectClient()
    private let cache: SnapshotCache
    /// Direct mode: Digitraffic AIS positions merged with static vessel data, short tracks for lanes.
    private var shipStore = ShipStore()
    private var aisMetaLoadedAt: Date?
    private var lanesBuiltAt: Date?

    var serverEnabled: Bool { api != nil }

    init(api: APIClient? = APIClient.shared, cache: SnapshotCache = .shared) {
        self.api = api
        self.cache = cache
    }

    // MARK: lifecycle

    /// Cold start: draw the last snapshot immediately, then refresh in the background.
    func warmStart() async {
        if let env = await cache.load("ships", as: ShipSnapshot.self) { applyShips(env, fromCache: true) }
        if let env = await cache.load("naval", as: ShipSnapshot.self) { naval = Dictionary(env.data.ships.map { ($0.mmsi, $0) }, uniquingKeysWith: { $1 }); bump(.sdk_naval, env, cache: true) }
        if let env = await cache.load("satellites", as: SatelliteCatalog.self) { await applySatellites(env, cache: true) }
        if let env = await cache.load("earthquakes", as: QuakeList.self) { quakes = env.data.quakes; bump(.earthquakes, env, cache: true) }
        if let env = await cache.load("incidents", as: IncidentList.self) { incidents = env.data.events; bump(.global_incidents, env, cache: true) }
        if let env = await cache.load("channels", as: ChannelList.self) { channels = env.data.channels; bump(.live_news, env, cache: true) }
        if let env = await cache.load("cameras", as: CameraList.self) { cameras = env.data.cameras; bump(.cctv, env, cache: true) }
        if let env = await cache.load("sea-lanes", as: LineCollection.self) { seaLanes = env.data.features; bump(.sdk_sea, env, cache: true) }
        if serverEnabled, let env = await cache.load("air-lanes", as: LineCollection.self) { airLanes = env.data.features; bump(.sdk_air, env, cache: true) }
        if !serverEnabled {
            if let env = await cache.load("ais-meta", as: [String: AISMeta].self) {
                shipStore.setMeta(Dictionary(uniqueKeysWithValues: env.data.compactMap { k, v in Int(k).map { ($0, v) } }))
                if Date().timeIntervalSince(env.updatedAt) < 24 * 3600 { aisMetaLoadedAt = env.updatedAt }
            }
            // Seed the store with the cached snapshot so the next Digitraffic call is incremental.
            shipStore.merge(Array(ships.values))
        }
        if channels.isEmpty { let env = direct.channels(); channels = env.data.channels; bump(.live_news, env) }
    }

    func setEnabled(_ layers: Set<LayerID>) {
        var wanted = layers.subtracting([.day_night, .cctv_previews, .flights])   // flights: FlightService
        if !serverEnabled { wanted.subtract(LayerCatalog.serverOnly) }
        guard wanted != enabled else { return }
        enabled = wanted
        reschedule()
    }

    func setViewport(_ b: GeoBounds) {
        let changed = !b.padded(by: 0).contains(viewport.center) || abs((b.north - b.south) - (viewport.north - viewport.south)) > 2
        viewport = b
        // Ships are bbox-scoped: refetch soon after the camera settles somewhere new.
        if changed, enabled.contains(.maritime) {
            if serverEnabled { restart(.maritime, delay: 0.4) } else { reapplyDirectShips() }
        }
    }

    /// Foreground/background (and Low Power → slower polling) — from FrameConditions.
    func setActive(_ isActive: Bool) {
        guard isActive != active else { return }
        active = isActive
        reschedule()
    }

    func refreshAll() { reschedule(force: true) }

    // MARK: scheduling

    private func reschedule(force: Bool = false) {
        for (id, t) in tasks where !enabled.contains(id) || !active || force { t.cancel(); tasks[id] = nil }
        guard active else { return }
        for id in enabled where tasks[id] == nil { restart(id, delay: 0) }
    }

    /// Refresh interval. Direct mode polls Digitraffic no faster than every 30 s.
    private func interval(_ id: LayerID) -> TimeInterval {
        // Satellites from a fallback list (CelesTrak unreachable): try CelesTrak again within the hour.
        if id == .satellites, let src = status[.satellites]?.source, !src.hasPrefix(SourceName.celestrak) { return 3600 }
        let every = LayerCatalog.spec(id).refresh ?? 3600
        return serverEnabled ? every : max(every, id == .maritime || id == .sdk_naval ? 30 : every)
    }

    private func restart(_ id: LayerID, delay: TimeInterval) {
        tasks[id]?.cancel()
        // Don't re-download what the disk cache already holds fresh (CelesTrak in particular asks
        // clients not to fetch the same data more often than needed).
        var first = delay
        if delay == 0, let s = status[id], let at = s.updatedAt, !s.failed {
            let age = Date().timeIntervalSince(at)
            let every = interval(id)
            if every >= 600, age >= 0, age < every { first = every - age }
        }
        tasks[id] = Task { [weak self] in
            if first > 0 { try? await Task.sleep(for: .seconds(first)) }
            while !Task.isCancelled {
                guard let self else { return }
                await self.load(id)
                try? await Task.sleep(for: .seconds(self.interval(id)))
            }
        }
    }

    private func load(_ id: LayerID) async {
        status[id, default: LayerStatus()].isLoading = true
        defer { status[id, default: LayerStatus()].isLoading = false }
        do {
            if let api { try await loadFromWorker(id, api) } else { try await loadDirect(id) }
            status[id, default: LayerStatus()].failed = false
        } catch {
            // Keep showing the last snapshot, marked stale; the next tick retries.
            status[id, default: LayerStatus()].failed = true
            status[id, default: LayerStatus()].isStale = true
        }
    }

    // MARK: direct mode (no Worker)

    private func loadDirect(_ id: LayerID) async throws {
        switch id {
        case .maritime, .sdk_naval, .sdk_sea:
            try await pullAIS()
            let now = Date()
            let env = Envelope(updatedAt: now, source: SourceName.digitraffic, data: ShipSnapshot(ships: []))
            switch id {
            case .maritime:
                let snap = shipStore.snapshot(in: viewport.padded(by: 0.25))
                applyShips(Envelope(updatedAt: now, source: env.source, data: ShipSnapshot(ships: snap)), fromCache: false)
                await cache.store(Envelope(updatedAt: now, source: env.source, data: ShipSnapshot(ships: snap)), as: "ships")
            case .sdk_naval:
                naval = Dictionary(shipStore.naval.map { ($0.mmsi, $0) }, uniquingKeysWith: { $1 })
                bump(.sdk_naval, env)
            default:
                // Lanes from tracks the app has seen itself (Baltic); rebuilt at most every 2 minutes.
                if lanesBuiltAt.map({ now.timeIntervalSince($0) > 120 }) ?? true {
                    lanesBuiltAt = now
                    seaLanes = shipStore.lanes()
                    bump(.sdk_sea, Envelope(updatedAt: now, source: "\(SourceName.digitraffic) · aggregated", data: LineCollection(features: seaLanes)))
                }
            }
        case .satellites:
            let env = try await direct.satellites()
            await applySatellites(env); await cache.store(env, as: "satellites")
        case .earthquakes:
            let env = try await direct.earthquakes()
            quakes = env.data.quakes; bump(.earthquakes, env); await cache.store(env, as: "earthquakes")
        case .global_incidents:
            let env = try await direct.incidents()
            incidents = env.data.events; bump(.global_incidents, env); await cache.store(env, as: "incidents")
        case .live_news:
            let env = direct.channels()
            channels = env.data.channels; bump(.live_news, env)
        case .cctv:
            let env = try await direct.cameras()
            cameras = env.data.cameras; bump(.cctv, env); await cache.store(env, as: "cameras")
        case .sdk_air, .day_night, .cctv_previews, .flights:
            break
        }
    }

    private var lastAISPull: Date?

    /// One Digitraffic round trip shared by ships / naval / sea lanes (deduplicated within 20 s).
    private func pullAIS() async throws {
        if let t = lastAISPull, Date().timeIntervalSince(t) < 20 { return }
        lastAISPull = Date()
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if aisMetaLoadedAt.map({ Date().timeIntervalSince($0) > 24 * 3600 }) ?? true {
            if let (meta, _) = try? await direct.aisVessels() {
                shipStore.setMeta(meta)
                aisMetaLoadedAt = Date()
                let encodable = Dictionary(uniqueKeysWithValues: meta.map { (String($0.key), $0.value) })
                await cache.store(Envelope(updatedAt: Date(), source: SourceName.digitraffic, data: encodable), as: "ais-meta")
            }
        }
        // Incremental: everything since the newest report we hold (first call: last 30 minutes).
        let since = max(shipStore.newestTs - 60_000, nowMs - ShipStore.staleMs)
        let positions = try await direct.aisLocations(sinceMs: since)
        shipStore.merge(positions)
        shipStore.prune(now: nowMs)
    }

    // MARK: Worker mode

    private func loadFromWorker(_ id: LayerID, _ api: APIClient) async throws {
            switch id {
            case .maritime:
                let pad = viewport.padded(by: 0.25)
                if let (env, data) = try await api.fetch(.ships(pad), as: ShipSnapshot.self) {
                    applyShips(env, fromCache: false)
                    await cache.store(data, as: "ships")
                }
            case .sdk_naval:
                if let (env, data) = try await api.fetch(.naval, as: ShipSnapshot.self) {
                    naval = Dictionary(env.data.ships.map { ($0.mmsi, $0) }, uniquingKeysWith: { $1 })
                    bump(.sdk_naval, env); await cache.store(data, as: "naval")
                }
            case .satellites:
                if let (env, data) = try await api.fetch(.satellites, as: SatelliteCatalog.self) {
                    await applySatellites(env); await cache.store(data, as: "satellites")
                }
            case .earthquakes:
                if let (env, data) = try await api.fetch(.earthquakes, as: QuakeList.self) {
                    quakes = env.data.quakes; bump(.earthquakes, env); await cache.store(data, as: "earthquakes")
                }
            case .global_incidents:
                if let (env, data) = try await api.fetch(.incidents, as: IncidentList.self) {
                    incidents = env.data.events; bump(.global_incidents, env); await cache.store(data, as: "incidents")
                }
            case .live_news:
                if let (env, data) = try await api.fetch(.channels, as: ChannelList.self) {
                    channels = env.data.channels; bump(.live_news, env); await cache.store(data, as: "channels")
                }
            case .cctv:
                if let (env, data) = try await api.fetch(.cameras, as: CameraList.self) {
                    cameras = env.data.cameras; bump(.cctv, env); await cache.store(data, as: "cameras")
                }
            case .sdk_sea:
                if let (env, data) = try await api.fetch(.seaLanes, as: LineCollection.self) {
                    seaLanes = env.data.features; bump(.sdk_sea, env); await cache.store(data, as: "sea-lanes")
                }
            case .sdk_air:
                if let (env, data) = try await api.fetch(.airLanes, as: LineCollection.self) {
                    airLanes = env.data.features; bump(.sdk_air, env); await cache.store(data, as: "air-lanes")
                }
            case .day_night, .cctv_previews, .flights:
                break
            }
    }

    /// Direct mode holds every Baltic ship locally: a camera move only re-filters, no network.
    private func reapplyDirectShips() {
        let snap = shipStore.snapshot(in: viewport.padded(by: 0.25))
        applyShips(Envelope(updatedAt: status[.maritime]?.updatedAt ?? Date(), source: SourceName.digitraffic,
                            data: ShipSnapshot(ships: snap)), fromCache: false)
    }

    // MARK: apply

    private func applyShips(_ env: Envelope<ShipSnapshot>, fromCache: Bool) {
        let new = Dictionary(env.data.ships.filter { $0.point.isValid }.map { ($0.mmsi, $0) }, uniquingKeysWith: { a, b in a.ts >= b.ts ? a : b })
        // Merge: keep ships outside the fetched bbox for a while so panning back is instant.
        var merged = ships.filter { Date().timeIntervalSince($0.value.time) < 20 * 60 }
        for (k, v) in new { merged[k] = v }
        lastShipDiff = SnapshotDiff.between(ships, merged) { $0.ts == $1.ts && $0.lat == $1.lat && $0.lon == $1.lon }
        ships = merged
        bump(.maritime, env, cache: fromCache)
    }

    private func applySatellites(_ env: Envelope<SatelliteCatalog>, cache: Bool = false) async {
        // Building ~10k propagators is a few ms of math; keep it off the main actor.
        let catalog = env.data
        let field = await Task.detached(priority: .userInitiated) { SatelliteField(catalog: catalog) }.value
        satellites = field
        bump(.satellites, env, cache: cache)
    }

    private func bump<T>(_ id: LayerID, _ env: Envelope<T>, cache: Bool = false) {
        versions[id, default: 0] += 1
        var s = status[id, default: LayerStatus()]
        s.updatedAt = env.updatedAt
        s.source = env.source
        s.isStale = cache && Date().timeIntervalSince(env.updatedAt) > (LayerCatalog.spec(id).refresh ?? 3600) * 2
        status[id] = s
    }

    // MARK: queries

    var shipCountFresh: Int { ships.values.filter { Date().timeIntervalSince($0.time) < 30 * 60 }.count }
    var satelliteCount: Int { satellites?.count ?? 0 }
    var strongestQuake: Earthquake? { quakes.max { ($0.mag ?? 0) < ($1.mag ?? 0) } }

    func searchItems() -> [SearchItem] {
        var items: [SearchItem] = []
        items.reserveCapacity(ships.count + satelliteCount + quakes.count)
        for v in ships.values {
            items.append(SearchItem(id: String(v.mmsi), kind: .vessel, title: v.name ?? "MMSI \(v.mmsi)", subtitle: v.dest, point: v.point))
        }
        if let f = satellites {
            for e in f.entries { items.append(SearchItem(id: String(e.tle.noradId), kind: .satellite, title: e.tle.name, subtitle: e.tle.intlDesignator, point: nil)) }
        }
        for q in quakes { items.append(SearchItem(id: q.id, kind: .quake, title: "\(Fmt.magnitude(q.mag)) \(q.place ?? "")", subtitle: nil, point: q.point)) }
        for c in cameras { items.append(SearchItem(id: c.id, kind: .camera, title: c.name, subtitle: c.city, point: c.point)) }
        for c in channels { items.append(SearchItem(id: c.id, kind: .channel, title: c.name, subtitle: c.city, point: c.point)) }
        return items
    }
}
