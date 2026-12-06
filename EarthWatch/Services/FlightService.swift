// OiOi Earth Watch · live aircraft: flight search, follow mode and the "Aircraft nearby" layer, read
// straight from adsb.lol (no key, no server of ours). Polite by design:
//  * one pump loop, awake once a second, that only calls the network when something needs it;
//  * nearby: waits for the camera to settle (1.2 s), at most every 30 s, skipped while the fetched
//    circle still covers the view; nothing at all while the map is zoomed out too far;
//  * follow: the followed aircraft every 20 s (re-uses the nearby answer when it already has it);
//  * everything stops in the background and when the layer is off and nothing is selected;
//  * a local count of the 500-a-day allowance (corrected by the server's rate-limit headers) slows
//    automatic refreshes from 60 % used and pauses them near the end; HTTP 429 → Retry-After back-off.
// Copyright (c) 2026 Lixin Yin. MIT License.

import Foundation
import Observation
import EarthWatchCore

enum FlightNotice: Equatable {
    case zoomIn
    case quotaLow
    case quotaOut
    case rateLimited

    var key: String {
        switch self {
        case .zoomIn: return "flights.notice.zoomIn"
        case .quotaLow: return "flights.notice.quotaLow"
        case .quotaOut: return "flights.notice.quotaOut"
        case .rateLimited: return "flights.notice.rateLimited"
        }
    }

    var symbol: String {
        switch self {
        case .zoomIn: return "plus.magnifyingglass"
        case .quotaLow: return "tortoise.fill"
        case .quotaOut: return "moon.zzz.fill"
        case .rateLimited: return "hourglass"
        }
    }
}

enum FlightLookupResult: Equatable {
    case found(Aircraft)
    case notFound
    case rateLimited
    case quotaOut
    case offline
}

@MainActor
@Observable
final class FlightService {
    // MARK: published
    private(set) var nearby: [String: Aircraft] = [:]
    /// The selected aircraft's newest report (from a lookup, the nearby layer, or its own refresh).
    private(set) var tracked: Aircraft?
    private(set) var routes: [String: FlightRoute] = [:]
    /// Bumped whenever positions change; the renderer re-reads only then.
    private(set) var version = 0
    private(set) var quota: ADSBQuota
    private(set) var nearbyUpdatedAt: Date?
    private(set) var nearbyFailed = false
    private(set) var zoomedOutTooFar = false
    private var backoffUntil: Date?

    /// The banner shown over the map (most important first). zoomIn only while the layer is on.
    var notice: FlightNotice? {
        guard layerOn || trackedHex != nil else { return nil }
        if let b = backoffUntil, b > Date() { return .rateLimited }
        if quota.level == .exhausted { return .quotaOut }
        if quota.level >= .slow { return .quotaLow }
        if layerOn && zoomedOutTooFar { return .zoomIn }
        return nil
    }

    // MARK: inputs
    private(set) var layerOn = false
    private var active = true
    private var trackedHex: String?
    private var following = false
    private var viewport: GeoBounds?
    private var viewportChangedAt = Date.distantPast
    private var lastNearbyQuery: NearbyQuery?
    private var lastNearbyAt = Date.distantPast
    private var lastTrackAt = Date.distantPast
    private var routeRequested: Set<String> = []
    private var pump: Task<Void, Never>?
    private let client = ADSBClient()

    static let nearbyEvery: TimeInterval = 30
    static let followEvery: TimeInterval = 20
    static let selectedEvery: TimeInterval = 30
    private static let quotaKey = "ew.adsb.quota.v1"

    init() {
        if let d = UserDefaults.standard.data(forKey: Self.quotaKey), var q = try? JSONDecoder().decode(ADSBQuota.self, from: d) {
            q.roll(now: Date())
            quota = q
        } else {
            quota = ADSBQuota()
        }
    }

    // MARK: disk cache (cold start shows the last answer at once, if it is only a few minutes old)

