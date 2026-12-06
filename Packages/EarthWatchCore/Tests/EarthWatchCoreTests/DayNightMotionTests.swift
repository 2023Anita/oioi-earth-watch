import XCTest
@testable import EarthWatchCore

final class DayNightTests: XCTestCase {
    func date(_ s: String) -> Date { ISO8601.parse(s)! }

    func testSubsolarPointMatchesVisualDraft() {
        // The approved draft used T0 = 2026-12-06 00:40 UTC → 22.46°S, 167.70°E.
        let p = Solar.subsolarPoint(date("2026-12-06T00:40:00Z"))
        XCTAssertEqual(p.lat, -22.46, accuracy: 0.05)
        XCTAssertEqual(p.lon, 167.70, accuracy: 0.1)
    }

    func testSolsticeAndEquinoxDeclination() {
        XCTAssertEqual(Solar.subsolarPoint(date("2026-06-21T08:24:00Z")).lat, 23.43, accuracy: 0.05)
        XCTAssertEqual(Solar.subsolarPoint(date("2026-03-20T14:46:00Z")).lat, 0, accuracy: 0.05)
    }

    func testTerminatorIsNinetyDegreesFromSun() {
        let d = date("2026-12-06T00:40:00Z")
        let sun = Solar.subsolarPoint(d)
        let line = Terminator.line(at: d, samples: 73)
        XCTAssertEqual(line.count, 73)
        for p in line {
            XCTAssertEqual(GeoMath.distanceKm(p, sun) / GeoMath.earthRadiusKm / GeoMath.deg, 90, accuracy: 0.01)
        }
    }

    func testNightPolygonClassifiesDayAndNight() {
        let d = date("2026-12-06T00:40:00Z")
        let ring = Terminator.nightPolygon(at: d)
        XCTAssertEqual(ring.first, ring.last)
        // Antarctic summer: south pole lit, north pole dark; the polygon closes at the dark pole.
        XCTAssertTrue(ring.dropLast().contains { $0.lat == 85 })
        XCTAssertTrue(Solar.isDaylight(at: GeoPoint(lat: -22, lon: 167), date: d))
        XCTAssertFalse(Solar.isDaylight(at: GeoPoint(lat: 22, lon: -13), date: d))
        // Twilight band polygons stay well-formed.
        XCTAssertEqual(Terminator.nightPolygon(at: d, offsetDeg: 12).count, ring.count)
    }
}

final class MotionTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_796_517_600)

    func testDeadReckoningNorth() {
        let fix = MotionFix(point: GeoPoint(lat: 60, lon: 20), speedKn: 10, courseDeg: 0, time: t0)
        let p = DeadReckoning.position(of: fix, at: t0.addingTimeInterval(600), policy: .ship)
        XCTAssertEqual(GeoMath.distanceKm(fix.point, p), 10 * 1.852 / 6, accuracy: 1e-6)
        XCTAssertGreaterThan(p.lat, 60)
        XCTAssertEqual(p.lon, 20, accuracy: 1e-9)
    }

    func testExtrapolationIsClamped() {
        let fix = MotionFix(point: GeoPoint(lat: 0, lon: 0.5), speedKn: 20, courseDeg: 90, time: t0)
        let a = DeadReckoning.position(of: fix, at: t0.addingTimeInterval(15 * 60), policy: .ship)
        let b = DeadReckoning.position(of: fix, at: t0.addingTimeInterval(5 * 3600), policy: .ship)
        XCTAssertEqual(a, b)
        XCTAssertEqual(DeadReckoning.position(of: fix, at: t0.addingTimeInterval(600), policy: .still), fix.point)
    }

    func testUnknownCourseAndAISSentinels() {
        let f = MotionFix(point: GeoPoint(lat: 1, lon: 1), speedKn: 12, courseDeg: 360, headingDeg: 511, time: t0)
        XCTAssertNil(f.courseDeg)
        XCTAssertNil(f.headingDeg)
        XCTAssertFalse(f.isMoving)
    }

    func testBlendStartsWhereMarkerIsDrawnAndConverges() {
        var m = TrackedMotion(fix: MotionFix(point: GeoPoint(lat: 60, lon: 20), speedKn: 12, courseDeg: 90, time: t0), policy: .ship)
        let now = t0.addingTimeInterval(60)
        let drawn = m.position(at: now)
        // A new report slightly north of the extrapolated path.
        m.update(MotionFix(point: GeoPoint(lat: 60.002, lon: 20.04), speedKn: 12, courseDeg: 85, time: now), now: now)
        XCTAssertLessThan(GeoMath.distanceKm(m.position(at: now), drawn), 1e-6, "no jump on update")
        let later = now.addingTimeInterval(MotionPolicy.ship.blendDuration + 0.01)
        let target = DeadReckoning.position(of: m.fix, at: later, policy: .ship)
        XCTAssertLessThan(GeoMath.distanceKm(m.position(at: later), target), 1e-6)
        XCTAssertTrue(m.isAnimating(at: now.addingTimeInterval(0.3)))
    }

    func testLargeCorrectionSnaps() {
        var m = TrackedMotion(fix: MotionFix(point: GeoPoint(lat: 60, lon: 20), speedKn: 0, courseDeg: nil, time: t0), policy: .ship)
        let now = t0.addingTimeInterval(5)
        m.update(MotionFix(point: GeoPoint(lat: 61, lon: 20), speedKn: 0, courseDeg: nil, time: now), now: now)
        XCTAssertEqual(m.position(at: now), GeoPoint(lat: 61, lon: 20))
    }

    func testStaleReportIgnored() {
        var m = TrackedMotion(fix: MotionFix(point: GeoPoint(lat: 1, lon: 1), speedKn: 0, courseDeg: nil, time: t0), policy: .ship)
        m.update(MotionFix(point: GeoPoint(lat: 2, lon: 2), speedKn: 0, courseDeg: nil, time: t0.addingTimeInterval(-10)), now: t0)
        XCTAssertEqual(m.fix.point, GeoPoint(lat: 1, lon: 1))
    }

    func testAngleAndEase() {
        XCTAssertEqual(lerpAngle(350, 10, 0.5), 0, accuracy: 1e-9)
        XCTAssertEqual(lerpAngle(10, 350, 0.25), 5, accuracy: 1e-9)
        XCTAssertEqual(easeInOut(0), 0)
        XCTAssertEqual(easeInOut(1), 1)
        XCTAssertEqual(easeInOut(0.5), 0.5, accuracy: 1e-12)
    }

    func testTrackInterpolationAcrossAntimeridian() {
        let s = [TrackInterpolation.Sample(time: t0, point: GeoPoint(lat: 0, lon: 179.9)),
                 TrackInterpolation.Sample(time: t0.addingTimeInterval(100), point: GeoPoint(lat: 0, lon: -179.9))]
        let mid = TrackInterpolation.position(in: s, at: t0.addingTimeInterval(50))!
        XCTAssertEqual(abs(mid.lon), 180, accuracy: 1e-6)
        XCTAssertEqual(TrackInterpolation.position(in: s, at: t0.addingTimeInterval(-5)), s[0].point)
        XCTAssertNil(TrackInterpolation.position(in: [], at: t0))
    }
}
