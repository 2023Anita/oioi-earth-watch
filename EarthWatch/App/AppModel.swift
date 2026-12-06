// OiOi Earth Watch · app state: layers, selection, camera mode, device conditions.
// Copyright (c) 2026 Lixin Yin. MIT License.

import SwiftUI
import Observation
import UIKit
import EarthWatchCore

/// What the user tapped on the map (drives the detail card).
enum Selection: Equatable, Identifiable {
    case vessel(Int)
    case satellite(Int)
    case quake(String)
    case incident(String)
    case channel(String)
    case camera(String)
    /// Live aircraft by ICAO hex (adsb.lol).
    case aircraft(String)

    var id: String {
        switch self {
        case .vessel(let m): return "v\(m)"
        case .satellite(let n): return "s\(n)"
        case .quake(let q): return "q\(q)"
        case .incident(let i): return "i\(i)"
        case .channel(let c): return "n\(c)"
        case .camera(let c): return "c\(c)"
        case .aircraft(let h): return "a\(h)"
        }
    }
}

enum Projection: String, Codable { case globe, flat }

/// A camera request for the map (fly-to). `token` makes repeated requests distinct.
struct CameraRequest: Equatable {
    var center: GeoPoint
    var zoom: Double
    /// Turn the map back to north-up (compass button).
    var resetNorth = false
    var token = UUID()
}

/// Short notices shown over the map (auto-dismissed).
enum Toast: Equatable {
    case globeFellBack
    case locationDenied
    case locationFailed
    case flightNotFound(String)
}

/// Screenshot / UI-test launch options (`-ewScreenshot YES -ewOpen layers …`); never used by people.
struct LaunchOptions {
    let screenshot: Bool
    let open: String?
    let camera: (lat: Double, lon: Double, zoom: Double)?
    let layers: [LayerID]?
    let query: String?
    let projection: Projection?

    static let current: LaunchOptions = {
        let d = UserDefaults.standard
        let cam = d.string(forKey: "ewCamera").flatMap { s -> (Double, Double, Double)? in
            let p = s.split(separator: ",").compactMap { Double($0) }
            return p.count == 3 ? (p[0], p[1], p[2]) : nil
        }
        return LaunchOptions(screenshot: d.bool(forKey: "ewScreenshot"), open: d.string(forKey: "ewOpen"),
                             camera: cam.map { (lat: $0.0, lon: $0.1, zoom: $0.2) },
                             layers: d.string(forKey: "ewLayers").map { $0.split(separator: ",").compactMap { LayerID(rawValue: String($0)) } },
                             query: d.string(forKey: "ewQuery"),
                             projection: d.string(forKey: "ewProjection").flatMap(Projection.init(rawValue:)))
    }()

    static var isTesting: Bool { ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil }
}

@MainActor
@Observable
final class AppModel {
    /// The running app's model (diagnostics and app-hosted tests only).
    static weak var current: AppModel?

    let data = LiveData()
    let library = LocalLibrary()
    let flights = FlightService()
    let location = LocationService()

    var layers: LayerState { didSet { persistLayers(); data.setEnabled(layers.enabled); flights.setLayerOn(layers.isOn(.flights)) } }
    var projection: Projection { didSet { UserDefaults.standard.set(projection.rawValue, forKey: Keys.projection) } }
    var selection: Selection? {
        didSet {
            if selection != nil { Haptics.select() }
            noteActivity()
            if selection == nil { selectionOccluded = false }
            if case .aircraft(let hex)? = selection { flights.track(hex) } else { flights.track(nil) }
        }
    }
    var cameraRequest: CameraRequest? { didSet { noteActivity() } }
    var followSelection = false { didSet { flights.setFollowing(followSelection) } }

    var showLayers = false
    var showSearch = false
    var showSaved = false
    var showSettings = false
    var showOnboarding = false
    /// Text to put in the search field when the search sheet opens (e.g. a flight favourite).
    var searchSeed: String?

    // MARK: map state (written by the map coordinator)
    /// The style finished loading at least once (hides the launch placeholder).
    var mapReady = false
    /// Projection of the style that last finished loading (tests check the globe really loads).
    private(set) var loadedProjection: Projection?
    private(set) var styleError: String?
    private(set) var zoom: Double = 1.2
    private(set) var mapCenter = GeoPoint(lat: 30, lon: 60)
    private(set) var viewport: GeoBounds = .world
    /// Space covered by the panels over the map (points); the map centres its content in the rest.
    var mapInsets = UIEdgeInsets.zero
    /// The selected object is on the far side of the globe.
    var selectionOccluded = false
    var toast: Toast?
    var dismissedHints: Set<LayerHint> = []
    /// Last touch / fly / selection (drives the idle globe spin). Not observed by views.
    @ObservationIgnored private(set) var lastActivity = Date()
    /// The frame-rate watchdog may switch the globe to the flat map (off after the user picks the globe again).
    @ObservationIgnored private(set) var globeWatchdogEnabled = true
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    /// Live device conditions → frame plan (see FramePolicy in EarthWatchCore).
    private(set) var conditions = FrameConditions()
    var framePlan: FramePlan { FramePolicy.plan(conditions) }