    private struct Snapshot: Codable, Sendable { var savedAt: Date; var aircraft: [Aircraft] }
    private static let cacheMaxAge: TimeInterval = 180
    @ObservationIgnored private var lastCacheWrite = Date.distantPast
    nonisolated private static var cacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("snapshots/aircraft-nearby.json")
    }

    private func restoreCache() {
        guard nearby.isEmpty, let d = try? Data(contentsOf: Self.cacheURL),
              let s = try? APIDecoder.make().decode(Snapshot.self, from: d),
              Date().timeIntervalSince(s.savedAt) < Self.cacheMaxAge else { return }
        nearby = Dictionary(s.aircraft.map { ($0.hex, $0) }, uniquingKeysWith: { $0.time >= $1.time ? $0 : $1 })
        version += 1
    }

    private func writeCache() {
        guard Date().timeIntervalSince(lastCacheWrite) > 60 else { return }
        lastCacheWrite = Date()
        let snap = Snapshot(savedAt: Date(), aircraft: Array(nearby.values))
        let url = Self.cacheURL
        Task.detached(priority: .utility) {
            guard let d = try? APIDecoder.makeEncoder().encode(snap) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: url, options: .atomic)
        }
    }

    /// A favourite flight: callsign (looked up like a search) or "hex:<icao>".
    func find(favoriteRef ref: String) async -> FlightLookupResult {
        if ref.hasPrefix("hex:") {
            let hex = String(ref.dropFirst(4)).lowercased()
            if let a = aircraft(hex) { return .found(a) }
            if let b = backoffUntil, b > Date() { return .rateLimited }
            quota.roll(now: Date())
            guard quota.allowsUserSearch else { return .quotaOut }
            do {
                let r = try await request { try await $0.lookup(.hex(hex)) }
                if let a = r.aircraft.first(where: { $0.hex == hex }) { return .found(a) }
                return .notFound
            } catch ADSBError.rateLimited(_) { return .rateLimited } catch { return .offline }
        }
        return await lookup(ref)
    }

    // MARK: inputs from the app

    func setLayerOn(_ on: Bool) {
        guard on != layerOn else { return }
        layerOn = on
        if on { restoreCache() }
        if !on {
            nearby = [:]
            lastNearbyQuery = nil
            zoomedOutTooFar = false
            version += 1
        }
        reschedule()
    }

    func setActive(_ isActive: Bool) {
        guard isActive != active else { return }
        active = isActive
        reschedule()
    }

    func setViewport(_ b: GeoBounds) {
        viewport = b
        viewportChangedAt = Date()
        if layerOn { setZoomedOut(NearbyPlanner.query(for: b) == nil) }
    }

    /// Selection changed: track this aircraft (nil = stop).
    func track(_ hex: String?) {
        guard hex != trackedHex else { return }
        trackedHex = hex
        if let hex {
            if tracked?.hex != hex { tracked = nearby[hex] }
            lastTrackAt = tracked == nil ? .distantPast : Date()
            if let t = tracked { requestRoute(t) }
        } else {
            tracked = nil
            following = false
        }
        version += 1
        reschedule()
    }

    func setFollowing(_ on: Bool) {
        following = on && trackedHex != nil
        if following { lastTrackAt = min(lastTrackAt, Date().addingTimeInterval(-Self.followEvery + 2)) }
    }

    /// Adopts an aircraft found by search (no extra request).
    func adopt(_ a: Aircraft) {
        tracked = a
        nearby[a.hex] = layerOn ? a : nearby[a.hex]
        lastTrackAt = Date()
        requestRoute(a)
        version += 1
    }

    func aircraft(_ hex: String) -> Aircraft? {
        if let t = tracked, t.hex == hex { return t }
        return nearby[hex]
    }

    func route(for a: Aircraft) -> FlightRoute? { a.callsign.flatMap { routes[$0] } }

    func searchItems() -> [SearchItem] {
        nearby.values.map { a in
            SearchItem(id: a.hex, kind: .aircraft, title: a.displayName,
                       subtitle: [a.type, a.registration].compactMap { $0 }.joined(separator: " · "), point: a.point)
        }
    }

    // MARK: search

    /// Explicit user search: tries each candidate (callsign / registration / hex) until one is live.
    func lookup(_ text: String) async -> FlightLookupResult {
        let typed = text.uppercased().filter { !$0.isWhitespace }
        // Same text within two minutes (search-as-you-type, favourites): answer from memory.
        if let hit = lookupCache[typed], Date().timeIntervalSince(hit.at) < 120 {
            if case .found(let a) = hit.result { return .found(aircraft(a.hex) ?? a) }
            return hit.result
        }
        let result = await lookupUncached(text)
        if result == .notFound { lookupCache[typed] = (Date(), result) }
        if case .found = result { lookupCache[typed] = (Date(), result) }
        return result
    }

    @ObservationIgnored private var lookupCache: [String: (at: Date, result: FlightLookupResult)] = [:]

    /// Search-as-you-type may ask on its own only while the allowance is comfortable.
    var allowsAutoLookup: Bool { quota.level == .normal && (backoffUntil.map { $0 < Date() } ?? true) }

    private func lookupUncached(_ text: String) async -> FlightLookupResult {
        let typed = text.uppercased().filter { !$0.isWhitespace }
        if let hit = nearby.values.first(where: { $0.callsign?.uppercased() == typed || $0.registration?.uppercased() == typed }) {
            return .found(hit)
        }
        let candidates = FlightQuery.candidates(text)
        guard !candidates.isEmpty else { return .notFound }
        // Already on screen? No request needed.
        for c in candidates {
            if let hit = nearby.values.first(where: { matches($0, c) }) { return .found(hit) }
        }
        for c in candidates {
            if let b = backoffUntil, b > Date() { return .rateLimited }
            quota.roll(now: Date())
            guard quota.allowsUserSearch else { return .quotaOut }
            do {
                let r = try await request { try await $0.lookup(c) }
                // Prefer an airborne match, then the freshest.
                let hits = r.aircraft.filter { matches($0, c) || r.aircraft.count == 1 }
                if let a = hits.min(by: Self.better) { return .found(a) }
            } catch ADSBError.rateLimited(_) {
                return .rateLimited
            } catch {
                return .offline
            }
        }
        return .notFound
    }

    /// Airborne before on-ground, then the freshest report.
    private static func better(_ x: Aircraft, _ y: Aircraft) -> Bool {
        if x.onGround != y.onGround { return !x.onGround }
        return x.time > y.time
    }

    private func matches(_ a: Aircraft, _ q: FlightQuery) -> Bool {
        switch q {
        case .callsign(let c): return a.callsign?.uppercased() == c
        case .registration(let r): return a.registration?.uppercased().replacingOccurrences(of: "-", with: "") == r.replacingOccurrences(of: "-", with: "")
        case .hex(let h): return a.hex == h
        }
    }

    // MARK: pump

    private func reschedule() {
        let needed = active && (layerOn || trackedHex != nil)
        if !needed { pump?.cancel(); pump = nil; return }
        guard pump == nil else { return }
        pump = Task { [weak self] in
            while !Task.isCancelled {
                guard let service = self else { return }
                await service.step()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func step() async {
        let now = Date()
        quota.roll(now: now)
        if let b = backoffUntil, b > now { return }
        backoffUntil = nil

        // 1. Nearby layer.
        if layerOn, let vp = viewport, now.timeIntervalSince(viewportChangedAt) >= 1.2 {
            if let q = NearbyPlanner.query(for: vp) {
                setZoomedOut(false)
                if let every = quota.backgroundInterval(base: Self.nearbyEvery) {
                    let age = now.timeIntervalSince(lastNearbyAt)
                    let moved = lastNearbyQuery.map { !NearbyPlanner.covers($0, q) } ?? true
                    // A camera move may refresh sooner than the timer, but never faster than every 30 s.
                    if age >= every || (moved && age >= Self.nearbyEvery) { await fetchNearby(q) }
                }
            } else {
                setZoomedOut(true)
            }
        }

        // 2. Selected / followed aircraft.
        if let hex = trackedHex {
            let base = following ? Self.followEvery : Self.selectedEvery
            if let every = quota.backgroundInterval(base: base), now.timeIntervalSince(lastTrackAt) >= every {
                if let fresh = nearby[hex], now.timeIntervalSince(lastNearbyAt) < every * 0.75 {
                    // The nearby answer already carries it.
                    updateTracked(fresh, at: now)
                } else {
                    lastTrackAt = now
                    if let r = try? await request({ try await $0.lookup(.hex(hex)) }),
                       let a = r.aircraft.first(where: { $0.hex == hex }), trackedHex == hex {
                        updateTracked(a, at: now)
                    }
                }
            }
        }
    }

    private func setZoomedOut(_ v: Bool) { if zoomedOutTooFar != v { zoomedOutTooFar = v } }

    private func updateTracked(_ a: Aircraft, at now: Date) {
        lastTrackAt = now
        guard tracked.map({ a.time > $0.time }) ?? true else { return }
        tracked = a
        if layerOn { nearby[a.hex] = a }
        requestRoute(a)
        version += 1
    }

    private func fetchNearby(_ q: NearbyQuery) async {
        lastNearbyAt = Date()
        lastNearbyQuery = q
        do {
            let r = try await request { try await $0.nearby(q) }
            guard layerOn else { return }
            var next = Dictionary(r.aircraft.map { ($0.hex, $0) }, uniquingKeysWith: { $0.time >= $1.time ? $0 : $1 })
            if let t = tracked, next[t.hex] == nil, trackedHex == t.hex { next[t.hex] = t }
            nearby = next
            nearbyUpdatedAt = Date()
            nearbyFailed = false
            writeCache()
            if let hex = trackedHex, let a = next[hex] { updateTracked(a, at: Date()) }
            version += 1
        } catch {
            nearbyFailed = true
        }
    }

    /// Every /v2 call goes through here: counts it, adopts the server's rate-limit headers, handles 429.
    private func request(_ call: @escaping @Sendable (ADSBClient) async throws -> ADSBResponse) async throws -> ADSBResponse {
        quota.record(now: Date())
        defer { persistQuota() }
        do {
            let r = try await call(client)
            quota.adopt(r.rate, now: Date())
            return r
        } catch ADSBError.rateLimited(let wait) {
            backoffUntil = Date().addingTimeInterval(wait)
            throw ADSBError.rateLimited(retryAfter: wait)
        }
    }

    private func requestRoute(_ a: Aircraft) {
        guard let cs = a.callsign, !a.onGround, !routeRequested.contains(cs) else { return }
        routeRequested.insert(cs)
        let p = a.point
        let client = self.client
        Task { [weak self] in
            if let r = await client.route(callsign: cs, at: p) { self?.routes[cs] = r }
        }
    }

    private func persistQuota() {
        UserDefaults.standard.set(try? JSONEncoder().encode(quota), forKey: Self.quotaKey)
    }
}
