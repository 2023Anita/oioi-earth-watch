// OiOi Earth Watch · globe behaviour that does not need a renderer: idle auto-spin, the frame-rate
// watchdog that falls back to the flat map, and the "why is this layer empty?" hints.
// Copyright (c) 2026 Lixin Yin. MIT License.

import Foundation

// MARK: - Idle spin

/// The globe turns slowly on its own while nobody touches it (like the Earth: eastward, so the
/// camera's centre longitude decreases). Any touch stops it; it resumes after `idleDelay`.
public enum GlobeSpin {
    /// Degrees of longitude per second: one full turn in three minutes.
    public static let degreesPerSecond = 2.0
    /// Seconds without a touch, a fly-to or a selection before the spin starts.
    public static let idleDelay: TimeInterval = 8
    /// Only while the whole planet is in view.
    public static let maxZoom = 3.0

    public struct Inputs: Sendable, Equatable {
        public var globe: Bool
        public var idleFor: TimeInterval
        public var zoom: Double
        public var hasSelection: Bool
        public var reduceMotion: Bool
        public var foreground: Bool
        public var interacting: Bool
        public init(globe: Bool, idleFor: TimeInterval, zoom: Double, hasSelection: Bool, reduceMotion: Bool,
                    foreground: Bool, interacting: Bool) {
            self.globe = globe; self.idleFor = idleFor; self.zoom = zoom; self.hasSelection = hasSelection
            self.reduceMotion = reduceMotion; self.foreground = foreground; self.interacting = interacting
        }
    }

    public static func shouldSpin(_ i: Inputs) -> Bool {
        i.globe && i.foreground && !i.interacting && !i.hasSelection && !i.reduceMotion
            && i.zoom <= maxZoom && i.idleFor >= idleDelay
    }

    /// Next centre longitude after `dt` seconds, wrapped to −180…180. dt is clamped so a hitch never jumps.
    public static func step(lon: Double, dt: TimeInterval) -> Double {
        GeoMath.wrapLon(lon - degreesPerSecond * min(max(dt, 0), 0.1))
    }
}

// MARK: - Frame-rate watchdog

/// Counts rendered frames while the camera is moving continuously (gaps > `continuityGap` split the
/// samples, so a finger resting on the screen is not "slow"). When the average stays below
/// `thresholdFPS` for `windowsToTrip` consecutive windows the globe is too heavy for this device and
/// the app switches to the flat map.
public struct FrameRateMonitor: Sendable {
    public var windowSeconds: Double
    public var thresholdFPS: Double
    public var windowsToTrip: Int
    public var continuityGap: Double

    private var last: Double?
    private var accumulated: Double = 0
    private var frames = 0
    private(set) public var badWindows = 0
    private(set) public var lastWindowFPS: Double?

    public init(windowSeconds: Double = 2, thresholdFPS: Double = 24, windowsToTrip: Int = 3, continuityGap: Double = 0.5) {
        self.windowSeconds = windowSeconds; self.thresholdFPS = thresholdFPS
        self.windowsToTrip = windowsToTrip; self.continuityGap = continuityGap
    }

    /// Record one rendered frame at time `t` (seconds). Returns true once when the watchdog trips.
    public mutating func frame(at t: Double, moving: Bool) -> Bool {
        defer { last = moving ? t : nil }
        guard moving, let l = last else { return false }
        let dt = t - l
        guard dt > 0, dt < continuityGap else { return false }
        accumulated += dt
        frames += 1
        guard accumulated >= windowSeconds else { return false }
        let fps = Double(frames) / accumulated
        lastWindowFPS = fps
        accumulated = 0
        frames = 0
        badWindows = fps < thresholdFPS ? badWindows + 1 : 0
        if badWindows >= windowsToTrip { badWindows = 0; return true }
        return false
    }

    public mutating func reset() {
        last = nil; accumulated = 0; frames = 0; badWindows = 0
    }
}

// MARK: - Empty-layer hints

/// Why an enabled layer shows nothing right now, and what one tap can do about it.
public enum LayerHint: Equatable, Sendable, Hashable {
    /// Ships come from Fintraffic Digitraffic: Baltic Sea only. Action: fly there.
    case shipsBalticOnly
    /// The aircraft layer only asks for the area in view once the map is zoomed in. Action: zoom in.
    case aircraftZoomIn
    /// Today's free aircraft allowance is used up (resumes after the server's reset).
    case aircraftQuotaOut
    /// adsb.lol asked us to slow down.
    case aircraftBusy
    /// Cameras are drawn from zoom 3. Action: zoom in.
    case camerasZoomIn
    /// Satellites could not be loaded from any source (and none are cached).
    case satellitesUnavailable
    /// A layer's source failed and nothing is cached.
    case offline(LayerID)

