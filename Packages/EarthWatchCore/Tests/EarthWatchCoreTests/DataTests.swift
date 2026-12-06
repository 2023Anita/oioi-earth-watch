import XCTest
@testable import EarthWatchCore

final class GeoSpatialTests: XCTestCase {
    func testWrapAndDistance() {
        XCTAssertEqual(GeoMath.wrapLon(190), -170, accuracy: 1e-12)
        XCTAssertEqual(GeoMath.wrapLon(-540), -180, accuracy: 1e-12)
        XCTAssertEqual(GeoMath.lonDelta(170, -170), 20, accuracy: 1e-12)
        // Helsinki → Stockholm ≈ 396 km
        XCTAssertEqual(GeoMath.distanceKm(GeoPoint(lat: 60.1699, lon: 24.9384), GeoPoint(lat: 59.3293, lon: 18.0686)), 396, accuracy: 3)
        XCTAssertFalse(GeoPoint(lat: 0, lon: 0).isValid, "null island is treated as missing")
    }

    func testBoundsAcrossAntimeridian() {
        let b = GeoBounds(south: -10, west: 170, north: 10, east: -170)
        XCTAssertTrue(b.crossesAntimeridian)
        XCTAssertTrue(b.contains(GeoPoint(lat: 0, lon: 179)))
        XCTAssertTrue(b.contains(GeoPoint(lat: 0, lon: -175)))
        XCTAssertFalse(b.contains(GeoPoint(lat: 0, lon: 0)))
        XCTAssertEqual(b.center.lon.magnitude, 180, accuracy: 1e-9)
    }

    func testGridIndexQueryAndMove() {
        var g = GridIndex<Int>(cellDeg: 5)
        g.upsert(1, at: GeoPoint(lat: 0, lon: 179))
        g.upsert(2, at: GeoPoint(lat: 0, lon: -179))
        g.upsert(3, at: GeoPoint(lat: 45, lon: 10))
        XCTAssertEqual(Set(g.query(GeoBounds(south: -5, west: 175, north: 5, east: -175))), [1, 2])
        g.upsert(3, at: GeoPoint(lat: 1, lon: 178))
        XCTAssertEqual(Set(g.query(GeoBounds(south: -5, west: 175, north: 5, east: -175))), [1, 2, 3])
        g.remove(1)
        XCTAssertEqual(g.count, 2)
        XCTAssertEqual(Set(g.query(.world)), [2, 3])
    }

    func testSnapshotDiff() {
        let old = [1: "a", 2: "b", 3: "c"], new = [2: "b", 3: "C", 4: "d"]
        let d = SnapshotDiff.between(old, new, same: ==)
        XCTAssertEqual(d.added, [4]); XCTAssertEqual(d.removed, [1]); XCTAssertEqual(d.changed, [3])
        XCTAssertTrue(d.prefersFullReload(totalCount: 3))
        XCTAssertFalse(d.prefersFullReload(totalCount: 100))
    }

    func testMercatorRoundTripAndClustering() {
        let p = GeoPoint(lat: 59.33, lon: 18.07)
        let s = WebMercator.project(p, zoom: 5)
        let q = WebMercator.unproject(x: s.x, y: s.y, zoom: 5)
        XCTAssertEqual(q.lat, p.lat, accuracy: 1e-9); XCTAssertEqual(q.lon, p.lon, accuracy: 1e-9)
        let items: [(Int, GeoPoint)] = [(1, GeoPoint(lat: 60, lon: 20)), (2, GeoPoint(lat: 60.01, lon: 20.01)), (3, GeoPoint(lat: -33, lon: 151))]
        let c = Clusterer.cluster(items, zoom: 3)
        XCTAssertEqual(c.count, 2)
        XCTAssertEqual(c.map(\.count).sorted(), [1, 2])
        XCTAssertEqual(Clusterer.cluster(items.reversed(), zoom: 3).map(\.members), c.map(\.members), "deterministic")
        XCTAssertEqual(Clusterer.cluster(items, zoom: 14).count, 3)
    }
}

