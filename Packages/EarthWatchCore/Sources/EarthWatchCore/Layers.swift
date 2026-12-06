// OiOi Earth Watch · layer catalog, frame-rate policy, search, favorites.
// Copyright (c) 2026 Lixin Yin. MIT License.

import Foundation

// MARK: - Layers

/// The 11 user-facing layers (+ the camera-preview sub-option), ids identical to the website.
/// The website's submarine-cable layer is not in 1.0: its TeleGeography data is CC BY-NC-SA (non-commercial).
public enum LayerID: String, CaseIterable, Codable, Sendable, Identifiable {
    case maritime, sdk_sea, sdk_naval
    case satellites, flights, sdk_air
    case earthquakes, global_incidents, live_news
    case cctv, cctv_previews, day_night

    public var id: String { rawValue }
}

public enum LayerGroup: String, CaseIterable, Sendable {
    case maritime, airSpace, events, infrastructure

    public var titleKey: String { "layers.group.\(rawValue)" }
}

/// Segmented filter at the top of the layer panel.
public enum LayerFilter: String, CaseIterable, Sendable {
    case all, sea, sky, hazards
    public var titleKey: String { "layers.filter.\(rawValue)" }
}

public struct LayerSpec: Sendable, Identifiable {
    public let id: LayerID
    public let group: LayerGroup
    public let defaultOn: Bool
    /// Sub-options render indented and are inert while their parent is off.
    public let parent: LayerID?
    public let filters: Set<LayerFilter>
    /// How often the app refreshes the layer while it is visible (seconds) — from the optional Worker, or
    /// straight from the public source when no Worker is configured.
    /// nil = static or computed locally.
    public let refresh: TimeInterval?
    /// SF Symbol for the row icon.
    public let symbol: String
    /// Accent colour, hex.
    public let color: String

    public var titleKey: String { "layer.\(id.rawValue).title" }
    public var subtitleKey: String { "layer.\(id.rawValue).subtitle" }
}

public enum LayerCatalog {
    public static let all: [LayerSpec] = [
        LayerSpec(id: .maritime, group: .maritime, defaultOn: true, parent: nil, filters: [.sea], refresh: 15, symbol: "ferry.fill", color: "#5FEBDD"),
        LayerSpec(id: .sdk_sea, group: .maritime, defaultOn: true, parent: nil, filters: [.sea], refresh: 600, symbol: "point.topleft.down.to.point.bottomright.curvepath", color: "#5FEBDD"),
        LayerSpec(id: .sdk_naval, group: .maritime, defaultOn: false, parent: nil, filters: [.sea], refresh: 30, symbol: "shield.lefthalf.filled", color: "#9FB3C8"),
        LayerSpec(id: .satellites, group: .airSpace, defaultOn: true, parent: nil, filters: [.sky], refresh: 6 * 3600, symbol: "dot.radiowaves.left.and.right", color: "#BDB3FF"),
        // Live aircraft near the map centre, straight from adsb.lol (ODbL 1.0); off by default — it uses the
        // 500-requests-per-day allowance, so it refreshes no faster than every 30 s and only when zoomed in.
        LayerSpec(id: .flights, group: .airSpace, defaultOn: false, parent: nil, filters: [.sky], refresh: 30, symbol: "airplane", color: "#FFCF6E"),
        LayerSpec(id: .sdk_air, group: .airSpace, defaultOn: false, parent: nil, filters: [.sky], refresh: 600, symbol: "airplane.path.dotted", color: "#8EC5FF"),
        LayerSpec(id: .earthquakes, group: .events, defaultOn: true, parent: nil, filters: [.hazards], refresh: 60, symbol: "waveform.path.ecg", color: "#FF9A5C"),
        LayerSpec(id: .global_incidents, group: .events, defaultOn: false, parent: nil, filters: [.hazards], refresh: 900, symbol: "exclamationmark.triangle.fill", color: "#FFC857"),
        LayerSpec(id: .live_news, group: .events, defaultOn: false, parent: nil, filters: [.hazards], refresh: 86400, symbol: "dot.radiowaves.forward", color: "#FF7A8A"),
        LayerSpec(id: .cctv, group: .infrastructure, defaultOn: false, parent: nil, filters: [], refresh: 3600, symbol: "video.fill", color: "#B8C4D6"),
        LayerSpec(id: .cctv_previews, group: .infrastructure, defaultOn: false, parent: .cctv, filters: [], refresh: 60, symbol: "photo.on.rectangle", color: "#B8C4D6"),
        LayerSpec(id: .day_night, group: .infrastructure, defaultOn: true, parent: nil, filters: [.sky], refresh: nil, symbol: "circle.lefthalf.filled", color: "#E9C46A"),
    ]

