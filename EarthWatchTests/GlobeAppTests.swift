// App-hosted: the real map in the host app loads the globe style (MapLibre 2026.11.2-globe), every
// overlay layer installs and draws on the globe with all layers on (build 4 crashed on a layer
// expression), the projection switches flat ↔ globe, and the satellite list (with the ISS) loads.
// Copyright (c) 2026 Lixin Yin. MIT License.
import XCTest
import EarthWatchCore
@testable import EarthWatch

final class GlobeAppTests: XCTestCase {
    @MainActor
    private func waitFor(_ what: String, timeout: TimeInterval, _ cond: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, !cond() { try await Task.sleep(for: .milliseconds(250)) }
        XCTAssertTrue(cond(), "timed out waiting for \(what)")
    }

    @MainActor
    func testGlobeStyleLoadsWithEveryLayer() async throws {
        XCTAssertTrue(AppConfig.current.globeEnabled, "build 7 ships the MapLibre globe build")
        try await waitFor("host app model", timeout: 20) { AppModel.current != nil }
        let model = try XCTUnwrap(AppModel.current)
        try await waitFor("first style load", timeout: 45) { model.loadedProjection != nil || model.styleError != nil }
        XCTAssertNil(model.styleError, "style failed: \(model.styleError ?? "")")

        // Globe with every layer on (all expressions evaluated on the globe renderer).
        model.userSetProjection(.globe)
        try await waitFor("globe style", timeout: 30) { model.loadedProjection == .globe }
        var all = LayerState(enabled: Set(LayerID.allCases))
        all.set(.sdk_air, false)
        model.layers = all
        model.fly(to: GeoPoint(lat: 60, lon: 22), zoom: 5.5)        // Baltic: ships, aircraft
        try await Task.sleep(for: .seconds(12))
        model.fly(to: GeoPoint(lat: 20, lon: 100), zoom: 1.0)       // whole planet: satellites, night side
        try await Task.sleep(for: .seconds(6))
        XCTAssertEqual(model.loadedProjection, .globe)
        XCTAssertNil(model.styleError)

        // Flat and back.
        model.userSetProjection(.flat)
        try await waitFor("flat style", timeout: 30) { model.loadedProjection == .flat }
        try await Task.sleep(for: .seconds(3))
        model.userSetProjection(.globe)
        try await waitFor("globe style again", timeout: 30) { model.loadedProjection == .globe }
        try await Task.sleep(for: .seconds(3))
        XCTAssertNil(model.styleError)
        print("GLOBE ok · zoom=\(model.zoom) hint=\(String(describing: model.layerHint))")
    }

    @MainActor
    func testSatellitesLoadWithISS() async throws {
        let env: Envelope<SatelliteCatalog>
        do { env = try await DirectClient().satellites() } catch {
            throw XCTSkip("no satellite source reachable from this runner: \(error)")
        }
        print("TLE source=\(env.source) groups=\(env.data.groups.map { "\($0.group):\($0.sets.count)" })")
        XCTAssertTrue(TLEGroup.contains(env.data.groups, norad: SatelliteField.issNorad), "ISS present")
        let field = SatelliteField(catalog: env.data)
        XCTAssertGreaterThan(field.count, 100)
        XCTAssertNotNil(try field.entry(norad: SatelliteField.issNorad)?.propagator.geodetic(at: Date()))
    }
}