final class ParsingTests: XCTestCase {
    func fixtureData(_ name: String) throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures")))
    }

    func testISO8601() {
        let d = ISO8601.parse("2026-12-06T00:40:00Z")!
        XCTAssertEqual(d.timeIntervalSince1970, 1_796_517_600, accuracy: 1e-6)
        XCTAssertEqual(ISO8601.format(d), "2026-12-06T00:40:00Z")
        XCTAssertEqual(ISO8601.parse("2026-12-06T08:40:00.250+08:00")!.timeIntervalSince1970, 1_796_517_600.25, accuracy: 1e-6)
        XCTAssertNil(ISO8601.parse("yesterday"))
    }

    func testAISHelpers() {
        let eta = AIS.decodeETA(766720)!
        XCTAssertEqual(eta, AIS.ETA(month: 11, day: 22, hour: 12, minute: 0))
        XCTAssertNil(AIS.decodeETA(1596))   // month 0 → not available
        XCTAssertEqual(AIS.flagState(mmsi: 230184000), "FI")
        XCTAssertNil(AIS.flagState(mmsi: 12345))
        XCTAssertEqual(AIS.category(forType: 35), .military)
        XCTAssertEqual(AIS.category(forType: 84), .tanker)
        XCTAssertEqual(AIS.category(forType: nil), .other)
        XCTAssertEqual(AIS.navStatusKey(5), "nav.moored")
        let now = ISO8601.parse("2026-12-06T00:00:00Z")!
        // Nov 22 already passed this year → next year
        XCTAssertEqual(ISO8601.format(AIS.etaDate(eta, now: now)!), "2027-11-22T12:00:00Z")
    }

    func testUSGSFixture() throws {
        let quakes = try USGSParser.parse(fixtureData("usgs-all-day.geojson"))
        XCTAssertEqual(quakes.count, 243)
        XCTAssertEqual(quakes.first?.mag ?? 0, 6.1, accuracy: 1e-9)
        XCTAssertTrue(quakes.first?.place?.contains("East Pacific Rise") ?? false)
    }

    func testGDELTRow() {
        var cols = Array(repeating: "", count: 61)
        cols[0] = "1234567"; cols[1] = "20261206"; cols[28] = "14"; cols[29] = "3"; cols[30] = "-6.5"
        cols[33] = "7"; cols[34] = "-3.2"; cols[52] = "Athens, Attiki, Greece"; cols[53] = "GR"
        cols[56] = "37.98"; cols[57] = "23.72"; cols[59] = "20261206003000"; cols[60] = "https://www.example.org/a"
        let e = GDELTParser.parseRow(Substring(cols.joined(separator: "\t")))!
        XCTAssertEqual(e.quad, 3); XCTAssertEqual(e.articles, 7); XCTAssertEqual(e.sourceHost, "example.org")
        XCTAssertEqual(ISO8601.format(e.date), "2026-12-06T00:30:00Z")
        XCTAssertEqual(GDELTParser.rootKey(e.root), "incident.root.protest")
        cols[56] = "0"; cols[57] = "0"
        XCTAssertNil(GDELTParser.parseRow(Substring(cols.joined(separator: "\t"))), "null island dropped")
        cols[56] = "1"; cols[57] = "1"; cols[60] = "javascript:alert(1)"
        XCTAssertNil(GDELTParser.parseRow(Substring(cols.joined(separator: "\t"))), "unsafe links dropped")
    }

    func testWorkerEnvelopeContract() throws {
        let json = """
        {"updatedAt":"2026-12-06T00:39:00.000Z","source":"Fintraffic Digitraffic","data":{"ships":[
          {"mmsi":230184000,"name":"SILJA SERENADE","lat":60.1,"lon":19.9,"sog":18.2,"cog":272,"hdg":271,"nav":0,
           "type":60,"ts":1796517540000,"dest":"FIHEL <> SESTO","call":"OJCS","imo":8715259,"len":203,"beam":32,"draught":7.1,"eta":766720},
          {"mmsi":276014100,"lat":59.4591,"lon":24.721155,"sog":0,"cog":360,"hdg":511,"nav":5,"ts":1796517397130}]}}
        """
        let env = try APIDecoder.make().decode(Envelope<ShipSnapshot>.self, from: Data(json.utf8))
        XCTAssertEqual(env.data.ships.count, 2)
        XCTAssertEqual(env.data.ships[0].category, .passenger)
        XCTAssertTrue(env.data.ships[0].motionFix.isMoving)
        XCTAssertFalse(env.data.ships[1].motionFix.isMoving)
        XCTAssertEqual(ISO8601.format(env.updatedAt), "2026-12-06T00:39:00Z")
        let back = try APIDecoder.makeEncoder().encode(env)
        XCTAssertEqual(try APIDecoder.make().decode(Envelope<ShipSnapshot>.self, from: back).data.ships, env.data.ships)
    }

    func testSourceLinks() {
        XCTAssertEqual(SourceLink.host("https://www.reuters.com/x"), "reuters.com")
        XCTAssertFalse(SourceLink.isSafeExternal("file:///etc/passwd"))
        XCTAssertTrue(SourceLink.isSafeExternal("https://usgs.gov"))
    }
}

final class CatalogTests: XCTestCase {
    func testLayerDefaultsMatchDraft() {
        XCTAssertEqual(LayerCatalog.primary.count, 11, "submarine cables removed in 1.0; live aircraft (adsb.lol) added")
        let s = LayerState()
        XCTAssertEqual(s.primaryOnCount, 5, "'5 of 11 on'")
        XCTAssertFalse(s.isOn(.flights), "live aircraft are off by default (daily allowance)")
        XCTAssertEqual(LayerCatalog.primary(serverEnabled: false).count, 10, "air lanes need the optional Worker")
        XCTAssertEqual(s.primaryOnCount(serverEnabled: false), 5)
        XCTAssertFalse(s.isOn(.sdk_naval), "naval vessels are off by default")
        XCTAssertEqual(Set(LayerCatalog.all.map(\.id)), Set(LayerID.allCases))
    }