    public static func spec(_ id: LayerID) -> LayerSpec { all.first { $0.id == id }! }

    /// Layers that only exist when the optional Worker is configured. Air lanes need ADS-B samples
    /// aggregated over time on a server; asking a volunteer ADS-B service from every phone would be rude.
    public static let serverOnly: Set<LayerID> = [.sdk_air]

    /// What the layer panel shows: everything, minus server-only layers when there is no Worker.
    public static func available(serverEnabled: Bool) -> [LayerSpec] {
        serverEnabled ? all : all.filter { !serverOnly.contains($0.id) }
    }

    public static func layers(in group: LayerGroup) -> [LayerSpec] { all.filter { $0.group == group } }

    public static var defaultEnabled: Set<LayerID> { Set(all.filter(\.defaultOn).map(\.id)) }

    /// Top-level layers only (what "5 of 10 on" counts).
    public static var primary: [LayerSpec] { all.filter { $0.parent == nil } }

    public static func primary(serverEnabled: Bool) -> [LayerSpec] { available(serverEnabled: serverEnabled).filter { $0.parent == nil } }

    public static func visible(_ spec: LayerSpec, filter: LayerFilter) -> Bool {
        filter == .all || spec.filters.contains(filter) || (spec.parent.map { visible(Self.spec($0), filter: filter) } ?? false)
    }
}

/// Persisted on/off state with parent rules applied.
public struct LayerState: Codable, Sendable, Equatable {
    public private(set) var enabled: Set<LayerID>

    public init(enabled: Set<LayerID> = LayerCatalog.defaultEnabled) { self.enabled = enabled }

    public func isOn(_ id: LayerID) -> Bool { enabled.contains(id) }

    /// Effective = on and (no parent or parent effective).
    public func isEffective(_ id: LayerID) -> Bool {
        guard enabled.contains(id) else { return false }
        if let p = LayerCatalog.spec(id).parent { return isEffective(p) }
        return true
    }

    public mutating func set(_ id: LayerID, _ on: Bool) {
        if on { enabled.insert(id) } else { enabled.remove(id) }
    }

    public var primaryOnCount: Int { LayerCatalog.primary.filter { enabled.contains($0.id) }.count }

    public func primaryOnCount(serverEnabled: Bool) -> Int {
        LayerCatalog.primary(serverEnabled: serverEnabled).filter { enabled.contains($0.id) }.count
    }

    /// Unknown ids (e.g. the removed "cables") are dropped instead of failing the whole decode.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try c.decode([String].self, forKey: .enabled)
        enabled = Set(raw.compactMap(LayerID.init(rawValue:)))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled.map(\.rawValue).sorted(), forKey: .enabled)
    }

    enum CodingKeys: String, CodingKey { case enabled }
}

// MARK: - Frame pacing

/// Inputs that decide how fast the map animates.
public struct FrameConditions: Sendable, Equatable {
    public var isForeground: Bool
    public var lowPowerMode: Bool
    /// ProcessInfo.ThermalState raw value: 0 nominal … 3 critical.
    public var thermalState: Int
    public var reduceMotion: Bool
    /// Display maximum (120 on ProMotion, 60 otherwise).
    public var displayMaxFPS: Int
    /// Something on screen is moving (interpolating markers, satellites, a gesture, a camera fly).
    public var hasMotion: Bool
    public var isInteracting: Bool

    public init(isForeground: Bool = true, lowPowerMode: Bool = false, thermalState: Int = 0, reduceMotion: Bool = false,
                displayMaxFPS: Int = 120, hasMotion: Bool = true, isInteracting: Bool = false) {
        self.isForeground = isForeground; self.lowPowerMode = lowPowerMode; self.thermalState = thermalState
        self.reduceMotion = reduceMotion; self.displayMaxFPS = displayMaxFPS; self.hasMotion = hasMotion
        self.isInteracting = isInteracting
    }
}

public struct FramePlan: Sendable, Equatable {
    /// Preferred display-link rate; 0 = paused.
    public var preferredFPS: Int
    /// Minimum acceptable rate for CAFrameRateRange.
    public var minimumFPS: Int
    /// Whether live streams (ships polling) should run.
    public var streamsActive: Bool
    /// Marker interpolation on/off (off: positions update only on new reports).
    public var interpolate: Bool
}

