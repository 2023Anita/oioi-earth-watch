// Live aircraft (adsb.lol): parsing, search classification, daily allowance, nearby planning, routes.
// The live check runs only with EW_LIVE=1 and costs one request of the 500/day allowance.
// Copyright (c) 2026 Lixin Yin. MIT License.

import XCTest
@testable import EarthWatchCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class FlightTests: XCTestCase {
    // Shape copied from a real /v2/point response (trimmed).
    let sample = """
    {"ac":[
    {"hex":"4007f2","type":"adsb_icao","flight":"BAW58L  ","r":"G-YMMG","t":"B772","alt_baro":3725,"alt_geom":4550,"gs":199.1,"track":69.11,"baro_rate":-1216,"squawk":"4005","lat":51.474106,"lon":-0.812840,"seen_pos":0.123,"seen":0.0},
    {"hex":"42592e","type":"adsb_icao_nt","flight":"SQB09   ","alt_baro":"ground","gs":0.0,"category":"C2","lat":51.281261,"lon":-0.773701,"seen_pos":2.0},
    {"hex":"~2a1b3c","type":"tisb_other","alt_baro":1200,"seen":1.0},
    {"hex":"abc123","lastPosition":{"lat":50.1,"lon":8.6,"seen_pos":40},"alt_baro":36000,"gs":450,"track":90}
    ],"msg":"No error","now":1796531809500,"total":4}
    """.data(using: .utf8)!

    func testParseAircraft() throws {
        let (ac, now) = try ADSBParser.parse(sample)
        XCTAssertEqual(now.timeIntervalSince1970, 1796531809.5, accuracy: 0.01)
        XCTAssertEqual(ac.count, 3, "no-position target dropped, lastPosition used")
        let a = ac[0]
        XCTAssertEqual(a.hex, "4007f2")
        XCTAssertEqual(a.callsign, "BAW58L")
        XCTAssertEqual(a.registration, "G-YMMG")
        XCTAssertEqual(a.type, "B772")
        XCTAssertEqual(a.altFt, 3725)
        XCTAssertEqual(a.speedKn ?? 0, 199.1, accuracy: 0.01)
        XCTAssertEqual(a.trackDeg ?? 0, 69.11, accuracy: 0.01)
        XCTAssertFalse(a.onGround)
        XCTAssertTrue(a.motionFix.isMoving)
        let g = ac[1]
        XCTAssertTrue(g.onGround)
        XCTAssertNil(g.altFt)
        XCTAssertNil(g.registration)
        XCTAssertEqual(g.displayName, "SQB09")
        XCTAssertEqual(ac[2].displayName, "ABC123")
        XCTAssertEqual(ac[2].time.timeIntervalSince(now), -40, accuracy: 0.01)
    }

    func testParseEmptyAndGarbage() throws {
        let empty = #"{"ac":[],"msg":"No error","now":1796531810502,"total":0}"#.data(using: .utf8)!
        XCTAssertEqual(try ADSBParser.parse(empty).aircraft.count, 0)
        XCTAssertThrowsError(try ADSBParser.parse(Data("<html>".utf8)))
    }

    func testQueryCandidates() {
        XCTAssertEqual(FlightQuery.candidates("afr279"), [.callsign("AFR279")])
        XCTAssertEqual(FlightQuery.candidates("CA 981"), [.callsign("CCA981")])
        XCTAssertEqual(FlightQuery.candidates("MU0587"), [.callsign("CES587")])
        XCTAssertEqual(FlightQuery.candidates("G-XWBA"), [.registration("G-XWBA")])
        XCTAssertEqual(FlightQuery.candidates("B1234"), [.registration("B-1234")])
        XCTAssertEqual(FlightQuery.candidates("N123AB").first, .registration("N123AB"))
        XCTAssertEqual(FlightQuery.candidates("JA873A").first, .registration("JA873A"))
        XCTAssertEqual(FlightQuery.candidates("3965a1"), [.hex("3965a1")])
        XCTAssertFalse(FlightQuery.looksLikeFlight("Tokyo"), "place names never trigger a lookup")
        XCTAssertFalse(FlightQuery.looksLikeFlight("東京1"))
        XCTAssertFalse(FlightQuery.looksLikeFlight("a"))
        XCTAssertLessThanOrEqual(FlightQuery.candidates("N12345").count, 3)
        XCTAssertEqual(ADSBClient.url(.callsign("CCA981")).absoluteString, "https://api.adsb.lol/v2/callsign/CCA981")
        XCTAssertEqual(ADSBClient.url(NearbyQuery(center: GeoPoint(lat: 51.47, lon: -0.45), radiusNm: 30)).absoluteString,
                       "https://api.adsb.lol/v2/point/51.470/-0.450/30")
    }

    func testQuotaLevelsAndServerHeaders() {
        let t0 = Date(timeIntervalSince1970: 1_796_500_000)
        var q = ADSBQuota(now: t0)
        XCTAssertEqual(q.level, .normal)
        XCTAssertEqual(q.backgroundInterval(base: 30), 30)
        for _ in 0..<310 { q.record(now: t0) }
        XCTAssertEqual(q.level, .slow)
        XCTAssertEqual(q.backgroundInterval(base: 30), 60)
        q.adopt(RateHeaders(limit: 500, remaining: 60, resetIn: 3600), now: t0)
        XCTAssertEqual(q.used, 440)
        XCTAssertEqual(q.level, .critical)
        q.adopt(RateHeaders(limit: 500, remaining: 5, resetIn: 3600), now: t0)
        XCTAssertEqual(q.level, .exhausted)
        XCTAssertNil(q.backgroundInterval(base: 30), "automatic refresh pauses")
        XCTAssertTrue(q.allowsUserSearch, "a few requests are kept for the user's own search")
        q.roll(now: t0.addingTimeInterval(3601))
        XCTAssertEqual(q.used, 0, "new window")

        let h = RateHeaders { ["x-ratelimit-limit": "500, 500;w=86400", "x-ratelimit-remaining": "397", "x-ratelimit-reset": "69791"][$0] }
        XCTAssertEqual(h, RateHeaders(limit: 500, remaining: 397, resetIn: 69791))
        XCTAssertEqual(RateHeaders.retryAfter("120"), 120)
        XCTAssertEqual(RateHeaders.retryAfter(nil), 60)
        XCTAssertEqual(RateHeaders.retryAfter("1"), 10)
        let now = Date(timeIntervalSince1970: 1_796_531_800)
        XCTAssertEqual(RateHeaders.retryAfter("Sun, 06 Dec 2026 04:38:20 GMT", now: now), 100, accuracy: 1)
    }

    func testNearbyPlanner() throws {
        // ~1.5° box around Heathrow → well under 250 NM.
        let small = GeoBounds(south: 50.7, west: -1.5, north: 52.2, east: 0.6)
        let q = try XCTUnwrap(NearbyPlanner.query(for: small))
        XCTAssertLessThanOrEqual(q.radiusNm, 250)
        XCTAssertGreaterThan(q.radiusNm, 40)
        // Whole of Europe → too far out: zoom-in hint instead of a request.
        XCTAssertNil(NearbyPlanner.query(for: GeoBounds(south: 35, west: -10, north: 60, east: 30)))
        XCTAssertNil(NearbyPlanner.query(for: .world))
        // View radius between 250 and the hint threshold → capped at 250.
        let mid = try XCTUnwrap(NearbyPlanner.query(for: GeoBounds(south: 46, west: -4, north: 54, east: 4)))
        XCTAssertEqual(mid.radiusNm, 250)
        // A small pan stays covered; a big one does not.
        let panned = try XCTUnwrap(NearbyPlanner.query(for: GeoBounds(south: 50.75, west: -1.45, north: 52.25, east: 0.65)))
        XCTAssertTrue(NearbyPlanner.covers(q, panned))
        let far = try XCTUnwrap(NearbyPlanner.query(for: GeoBounds(south: 40, west: 2, north: 41.5, east: 4)))
        XCTAssertFalse(NearbyPlanner.covers(q, far))
    }

    func testRoutes() throws {
        let json = """
        [{"callsign":"JBU1088","airport_codes":"KFLL-KALB","_airport_codes_iata":"FLL-ALB","plausible":1,
          "_airports":[{"name":"Fort Lauderdale Hollywood International Airport","icao":"KFLL","iata":"FLL","location":"Fort Lauderdale","countryiso2":"US","lat":26.072599,"lon":-80.152702},
                       {"name":"Albany International Airport","icao":"KALB","iata":"ALB","location":"Albany","countryiso2":"US","lat":42.748299,"lon":-73.801697}]}]
        """.data(using: .utf8)!
        let r = try XCTUnwrap(ADSBParser.parseRoutes(json).first)
        XCTAssertEqual(r.origin?.code, "FLL")
        XCTAssertEqual(r.destination?.code, "ALB")
        XCTAssertEqual(r.plausible, true)
        XCTAssertTrue(r.isPlausible(for: GeoPoint(lat: 35, lon: -77)), "on the way")
        XCTAssertFalse(r.isPlausible(for: GeoPoint(lat: 51.5, lon: -0.4)), "London is not on FLL→ALB")
        XCTAssertTrue(ADSBParser.parseRoutes(Data()).isEmpty)
        XCTAssertTrue(ADSBParser.parseRoutes(Data("[]".utf8)).isEmpty)
    }

    func testLiveNearby() async throws {
        guard ProcessInfo.processInfo.environment["EW_LIVE"] == "1" else { throw XCTSkip("set EW_LIVE=1 for the live adsb.lol check") }
        let r = try await ADSBClient().nearby(NearbyQuery(center: GeoPoint(lat: 51.47, lon: -0.45), radiusNm: 40))
        XCTAssertGreaterThan(r.aircraft.count, 0)
        XCTAssertNotNil(r.rate.remaining)
    }
}
