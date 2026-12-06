import XCTest
@testable import EarthWatchCore

final class OrbitTests: XCTestCase {
    // Vallado et al. 2006 verification case, satellite 00005 (Vanguard 1).
    let l1 = "1 00005U 58002B   00179.78495062  .00000023  00000-0  28098-4 0  4753"
    let l2 = "2 00005  34.2682 348.7242 1859667 331.7664  19.3264 10.82419157413667"

    func fixture(_ name: String) throws -> String {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    func testTLEFields() throws {
        let t = try TLEParser.parse(name: "VANGUARD 1", line1: l1, line2: l2)
        XCTAssertEqual(t.noradId, 5)
        XCTAssertEqual(t.inclinationDeg, 34.2682, accuracy: 1e-9)
        XCTAssertEqual(t.eccentricity, 0.1859667, accuracy: 1e-12)
        XCTAssertEqual(t.bstar, 0.28098e-4, accuracy: 1e-12)
        XCTAssertEqual(t.meanMotion, 10.82419157, accuracy: 1e-8)
        // epoch 2000 day 179.78495062 → JD 2451723.28495062
        XCTAssertEqual(t.epochJD, 2451723.28495062, accuracy: 1e-7)
    }

    func testExpField() {
        XCTAssertEqual(TLEParser.parseExpField(" 00000+0"), 0)
        XCTAssertEqual(TLEParser.parseExpField("-11606-4"), -0.11606e-4, accuracy: 1e-15)
        XCTAssertEqual(TLEParser.parseExpField("15106-3"), 0.15106e-3, accuracy: 1e-15)
    }

    func testSGP4MatchesReferenceVectors() throws {
        let p = try SGP4Propagator(try TLEParser.parse(name: nil, line1: l1, line2: l2))
        XCTAssertFalse(p.isDeepSpace)
        let s0 = try p.propagate(minutes: 0)
        XCTAssertEqual(s0.r.x, 7022.46529266, accuracy: 1e-3)
        XCTAssertEqual(s0.r.y, -1400.08296755, accuracy: 1e-3)
        XCTAssertEqual(s0.r.z, 0.03995155, accuracy: 1e-3)
        XCTAssertEqual(s0.v.x, 1.893841015, accuracy: 1e-6)
        XCTAssertEqual(s0.v.y, 6.405893759, accuracy: 1e-6)
        XCTAssertEqual(s0.v.z, 4.534807250, accuracy: 1e-6)
        let s360 = try p.propagate(minutes: 360)
        XCTAssertEqual(s360.r.x, -7154.03120202, accuracy: 1e-2)
        XCTAssertEqual(s360.r.y, -3783.17682504, accuracy: 1e-2)
        XCTAssertEqual(s360.r.z, -3536.19412294, accuracy: 1e-2)
    }

    func testISSAltitudeFromRealSnapshot() throws {
        let tles = TLEParser.parseMany(try fixture("tle-stations.txt"))
        XCTAssertGreaterThan(tles.count, 10)
        let iss = try XCTUnwrap(tles.first { $0.noradId == 25544 })
        let p = try SGP4Propagator(iss)
        for h in stride(from: 0.0, through: 24, by: 3) {
            let g = try p.geodetic(at: iss.epochDate.addingTimeInterval(h * 3600))
            XCTAssertTrue((370...460).contains(g.altitudeKm), "ISS altitude \(g.altitudeKm)")
            XCTAssertLessThanOrEqual(abs(g.point.lat), 52.0) // geodetic latitude can exceed inclination slightly
        }
    }

    func testDeepSpaceFallbackGPS() throws {
        let gps = try XCTUnwrap(TLEParser.parseMany(try fixture("tle-gps-ops.txt")).first)
        let p = try SGP4Propagator(gps)
        XCTAssertTrue(p.isDeepSpace)
        let g = try p.geodetic(at: gps.epochDate.addingTimeInterval(7200))
        XCTAssertEqual(g.altitudeKm, 20200, accuracy: 600)
        XCTAssertLessThanOrEqual(abs(g.point.lat), 56)
    }

    func testSatelliteFieldAndGroundTrack() throws {
        let sets = TLEParser.parseMany(try fixture("tle-stations.txt")).map { [$0.name, $0.line1, $0.line2] }
        let field = SatelliteField(catalog: SatelliteCatalog(groups: [TLEGroup(group: "stations", sets: sets)]))
        XCTAssertEqual(field.count, Set(sets.map { $0[1] }).count)
        let date = try XCTUnwrap(field.entry(norad: 25544)).tle.epochDate
        XCTAssertFalse(field.positions(at: date).isEmpty)
        let track = field.groundTrack(norad: 25544, around: date)
        XCTAssertFalse(track.future.isEmpty)
        for line in track.past + track.future {
            for (a, b) in zip(line, line.dropFirst()) { XCTAssertLessThan(abs(a.lon - b.lon), 180) }
        }
    }

    func testGMSTKnownValue() {
        // Vallado example 3-5: 1992-08-20 12:14 UT1 → GMST 152.578788°
        let jd = Astro.julianDate(year: 1992, month: 8, day: 20, hour: 12, minute: 14, second: 0)
        XCTAssertEqual(Astro.gmst(jd) / GeoMath.deg, 152.578788, accuracy: 1e-4)
    }
}