    public var key: String {
        switch self {
        case .shipsBalticOnly: return "hint.ships.baltic"
        case .aircraftZoomIn: return "hint.aircraft.zoomIn"
        case .aircraftQuotaOut: return "flights.notice.quotaOut"
        case .aircraftBusy: return "flights.notice.rateLimited"
        case .camerasZoomIn: return "hint.cameras.zoomIn"
        case .satellitesUnavailable: return "hint.satellites.unavailable"
        case .offline: return "hint.offline"
        }
    }

    /// Has a one-tap action (fly / zoom).
    public var actionable: Bool {
        switch self {
        case .shipsBalticOnly, .aircraftZoomIn, .camerasZoomIn: return true
        default: return false
        }
    }
}

public enum LayerHints {
    /// Area covered by Fintraffic Digitraffic AIS (Baltic Sea, Gulf of Finland / Bothnia).
    public static let balticCoverage = GeoBounds(south: 53.0, west: 9.0, north: 66.5, east: 31.0)
    /// Where "fly there" goes.
    public static let balticCenter = GeoPoint(lat: 59.4, lon: 22.5)
    public static let balticZoom = 5.2
    public static let camerasMinZoom = 3.0

    public struct Inputs: Sendable, Equatable {
        public var enabled: Set<LayerID>
        public var viewport: GeoBounds
        public var zoom: Double
        public var shipsInView: Int
        public var aircraftZoomedOut: Bool
        public var aircraftQuotaOut: Bool
        public var aircraftBusy: Bool
        public var satellitesCount: Int
        public var satellitesFailed: Bool
        /// Layers whose last load failed and that hold nothing to show.
        public var failedEmpty: Set<LayerID>
        public init(enabled: Set<LayerID>, viewport: GeoBounds, zoom: Double, shipsInView: Int = 0,
                    aircraftZoomedOut: Bool = false, aircraftQuotaOut: Bool = false, aircraftBusy: Bool = false,
                    satellitesCount: Int = 0, satellitesFailed: Bool = false, failedEmpty: Set<LayerID> = []) {
            self.enabled = enabled; self.viewport = viewport; self.zoom = zoom; self.shipsInView = shipsInView
            self.aircraftZoomedOut = aircraftZoomedOut; self.aircraftQuotaOut = aircraftQuotaOut
            self.aircraftBusy = aircraftBusy; self.satellitesCount = satellitesCount
            self.satellitesFailed = satellitesFailed; self.failedEmpty = failedEmpty
        }
    }

    /// Does the view overlap the Baltic coverage box at all?
    public static func viewTouchesBaltic(_ b: GeoBounds) -> Bool {
        let c = balticCoverage
        guard b.north >= c.south, b.south <= c.north else { return false }
        if b.east - b.west >= 360 { return true }
        if b.crossesAntimeridian { return c.east >= b.west || c.west <= b.east }
        return b.east >= c.west && b.west <= c.east
    }

    /// The single most useful hint (most specific first), or nil when every enabled layer is fine.
    public static func pick(_ i: Inputs, dismissed: Set<LayerHint> = []) -> LayerHint? {
        var out: [LayerHint] = []
        if i.enabled.contains(.flights) {
            if i.aircraftQuotaOut { out.append(.aircraftQuotaOut) }
            else if i.aircraftBusy { out.append(.aircraftBusy) }
            else if i.aircraftZoomedOut { out.append(.aircraftZoomIn) }
        }
        if i.enabled.contains(.maritime), i.shipsInView == 0, !viewTouchesBaltic(i.viewport) || i.zoom < 2.2 {
            out.append(.shipsBalticOnly)
        }
        if i.enabled.contains(.cctv), i.zoom < camerasMinZoom { out.append(.camerasZoomIn) }
        if i.enabled.contains(.satellites), i.satellitesCount == 0, i.satellitesFailed { out.append(.satellitesUnavailable) }
        for id in LayerCatalog.all.map(\.id) where i.enabled.contains(id) && i.failedEmpty.contains(id) && id != .satellites {
            out.append(.offline(id))
        }
        return out.first { !dismissed.contains($0) }
    }
}