    private enum Keys {
        static let layers = "ew.layers.v1"
        static let projection = "ew.projection"
        static let camera = "ew.camera.v1"
        static let onboarded = "ew.onboarded.v1"
    }

    init() {
        var initial = LayerState()
        if let d = UserDefaults.standard.data(forKey: Keys.layers), let s = try? JSONDecoder().decode(LayerState.self, from: d) {
            initial = s
        }
        let launch = LaunchOptions.current
        if let l = launch.layers { initial = LayerState(enabled: Set(l)) }
        // Server-only layers (air lanes) stay off when no Worker is configured.
        if !AppConfig.current.serverEnabled { for id in LayerCatalog.serverOnly { initial.set(id, false) } }
        layers = initial
        let saved = Projection(rawValue: UserDefaults.standard.string(forKey: Keys.projection) ?? "") ?? .globe
        projection = AppConfig.current.globeEnabled ? (launch.projection ?? saved) : .flat
        conditions.displayMaxFPS = UIScreen.main.maximumFramesPerSecond
        conditions.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        conditions.thermalState = ProcessInfo.processInfo.thermalState.rawValue
        conditions.reduceMotion = UIAccessibility.isReduceMotionEnabled
        globeWatchdogEnabled = !launch.screenshot && !LaunchOptions.isTesting
        if launch.screenshot {
            showOnboarding = launch.open == "onboarding"
        } else {
            showOnboarding = !UserDefaults.standard.bool(forKey: Keys.onboarded) && !LaunchOptions.isTesting
        }
        observeSystem()
        Self.current = self
    }

    func finishOnboarding() {
        UserDefaults.standard.set(true, forKey: Keys.onboarded)
        withAnimation(DS.Motion.sheet) { showOnboarding = false }
        noteActivity()
    }

    // MARK: map callbacks

    func styleLoaded(_ p: Projection) {
        if LaunchOptions.current.screenshot { print("EW style loaded \(p.rawValue) \(Date())") }
        loadedProjection = p
        styleError = nil
        if !mapReady { withAnimation(DS.Motion.gentle) { mapReady = true } }
    }

    func styleFailed(_ message: String) {
        if LaunchOptions.current.screenshot { print("EW style FAILED \(message)") }
        styleError = message
        if !mapReady { withAnimation(DS.Motion.gentle) { mapReady = true } }
    }

    func cameraChanged(center: GeoPoint, zoom z: Double, bounds: GeoBounds) {
        mapCenter = center
        if abs(z - zoom) > 0.05 { zoom = z }
        viewport = bounds
    }

    func noteActivity() { lastActivity = Date() }

    /// User picked a projection (button / settings). Picking the globe turns the watchdog off.
    func userSetProjection(_ p: Projection) {
        guard p != projection else { return }
        if p == .globe { globeWatchdogEnabled = false }
        withAnimation(DS.Motion.snappy) { projection = p }
        noteActivity()
        Haptics.toggle()
    }

    /// The watchdog saw a sustained low frame rate on the globe.
    func globeTooSlow() {
        guard globeWatchdogEnabled, projection == .globe else { return }
        globeWatchdogEnabled = false
        projection = .flat
        show(.globeFellBack)
    }