public enum FramePolicy {
    public static func plan(_ c: FrameConditions) -> FramePlan {
        guard c.isForeground else { return FramePlan(preferredFPS: 0, minimumFPS: 0, streamsActive: false, interpolate: false) }
        var cap = c.displayMaxFPS
        if c.lowPowerMode { cap = min(cap, 60) }
        if c.thermalState >= 2 { cap = min(cap, 60) }
        if c.thermalState >= 3 { cap = min(cap, 30) }
        let interpolate = !c.reduceMotion
        if c.isInteracting { return FramePlan(preferredFPS: cap, minimumFPS: min(cap, 80), streamsActive: true, interpolate: interpolate) }
        if !c.hasMotion { return FramePlan(preferredFPS: min(cap, 10), minimumFPS: 1, streamsActive: true, interpolate: interpolate) }
        // Markers moving slowly across a globe do not need 120 Hz to look continuous; 60 is the
        // sweet spot for battery, rising to the cap during gestures (above).
        let idle = c.reduceMotion ? min(cap, 30) : min(cap, 60)
        return FramePlan(preferredFPS: idle, minimumFPS: min(idle, 30), streamsActive: true, interpolate: interpolate)
    }
}

// MARK: - Search

public struct SearchItem: Hashable, Sendable, Identifiable {
    public enum Kind: String, Sendable, Codable { case vessel, satellite, aircraft, quake, incident, camera, channel, place }
    public var id: String
    public var kind: Kind
    public var title: String
    public var subtitle: String?
    public var point: GeoPoint?
    public init(id: String, kind: Kind, title: String, subtitle: String?, point: GeoPoint?) {
        self.id = id; self.kind = kind; self.title = title; self.subtitle = subtitle; self.point = point
    }
}

public enum SearchRanker {
    /// Lowercased, diacritic- and width-folded form used for matching (works for Latin, Greek,
    /// Cyrillic; CJK/Arabic/Hebrew pass through unchanged).
    public static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Score: exact > prefix > word-prefix > substring > numeric id; 0 = no match.
    public static func score(_ item: SearchItem, query: String) -> Int {
        let q = fold(query.trimmingCharacters(in: .whitespaces))
        guard !q.isEmpty else { return 0 }
        let t = fold(item.title)
        if t == q { return 1000 }
        if t.hasPrefix(q) { return 800 - min(200, t.count) }
        if t.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "(" }).contains(where: { $0.hasPrefix(q) }) { return 600 }
        if t.contains(q) { return 400 }
        if let sub = item.subtitle.map(fold), sub.contains(q) { return 200 }
        if item.id.hasSuffix(q) { return 150 }
        return 0
    }

    public static func rank(_ items: [SearchItem], query: String, limit: Int = 30) -> [SearchItem] {
        items.compactMap { i -> (Int, SearchItem)? in
            let s = score(i, query: query)
            return s > 0 ? (s, i) : nil
        }
        .sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1.title < $1.1.title }
        .prefix(limit).map(\.1)
    }
}

// MARK: - Favorites & watched regions (stored on device only, see LocalLibrary in the app)

public struct Favorite: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var kind: SearchItem.Kind
    /// e.g. MMSI, NORAD id, camera id.
    public var refId: String
    public var title: String
    public var lat: Double?
    public var lon: Double?
    public var createdAt: Date

    public init(id: UUID = UUID(), kind: SearchItem.Kind, refId: String, title: String, lat: Double?, lon: Double?, createdAt: Date = Date()) {
        self.id = id; self.kind = kind; self.refId = refId; self.title = title; self.lat = lat; self.lon = lon; self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, title, lat, lon
        case refId = "ref_id"
        case createdAt = "created_at"
    }
}

public struct WatchRegion: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var south: Double, west: Double, north: Double, east: Double
    /// Highlight earthquakes ≥ this magnitude inside the region; nil = none. (Push alerts: later version.)
    public var minQuakeMag: Double?
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, bounds: GeoBounds, minQuakeMag: Double?, createdAt: Date = Date()) {
        self.id = id; self.name = name; self.south = bounds.south; self.west = bounds.west
        self.north = bounds.north; self.east = bounds.east; self.minQuakeMag = minQuakeMag; self.createdAt = createdAt
    }

    public var bounds: GeoBounds { GeoBounds(south: south, west: west, north: north, east: east) }

    /// Does this quake count for this region?
    public func matches(_ q: Earthquake) -> Bool {
        guard let min = minQuakeMag, let m = q.mag, m >= min else { return false }
        return bounds.contains(q.point)
    }

    enum CodingKeys: String, CodingKey {
        case id, name, south, west, north, east
        case minQuakeMag = "min_quake_mag"
        case createdAt = "created_at"
    }
}
