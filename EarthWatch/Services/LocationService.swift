// OiOi Earth Watch · "My location": When In Use only, one fix per tap, used on this device to centre
// the map. Nothing is stored or uploaded (the aircraft layer only ever sends the map centre rounded to
// 0.1°, see NearbyPlanner). No background location, no significant-change monitoring.
// Copyright (c) 2026 Lixin Yin. MIT License.

import Foundation
import CoreLocation
import Observation
import EarthWatchCore

@MainActor
@Observable
final class LocationService: NSObject, CLLocationManagerDelegate {
    enum State: Equatable { case idle, asking, locating, denied, failed }

    private(set) var state: State = .idle
    private(set) var authorization: CLAuthorizationStatus
    /// The last fix this session (memory only).
    private(set) var lastFix: GeoPoint?
    /// Set when the user has granted access and asked for their position (shows the puck).
    private(set) var showsPuck = false

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var pending: ((GeoPoint) -> Void)?

    override init() {
        authorization = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    var isAuthorized: Bool { authorization == .authorizedWhenInUse || authorization == .authorizedAlways }

    /// Asks for permission when needed, then delivers one fix.
    func locate(_ then: @escaping (GeoPoint) -> Void) {
        pending = then
        switch manager.authorizationStatus {
        case .notDetermined:
            state = .asking
            manager.requestWhenInUseAuthorization()
        case .restricted, .denied:
            state = .denied
            pending = nil
        default:
            state = .locating
            showsPuck = true
            manager.requestLocation()
        }
    }

    func clearError() { if state == .denied || state == .failed { state = .idle } }

    // MARK: CLLocationManagerDelegate

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        let status = m.authorizationStatus
        Task { @MainActor in
            self.authorization = status
            switch status {
            case .authorizedWhenInUse, .authorizedAlways:
                if self.pending != nil {
                    self.state = .locating
                    self.showsPuck = true
                    self.manager.requestLocation()
                }
            case .denied, .restricted:
                if self.state == .asking { self.state = .denied }
                self.pending = nil
                self.showsPuck = false
            default:
                break
            }
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let c = locations.last?.coordinate else { return }
        Task { @MainActor in
            let p = GeoPoint(lat: c.latitude, lon: c.longitude)
            self.lastFix = p
            self.state = .idle
            let cb = self.pending
            self.pending = nil
            cb?(p)
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            // A fix may still arrive; only report when nothing came at all.
            if self.lastFix == nil { self.state = .failed }
            else if let p = self.lastFix, let cb = self.pending { self.state = .idle; self.pending = nil; cb(p) }
        }
    }
}