    func show(_ t: Toast) {
        toastTask?.cancel()
        withAnimation(DS.Motion.gentle) { toast = t }
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            withAnimation(DS.Motion.gentle) { self?.toast = nil }
        }
    }

    // MARK: hints

    /// The single most useful "why is this layer empty" hint for the current view.
    var layerHint: LayerHint? {
        guard mapReady else { return nil }
        let d = data
        let shipsInView = layers.isOn(.maritime) ? d.ships.values.lazy.filter { self.viewport.contains($0.point) }.prefix(1).count : 0
        var failedEmpty: Set<LayerID> = []
        if d.status[.earthquakes]?.failed == true && d.quakes.isEmpty { failedEmpty.insert(.earthquakes) }
        if d.status[.cctv]?.failed == true && d.cameras.isEmpty { failedEmpty.insert(.cctv) }
        if d.status[.global_incidents]?.failed == true && d.incidents.isEmpty { failedEmpty.insert(.global_incidents) }
        if d.status[.maritime]?.failed == true && d.ships.isEmpty { failedEmpty.insert(.maritime) }
        let f = flights
        let busy = f.notice == .rateLimited
        let input = LayerHints.Inputs(enabled: layers.enabled, viewport: viewport, zoom: zoom, shipsInView: shipsInView,
                                      aircraftZoomedOut: f.zoomedOutTooFar, aircraftQuotaOut: f.notice == .quotaOut,
                                      aircraftBusy: busy, satellitesCount: d.satelliteCount,
                                      satellitesFailed: d.status[.satellites]?.failed == true, failedEmpty: failedEmpty)
        return LayerHints.pick(input, dismissed: dismissedHints)
    }

    func perform(_ hint: LayerHint) {
        switch hint {
        case .shipsBalticOnly:
            if !layers.isOn(.maritime) { layers.set(.maritime, true) }
            fly(to: LayerHints.balticCenter, zoom: LayerHints.balticZoom)
        case .aircraftZoomIn:
            fly(to: mapCenter, zoom: 6.5)
        case .camerasZoomIn:
            fly(to: mapCenter, zoom: max(zoom, LayerHints.camerasMinZoom) + 1)
        default:
            break
        }
        Haptics.select()
    }

    func dismiss(_ hint: LayerHint) {
        withAnimation(DS.Motion.gentle) { _ = dismissedHints.insert(hint) }
    }

    // MARK: aircraft

    /// The home "Aircraft" button: layer on, and zoom in far enough for aircraft to appear.
    func showAircraftNearby() {
        if !layers.isOn(.flights) { withAnimation(DS.Motion.snappy) { layers.set(.flights, true) } }
        Haptics.toggle()
        dismissedHints.remove(.aircraftZoomIn)
        if NearbyPlanner.query(for: viewport) == nil || zoom < 5 {
            fly(to: mapCenter, zoom: 6.5)
        }
    }

    /// A flight found by search: select it, fly there, then let the camera follow it.
    func trackAircraft(_ a: Aircraft) {
        flights.adopt(a)
        followSelection = false
        selection = .aircraft(a.hex)
        fly(to: a.point, zoom: max(zoom, 7.5))
        followAfterFlight(a.hex)
    }

    /// Tapped on the map: aircraft are followed straight away (after a short glide onto them).
    func selectFromMap(_ sel: Selection?) {
        withAnimation(DS.Motion.card) { selection = sel }
        guard case .aircraft(let hex)? = sel, let p = flights.aircraft(hex)?.point else { return }
        followSelection = false
        fly(to: p, zoom: max(zoom, 6))
        followAfterFlight(hex)
    }

    private func followAfterFlight(_ hex: String) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.25))
            guard let self, self.selection == .aircraft(hex) else { return }
            self.followSelection = true
        }
    }

    /// Favourite flights are stored by callsign (or "hex:<icao>" when none was broadcast).
    static func favoriteRef(for a: Aircraft) -> String { a.callsign?.uppercased() ?? "hex:" + a.hex }

    func openFlightFavorite(_ f: Favorite) {
        Task { @MainActor in
            switch await flights.find(favoriteRef: f.refId) {
            case .found(let a): trackAircraft(a)
            default: show(.flightNotFound(f.title))
            }
        }
    }

    // MARK: my location

    func locateMe() {
        noteActivity()
        location.locate { [weak self] p in
            guard let self else { return }
            self.fly(to: p, zoom: max(self.zoom, 7))
        }
        if location.state == .denied { show(.locationDenied) }
    }

    func toggle(_ id: LayerID) {
        if id == .flights, !layers.isOn(.flights) { showAircraftNearby(); return }
        withAnimation(DS.Motion.snappy) { layers.set(id, !layers.isOn(id)) }
        if layers.isOn(id) { dismissedHints = dismissedHints.filter { !Self.hint($0, belongsTo: id) } }
        Haptics.toggle()
    }

    private static func hint(_ h: LayerHint, belongsTo id: LayerID) -> Bool {
        switch h {
        case .shipsBalticOnly: return id == .maritime
        case .aircraftZoomIn, .aircraftQuotaOut, .aircraftBusy: return id == .flights
        case .camerasZoomIn: return id == .cctv
        case .satellitesUnavailable: return id == .satellites
        case .offline(let l): return l == id
        }
    }

    /// The International Space Station: satellites on, select it, fly over it.
    func showISS() {
        if !layers.isOn(.satellites) { withAnimation(DS.Motion.snappy) { layers.set(.satellites, true) } }
        guard let e = data.satellites?.entry(norad: SatelliteField.issNorad),
              let g = try? e.propagator.geodetic(at: Date()) else { return }
        selection = .satellite(SatelliteField.issNorad)
        fly(to: g.point, zoom: max(zoom, 2.6))
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard let self, self.selection == .satellite(SatelliteField.issNorad) else { return }
            self.followSelection = true
        }
    }

    func fly(to p: GeoPoint, zoom: Double) {
        cameraRequest = CameraRequest(center: p, zoom: zoom)
    }

    /// Where the selected object is now (for "turn the globe to it").
    func selectionPoint() -> GeoPoint? {
        guard let sel = selection else { return nil }
        switch sel {
        case .vessel(let m): return data.ships[m]?.point ?? data.naval[m]?.point
        case .satellite(let n): return (try? data.satellites?.entry(norad: n)?.propagator.geodetic(at: Date()))?.point
        case .quake(let id): return data.quakes.first { $0.id == id }?.point
        case .incident(let id): return data.incidents.first { $0.id == id }?.point
        case .channel(let id): return data.channels.first { $0.id == id }?.point
        case .camera(let id): return data.cameras.first { $0.id == id }?.point
        case .aircraft(let hex): return flights.aircraft(hex)?.point
        }
    }

    func turnToSelection() {
        guard let p = selectionPoint() else { return }
        fly(to: p, zoom: zoom)
        if case .satellite? = selection { followSelection = true }
        if case .aircraft? = selection { followSelection = true }
    }

    func start() async {
        await data.warmStart()
        data.setEnabled(layers.enabled)
        flights.setLayerOn(layers.isOn(.flights))
        applyLaunchOptions()
    }

    private func applyLaunchOptions() {
        let o = LaunchOptions.current
        guard o.screenshot else { return }
        if let c = o.camera { fly(to: GeoPoint(lat: c.lat, lon: c.lon), zoom: c.zoom) }
        searchSeed = o.query
        switch o.open {
        case "layers": showLayers = true
        case "search": showSearch = true
        case "settings": showSettings = true
        case "saved": showSaved = true
        case "iss": Task { @MainActor in try? await Task.sleep(for: .seconds(8)); self.showISS() }
        // Promo recording only (promo branch): scripted moments for screen recordings.
        case "quake": Task { @MainActor in
            try? await Task.sleep(for: .seconds(10))
            if let q = self.data.quakes.max(by: { ($0.mag ?? 0) < ($1.mag ?? 0) }) {
                self.selectFromMap(.quake(q.id)); self.fly(to: GeoPoint(lat: q.lat, lon: q.lon), zoom: 3.2)
            }
        }
        case "flight":
            let c = o.camera.map { GeoPoint(lat: $0.lat, lon: $0.lon) }
            Task { @MainActor in
            for _ in 0..<12 {
                try? await Task.sleep(for: .seconds(5))
                let pick = self.flights.nearby.values.filter { $0.callsign != nil && !$0.onGround && ($0.speedKn ?? 0) > 150 }.min { a, b in
                    guard let c else { return false }
                    return abs(a.point.lat - c.lat) + abs(a.point.lon - c.lon) < abs(b.point.lat - c.lat) + abs(b.point.lon - c.lon)
                }
                if let pick { print("EW promo follow \(pick.callsign ?? pick.hex)"); self.selectFromMap(.aircraft(pick.hex)); break }
            }
        }
        case "toggle": Task { @MainActor in
            try? await Task.sleep(for: .seconds(14)); self.userSetProjection(.flat)
            try? await Task.sleep(for: .seconds(7)); self.userSetProjection(.globe)
        }
        default: break
        }
    }

    // MARK: last camera (cold start shows the map exactly where the user left it)

    struct SavedCamera: Codable { var lat: Double; var lon: Double; var zoom: Double; var bearing: Double }

    var savedCamera: SavedCamera? {
        get { UserDefaults.standard.data(forKey: Keys.camera).flatMap { try? JSONDecoder().decode(SavedCamera.self, from: $0) } }
        set { if !LaunchOptions.current.screenshot { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: Keys.camera) } }
    }

    // MARK: system observation

    func setInteracting(_ v: Bool) {
        if v { noteActivity() }
        if conditions.isInteracting != v { conditions.isInteracting = v }
    }
    func setHasMotion(_ v: Bool) { if conditions.hasMotion != v { conditions.hasMotion = v } }

    func scenePhaseChanged(_ phase: ScenePhase) {
        conditions.isForeground = (phase == .active)
        data.setActive(phase == .active)
        flights.setActive(phase == .active)
    }

    private func observeSystem() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.conditions.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled }
        }
        nc.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.conditions.thermalState = ProcessInfo.processInfo.thermalState.rawValue }
        }
        nc.addObserver(forName: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.conditions.reduceMotion = UIAccessibility.isReduceMotionEnabled }
        }
    }

    private func persistLayers() {
        UserDefaults.standard.set(try? JSONEncoder().encode(layers), forKey: Keys.layers)
    }
}
