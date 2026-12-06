// Globe spin, frame-rate watchdog, empty-layer hints, satellite fallbacks, coarse aircraft queries.
// Copyright (c) 2026 Lixin Yin. MIT License.
import XCTest
@testable import EarthWatchCore

final class GlobeTests: XCTestCase {
    func testSpinOnlyWhenIdleOnTheGlobe() {
        var i = GlobeSpin.Inputs(globe: true, idleFor: 20, zoom: 1.2, hasSelection: false, reduceMotion: false,
                                 foreground: true, interacting: false)
        XCTAssertTrue(GlobeSpin.shouldSpin(i))
        i.idleFor = 2; XCTAssertFalse(GlobeSpin.shouldSpin(i)); i.idleFor = 20
        i.globe = false; XCTAssertFalse(GlobeSpin.shouldSpin(i)); i.globe = true
        i.interacting = true; XCTAssertFalse(GlobeSpin.shouldSpin(i)); i.interacting = false
        i.hasSelection = true; XCTAssertFalse(GlobeSpin.shouldSpin(i)); i.hasSelection = false
        i.reduceMotion = true; XCTAssertFalse(GlobeSpin.shouldSpin(i)); i.reduceMotion = false
        i.zoom = 5; XCTAssertFalse(GlobeSpin.shouldSpin(i))
    }

    func testSpinStepWrapsAndClamps() {
        XCTAssertEqual(GlobeSpin.step(lon: 10, dt: 0.05), 10 - GlobeSpin.degreesPerSecond * 0.05, accuracy: 1e-9)
        XCTAssertEqual(GlobeSpin.step(lon: -179.95, dt: 0.05), 179.95, accuracy: 1e-6)
        // A 3-second hitch moves no more than one 0.1 s step.
        XCTAssertEqual(GlobeSpin.step(lon: 0, dt: 3), -GlobeSpin.degreesPerSecond * 0.1, accuracy: 1e-9)
    }

    func testFrameRateMonitorTripsOnlyOnSustainedLowRate() {
        var m = FrameRateMonitor()
        var t = 0.0
        var tripped = false
        // 60 fps for 10 s: never trips.
        for _ in 0..<600 { t += 1.0 / 60; tripped = tripped || m.frame(at: t, moving: true) }
        XCTAssertFalse(tripped)
        // A finger resting (no frames for 3 s) is not slowness.
        t += 3
        XCTAssertFalse(m.frame(at: t, moving: true))
        // 12 fps sustained for 7 s: trips once (3 windows of 2 s).
        var trips = 0
        for _ in 0..<84 { t += 1.0 / 12; if m.frame(at: t, moving: true) { trips += 1 } }
        XCTAssertEqual(trips, 1)
        // Not moving: frames are ignored.
        m.reset()
        for _ in 0..<200 { t += 0.2; XCTAssertFalse(m.frame(at: t, moving: false)) }
    }

    func testHints() {
        let europe = GeoBounds(south: 35, west: -10, north: 60, east: 30)
        let pacific = GeoBounds(south: -10, west: 150, north: 30, east: -150)
        var i = LayerHints.Inputs(enabled: [.maritime], viewport: pacific, zoom: 4)
        XCTAssertEqual(LayerHints.pick(i), .shipsBalticOnly)
        i.viewport = europe; i.shipsInView = 300
        XCTAssertNil(LayerHints.pick(i))
        XCTAssertTrue(LayerHints.viewTouchesBaltic(europe))
        XCTAssertFalse(LayerHints.viewTouchesBaltic(pacific))
        // Aircraft first, then the rest; dismissed hints are skipped.
        i = LayerHints.Inputs(enabled: [.flights, .maritime, .cctv], viewport: pacific, zoom: 2, aircraftZoomedOut: true)
        XCTAssertEqual(LayerHints.pick(i), .aircraftZoomIn)
        XCTAssertEqual(LayerHints.pick(i, dismissed: [.aircraftZoomIn]), .shipsBalticOnly)
        XCTAssertEqual(LayerHints.pick(i, dismissed: [.aircraftZoomIn, .shipsBalticOnly]), .camerasZoomIn)
        i.aircraftQuotaOut = true
        XCTAssertEqual(LayerHints.pick(i), .aircraftQuotaOut)
        // Satellites: only when nothing could be loaded.
        i = LayerHints.Inputs(enabled: [.satellites], viewport: europe, zoom: 1, satellitesCount: 0, satellitesFailed: true)
        XCTAssertEqual(LayerHints.pick(i), .satellitesUnavailable)
        i.satellitesCount = 1700
        XCTAssertNil(LayerHints.pick(i))
        i = LayerHints.Inputs(enabled: [.earthquakes], viewport: europe, zoom: 1, failedEmpty: [.earthquakes])
        XCTAssertEqual(LayerHints.pick(i), .offline(.earthquakes))
        XCTAssertTrue(LayerHint.shipsBalticOnly.actionable)
        XCTAssertFalse(LayerHint.aircraftQuotaOut.actionable)
    }

    func testSatNOGSFallbackParsing() throws {
        let json = """
        [{"tle0":"0 ISS (ZARYA)","tle1":"1 25544U 98067A   26339.58527719  .00008110  00000-0  15126-3 0  9995","tle2":"2 25544  51.6300 171.8451 0007313  97.7065 262.4754 15.49733082598321","norad_cat_id":25544},
         {"tle0":"0 ALOS-4","tle1":"1 60182U 24123A   26340.08122438  .00001321  00000-0  18375-3 0  9996","tle2":"2 60182  97.9238  74.7881 0001375 107.0498 253.0864 14.79467427131292","norad_cat_id":60182},
         {"tle0":"broken","tle1":null,"tle2":null,"norad_cat_id":1}]
        """
        let groups = SatNOGSParser.groups(Data(json.utf8))
        XCTAssertEqual(groups.map(\.group), ["stations", "satnogs"])
        XCTAssertEqual(groups[0].sets[0][0], "ISS (ZARYA)")
        XCTAssertTrue(TLEGroup.contains(groups, norad: SatelliteField.issNorad))
        XCTAssertFalse(TLEGroup.contains(groups, norad: 48274))
        let field = SatelliteField(catalog: SatelliteCatalog(groups: groups))
        XCTAssertEqual(field.count, 2)
        XCTAssertEqual(field.entry(norad: 25544)?.group, .stations)
        XCTAssertEqual(field.entry(norad: 60182)?.group, .other)
        XCTAssertTrue(SatNOGSParser.groups(Data("not json".utf8)).isEmpty)
    }

    func testAircraftQueryCentreIsCoarse() throws {
        // A view centred on a precise point: the query carries 1 decimal place only.
        let b = GeoBounds(south: 31.2345, west: 121.4321, north: 31.4567, east: 121.6789)
        let q = try XCTUnwrap(NearbyPlanner.query(for: b))
        XCTAssertEqual(q.center.lat, 31.3, accuracy: 1e-9)
        XCTAssertEqual(q.center.lon, 121.6, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(q.radiusNm, 10)
    }

    func testLiveSatellitesHaveTheISS() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EW_LIVE_TLE"] == "1", "set EW_LIVE_TLE=1 to hit CelesTrak / SatNOGS")
        let env = try await DirectClient().satellites()
        print("TLE source=\(env.source) groups=\(env.data.groups.map { "\($0.group):\($0.sets.count)" })")
        XCTAssertTrue(TLEGroup.contains(env.data.groups, norad: SatelliteField.issNorad))
    }
}
