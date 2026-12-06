// Tests for the no-server path: inflate, GDELT zip, Digitraffic, cameras, ship store, lanes, TLE text.
// Live checks against the real public sources run only with EW_LIVE=1 (network).
// Copyright (c) 2026 Lixin Yin. MIT License.

import XCTest
@testable import EarthWatchCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class DirectSourceTests: XCTestCase {
    func fx(_ name: String) throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures")))
    }

    func testInflateStoredFixedDynamic() throws {
        for name in ["stored", "fixed", "binary"] {
            let out = try Inflate.raw([UInt8](fx("deflate-\(name).bin")))
            XCTAssertEqual(Data(out), try fx("deflate-\(name).orig"), name)
        }
    }

    func testInflateRejectsGarbageAndBombs() {
        XCTAssertThrowsError(try Inflate.raw([0xFF, 0xFF, 0xFF]))
        XCTAssertThrowsError(try Inflate.firstZipEntry(Data([1, 2, 3, 4])))
        XCTAssertThrowsError(try Inflate.raw([UInt8]((try? fx("deflate-binary.bin")) ?? Data()), limit: 100)) { e in
            XCTAssertEqual(e as? InflateError, .tooLarge)
        }
    }

    func testGdeltZipRoundTrip() throws {
        let csv = try Inflate.firstZipEntry(fx("gdelt-sample.export.CSV.zip"))
        XCTAssertEqual(csv, try fx("gdelt-sample.csv"))
        let events = GDELTParser.parse(String(decoding: csv, as: UTF8.self))
        XCTAssertEqual(events.count, 400)
        XCTAssertTrue(events.allSatisfy { SourceLink.isSafeExternal($0.url) })
    }

    func testTLEText() {
        let text = "ISS (ZARYA)             \r\n1 25544U 98067A   26339.50000000  .00016717  00000-0  10270-3 0  9005\r\n2 25544  51.6416 247.4627 0006703 130.5360 325.0288 15.72125391563537\r\nJUNK\n"
        let sets = TLEText.parse(text)
        XCTAssertEqual(sets.count, 1)
        XCTAssertEqual(sets[0][0], "ISS (ZARYA)")
        XCTAssertTrue(sets[0][1].hasPrefix("1 25544"))
    }

    func testDigitrafficParsers() throws {
        let loc = #"{"type":"FeatureCollection","features":[{"mmsi":230145250,"type":"Feature","geometry":{"type":"Point","coordinates":[24.95,60.16]},"properties":{"mmsi":230145250,"sog":10.2,"cog":215.5,"navStat":0,"rot":0,"posAcc":true,"raim":false,"heading":214,"timestamp":44,"timestampExternal":1796515200000}},{"mmsi":1,"geometry":{"coordinates":[0,0]},"properties":{}}]}"#
        let ships = try DigitrafficParser.locations(Data(loc.utf8))
        XCTAssertEqual(ships.count, 1)
        XCTAssertEqual(ships[0].lat, 60.16, accuracy: 1e-9)
        XCTAssertEqual(ships[0].ts, 1_796_515_200_000)
        let ves = #"[{"mmsi":230145250,"name":"VIKING XPRS  ","shipType":60,"referencePointA":150,"referencePointB":35,"referencePointC":15,"referencePointD":12,"draught":68,"eta":416128,"posType":1,"callSign":"OJPZ","imo":9375654,"destination":"FIHEL","timestamp":1}]"#
        let meta = try DigitrafficParser.vessels(Data(ves.utf8))
        XCTAssertEqual(meta[230145250]?.name, "VIKING XPRS")
        XCTAssertEqual(meta[230145250]?.len, 185)
        XCTAssertEqual(meta[230145250]?.draught ?? 0, 6.8, accuracy: 1e-9)
    }

    func testShipStoreMergePruneSnapshotLanes() {
        var s = ShipStore()
        let t0: Int64 = 1_796_515_200_000
        s.setMeta([1: AISMeta(name: "ONE", type: 35)])
        for k in 0..<4 {   // 4 reports 5 min apart along a line → track of 4 points
            s.merge([Vessel(mmsi: 1, lat: 60, lon: 20 + Double(k) * 0.3, sog: 12, ts: t0 + Int64(k) * 300_000),
                     Vessel(mmsi: 2, lat: 60, lon: 20 + Double(k) * 0.3, sog: 12, ts: t0 + Int64(k) * 300_000)])
        }
        s.merge([Vessel(mmsi: 1, lat: 0.5, lon: 0.5, ts: t0)])   // older report is ignored
        XCTAssertEqual(s.ships[1]?.name, "ONE")
        XCTAssertEqual(s.ships[1]?.lon ?? 0, 20.9, accuracy: 1e-9)
        XCTAssertEqual(s.tracks[1]?.count, 4)
        XCTAssertEqual(s.naval.map(\.mmsi), [1])
        XCTAssertEqual(s.newestTs, t0 + 900_000)
        XCTAssertFalse(s.lanes().isEmpty, "two ships on the same line make a lane")
        XCTAssertEqual(s.snapshot(in: GeoBounds(south: 50, west: 10, north: 70, east: 30)).count, 2)
        XCTAssertEqual(s.snapshot(in: GeoBounds(south: -10, west: -10, north: 10, east: 10)).count, 0)
        s.prune(now: t0 + 900_000 + ShipStore.staleMs + 1)
        XCTAssertTrue(s.ships.isEmpty)
        XCTAssertTrue(s.tracks.isEmpty)
    }

    func testSnapshotCap() {
        var s = ShipStore()
        s.merge((1...100).map { Vessel(mmsi: $0, lat: 59, lon: 20, sog: $0 % 2 == 0 ? 5 : 0, ts: Int64($0)) })
        let snap = s.snapshot(in: nil, max: 20)
        XCTAssertEqual(snap.count, 20)
        XCTAssertEqual(Set(snap.map(\.mmsi)).count, 20, "no duplicates")
    }

    func testCameraParsersAndWhitelist() throws {
        let tfl = #"[{"id":"JamCams_00001.01251","commonName":"Romford Rd/Tennyson Rd","lat":51.54,"lon":0.009,"additionalProperties":[{"key":"imageUrl","value":"https://s3-eu-west-1.amazonaws.com/jamcams.tfl.gov.uk/00001.01251.jpg"}]}]"#
        let t = try CameraSources.parse("tfl", Data(tfl.utf8))
        XCTAssertEqual(t.first?.id, "tfl-00001.01251")
        let hk = "<image-list><image><key>H429F</key><region>HK</region><district>Central &amp; Western</district><description>Queen&apos;s Road [H429F]</description><easting>1</easting><northing>2</northing><latitude>22.2819</latitude><longitude>114.1582</longitude><url>http://tdcctv.data.one.gov.hk/H429F.JPG</url></image></image-list>"
        let h = try CameraSources.parse("hk-td", Data(hk.utf8))
        XCTAssertEqual(h.first?.name, "Queen's Road")
        XCTAssertEqual(h.first?.city, "Central & Western")
        XCTAssertEqual(h.first?.image, "https://tdcctv.data.one.gov.hk/H429F.JPG")
        let nz = "<response><camera><id>12</id><name>SH1 Bridge</name><imageUrl>/camera/12.jpg</imageUrl><latitude>-36.8</latitude><longitude>174.7</longitude><offline>false</offline><region><name>Auckland</name></region></camera><camera><id>13</id><imageUrl>/camera/13.jpg</imageUrl><latitude>-36</latitude><longitude>174</longitude><offline>true</offline></camera></response>"
        let n = try CameraSources.parse("nzta", Data(nz.utf8))
        XCTAssertEqual(n.map(\.id), ["nz-12"])
        XCTAssertEqual(n.first?.name, "SH1 Bridge")
        XCTAssertEqual(n.first?.image, "https://trafficnz.info/camera/12.jpg")

        for c in t + h + n { XCTAssertTrue(CameraSources.isAllowedImage(source: c.source, url: c.image ?? ""), c.id) }
        XCTAssertFalse(CameraSources.isAllowedImage(source: "tfl", url: "https://s3-eu-west-1.amazonaws.com/other-bucket/x.jpg"))
        XCTAssertFalse(CameraSources.isAllowedImage(source: "tfl", url: "http://s3-eu-west-1.amazonaws.com/jamcams.tfl.gov.uk/x.jpg"))
        XCTAssertFalse(CameraSources.isAllowedImage(source: "hk-td", url: "https://tdcctv.data.one.gov.hk/../x.jpg"))
        XCTAssertFalse(CameraSources.isAllowedImage(source: "unknown", url: "https://tdcctv.data.one.gov.hk/x.jpg"))
    }

    func testChannelsList() {
        let env = DirectClient().channels()
        XCTAssertEqual(env.data.channels.count, 13)
        XCTAssertTrue(env.data.channels.allSatisfy { SourceLink.isSafeExternal($0.url) })
        XCTAssertFalse(env.data.channels.contains { $0.id == "rt" })
    }

    // MARK: live (EW_LIVE=1)

    func testLivePublicSources() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["EW_LIVE"] == "1", "set EW_LIVE=1 to hit the real sources")
        let c = DirectClient()
        let q = try await c.earthquakes()
        XCTAssertGreaterThan(q.data.quakes.count, 0)
        let inc = try await c.incidents()
        XCTAssertGreaterThan(inc.data.events.count, 10, inc.data.window)
        let since = Int64(Date().timeIntervalSince1970 * 1000) - 10 * 60_000
        let pos = try await c.aisLocations(sinceMs: since)
        XCTAssertGreaterThan(pos.count, 50)
        let meta = try await c.aisVessels().meta
        XCTAssertGreaterThan(meta.count, 1000)
        let cams = try await c.cameras()
        let bySource = Dictionary(grouping: cams.data.cameras, by: \.source).mapValues(\.count)
        print("LIVE quakes=\(q.data.quakes.count) incidents=\(inc.data.events.count) ais=\(pos.count) meta=\(meta.count) cams=\(bySource)")
        XCTAssertGreaterThanOrEqual(bySource.count, 5)
        for cam in cams.data.cameras { XCTAssertTrue(CameraSources.isAllowedImage(source: cam.source, url: cam.image ?? ""), cam.id) }
        if ProcessInfo.processInfo.environment["EW_LIVE_TLE"] == "1" {
            let sats = try await c.satellites()
            print("LIVE tle groups=\(sats.data.groups.map { "\($0.group):\($0.sets.count)" })")
            XCTAssertFalse(sats.data.groups.isEmpty)
        }
    }
}