    func testLayerStateDropsUnknownIds() throws {
        let old = #"{"enabled":["maritime","cables","day_night"]}"#.data(using: .utf8)!
        let s = try JSONDecoder().decode(LayerState.self, from: old)
        XCTAssertEqual(s.enabled, [.maritime, .day_night])
        let round = try JSONDecoder().decode(LayerState.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(round, s)
    }

    func testParentRule() {
        var s = LayerState(enabled: [.cctv_previews])
        XCTAssertFalse(s.isEffective(.cctv_previews))
        s.set(.cctv, true)
        XCTAssertTrue(s.isEffective(.cctv_previews))
    }

    func testFilters() {
        let sea = LayerCatalog.all.filter { LayerCatalog.visible($0, filter: .sea) }.map(\.id)
        XCTAssertTrue(sea.contains(.maritime)); XCTAssertFalse(sea.contains(.earthquakes))
        XCTAssertEqual(LayerCatalog.all.filter { LayerCatalog.visible($0, filter: .all) }.count, LayerCatalog.all.count)
    }

    func testFramePolicy() {
        XCTAssertEqual(FramePolicy.plan(FrameConditions(isForeground: false)).preferredFPS, 0)
        XCTAssertFalse(FramePolicy.plan(FrameConditions(isForeground: false)).streamsActive)
        XCTAssertEqual(FramePolicy.plan(FrameConditions(isInteracting: true)).preferredFPS, 120)
        XCTAssertEqual(FramePolicy.plan(FrameConditions(lowPowerMode: true, isInteracting: true)).preferredFPS, 60)
        XCTAssertEqual(FramePolicy.plan(FrameConditions(thermalState: 3, isInteracting: true)).preferredFPS, 30)
        XCTAssertFalse(FramePolicy.plan(FrameConditions(reduceMotion: true)).interpolate)
        XCTAssertEqual(FramePolicy.plan(FrameConditions(hasMotion: false)).preferredFPS, 10)
    }

    func testSearchRanking() {
        let items = [SearchItem(id: "230184000", kind: .vessel, title: "SILJA SERENADE", subtitle: "Passenger", point: nil),
                     SearchItem(id: "25544", kind: .satellite, title: "ISS (ZARYA)", subtitle: nil, point: nil),
                     SearchItem(id: "q1", kind: .quake, title: "M6.1 southern East Pacific Rise", subtitle: nil, point: nil),
                     SearchItem(id: "x", kind: .place, title: "Αθήνα", subtitle: "Athens", point: nil)]
        XCTAssertEqual(SearchRanker.rank(items, query: "silja").first?.id, "230184000")
        XCTAssertEqual(SearchRanker.rank(items, query: "zarya").first?.id, "25544")
        XCTAssertEqual(SearchRanker.rank(items, query: "pacific").first?.id, "q1")
        XCTAssertEqual(SearchRanker.rank(items, query: "αθηνα").first?.id, "x", "Greek accents folded")
        XCTAssertEqual(SearchRanker.rank(items, query: "4000").first?.id, "230184000")
        XCTAssertTrue(SearchRanker.rank(items, query: "   ").isEmpty)
    }

    func testWatchRegion() {
        let r = WatchRegion(name: "Japan", bounds: GeoBounds(south: 24, west: 122, north: 46, east: 146), minQuakeMag: 5)
        let q = Earthquake(id: "a", lat: 35, lon: 140, depth: 10, mag: 5.4, place: nil, time: 0, url: nil, tsunami: 0, alert: nil)
        XCTAssertTrue(r.matches(q))
        var weak = q; weak.mag = 4.9
        XCTAssertFalse(r.matches(weak))
    }

    func testLanguages() {
        XCTAssertEqual(AppLanguages.all.count, 16)
        XCTAssertEqual(Set(AppLanguages.all).count, 16)
        XCTAssertTrue(AppLanguages.isRTL("ar")); XCTAssertTrue(AppLanguages.isRTL("he")); XCTAssertTrue(AppLanguages.isRTL("he-IL"))
        XCTAssertFalse(AppLanguages.isRTL("el"))
        XCTAssertEqual(AppLanguages.appName(for: "zh-Hans"), "OiOi 地球瞭望")
        XCTAssertEqual(AppLanguages.appName(for: "ko"), "OiOi Earth Watch")
    }

    func testQuakeStyle() {
        XCTAssertLessThan(QuakeStyle.radius(magnitude: 2), QuakeStyle.radius(magnitude: 6))
        XCTAssertEqual(QuakeStyle.colorHex(magnitude: 6.1), "#FF4D4D")
        XCTAssertTrue(QuakeStyle.pulses(magnitude: 4.5))
    }
}
