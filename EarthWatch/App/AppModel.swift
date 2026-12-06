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
    var token = UUID()
}

@MainActor
@Observable
final class AppModel {
    let data = LiveData()
    let library = LocalLibrary()
    let flights = FlightService()

    var layers: LayerState { didSet { persistLayers(); data.setEnabled(layers.enabled); flights.setLayerOn(layers.isOn(.flights)) } }
    var projection: Projection { didSet { UserDefaults.standard.set(projection.rawValue, forKey: Keys.projection) } }
    var selection: Selection? {
        didSet {
            if selection != nil { Haptics.select() }
            if case .aircraft(let hex)? = selection { flights.track(hex) } else { flights.track(nil) }
        }
    }
    var cameraRequest: CameraRequest?
    var followSelection = false { didSet { flights.setFollowing(followSelection) } }

    var showLayers = false
    var showSearch = false
    var showSaved = false
    var showSettings = false

    /// Live device conditions → frame plan (see FramePolicy in EarthWatchCore).
    private(set) var conditions = FrameConditions()
    var framePlan: FramePlan { FramePolicy.plan(conditions) }

    private enum Keys {
        static let layers = "ew.layers.v1"
        static let projection = "ew.projection"
        static let camera = "ew.camera.v1"
    }

    init() {
        var initial = LayerState()
        if let d = UserDefaults.standard.data(forKey: Keys.layers), let s = try? JSONDecoder().decode(LayerState.self, from: d) {
            initial = s
        }
        // Server-only layers (air lanes) stay off when no Worker is configured.
        if !AppConfig.current.serverEnabled { for id in LayerCatalog.serverOnly { initial.set(id, false) } }
        layers = initial
        let saved = Projection(rawValue: UserDefaults.standard.string(forKey: Keys.projection) ?? "") ?? .globe
        projection = AppConfig.current.globeEnabled ? saved : .flat
        conditions.displayMaxFPS = UIScreen.main.maximumFramesPerSecond
        conditions.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        conditions.thermalState = ProcessInfo.processInfo.thermalState.rawValue
        conditions.reduceMotion = UIAccessibility.isReduceMotionEnabled
        observeSystem()
    }

    func start() async {
        await data.warmStart()
        data.setEnabled(layers.enabled)
        flights.setLayerOn(layers.isOn(.flights))
    }

    /// A flight found by search: select it, fly there, then let the camera follow it.
    func trackAircraft(_ a: Aircraft) {
        flights.adopt(a)
        followSelection = false
        selection = .aircraft(a.hex)
        fly(to: a.point, zoom: 7.5)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.4))
            guard let self, self.selection == .aircraft(a.hex) else { return }
            self.followSelection = true
        }
    }

    func toggle(_ id: LayerID) {
        withAnimation(DS.Motion.snappy) { layers.set(id, !layers.isOn(id)) }
        Haptics.toggle()
    }

    func fly(to p: GeoPoint, zoom: Double) {
        cameraRequest = CameraRequest(center: p, zoom: zoom)
    }

    // MARK: last camera (cold start shows the map exactly where the user left it)

    struct SavedCamera: Codable { var lat: Double; var lon: Double; var zoom: Double; var bearing: Double }

    var savedCamera: SavedCamera? {
        get { UserDefaults.standard.data(forKey: Keys.camera).flatMap { try? JSONDecoder().decode(SavedCamera.self, from: $0) } }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: Keys.camera) }
    }

    // MARK: system observation

    func setInteracting(_ v: Bool) { if conditions.isInteracting != v { conditions.isInteracting = v } }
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
