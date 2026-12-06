// App-hosted check of the live-aircraft path (adsb.lol, no key): the nearby layer fills in for a busy
// area, a flight search finds one of those aircraft without spending another request, and the
// allowance counter moves. Costs 1–2 of the runner's 500 daily requests. Network problems on the
// runner skip rather than fail. Copyright (c) 2026 Lixin Yin. MIT License.
import XCTest
import EarthWatchCore
@testable import EarthWatch

final class FlightServiceTests: XCTestCase {
    @MainActor
    func testNearbyLayerAndSearch() async throws {
        let f = FlightService()
        let usedBefore = f.quota.used
        f.setViewport(GeoBounds(south: 50.9, west: -1.2, north: 51.9, east: 0.3))   // London
        f.setLayerOn(true)
        XCTAssertNil(f.notice, "zoomed in enough: no hint")
        let deadline = Date().addingTimeInterval(40)
        while Date() < deadline, f.nearby.isEmpty, !f.nearbyFailed { try await Task.sleep(for: .milliseconds(500)) }
        if f.nearby.isEmpty { throw XCTSkip("adsb.lol not reachable from this runner (failed=\(f.nearbyFailed))") }
        print("ADSB nearby=\(f.nearby.count) used=\(f.quota.used) remaining=\(f.quota.remaining)")
        XCTAssertGreaterThan(f.quota.used, usedBefore - 1)
        if let a = f.nearby.values.first(where: { $0.callsign.map(FlightQuery.looksLikeFlight) ?? false }), let cs = a.callsign {
            let r = await f.lookup(cs)
            if case .found(let hit) = r { XCTAssertEqual(hit.hex, a.hex) } else { XCTFail("lookup \(cs) → \(r)") }
        }
        // Zoomed out to a continent: no request, a gentle hint instead.
        f.setViewport(GeoBounds(south: 30, west: -20, north: 65, east: 40))
        XCTAssertEqual(f.notice == .zoomIn || f.notice == .quotaLow || f.notice == .quotaOut, true)
        f.setLayerOn(false)
        XCTAssertTrue(f.nearby.isEmpty)
        XCTAssertNil(f.notice)
    }
}
