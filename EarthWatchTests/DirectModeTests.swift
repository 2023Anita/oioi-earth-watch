// App-hosted smoke tests for 1.0's no-server mode: the host app keeps running (and rendering the
// default layers with live data) while these wait, so a crash in the map/data path fails CI.
// Needs network (GitHub's macOS runners have it). Copyright (c) 2026 Lixin Yin. MIT License.
import XCTest
import EarthWatchCore
@testable import EarthWatch

final class DirectModeTests: XCTestCase {
    @MainActor
    func testDirectModeLoadsPublicSources() async throws {
        XCTAssertNil(AppConfig.current.apiBase, "1.0 builds read public sources directly")
        let data = LiveData()
        XCTAssertFalse(data.serverEnabled)
        await data.warmStart()
        XCTAssertEqual(data.channels.count, LiveChannels.all.count)
        data.setEnabled([.earthquakes, .cctv, .global_incidents, .maritime, .sdk_naval, .sdk_sea, .live_news, .sdk_air])
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline, data.quakes.isEmpty || data.cameras.isEmpty || data.incidents.isEmpty || data.ships.isEmpty {
            try await Task.sleep(for: .seconds(1))
        }
        print("DIRECT quakes=\(data.quakes.count) cameras=\(data.cameras.count) incidents=\(data.incidents.count) ships=\(data.ships.count) status=\(data.status.mapValues(\.failed))")
        XCTAssertFalse(data.quakes.isEmpty, "USGS")
        XCTAssertFalse(data.cameras.isEmpty, "government cameras")
        XCTAssertFalse(data.incidents.isEmpty, "GDELT")
        XCTAssertNil(data.status[.sdk_air], "air lanes are server-only")
        data.setActive(false)
    }

    /// Keeps the host app alive ~20 s so the map draws live data (ships, satellites, quakes, day/night).
    func testHostAppSurvivesRendering() {
        let e = expectation(description: "host app still running")
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { e.fulfill() }
        wait(for: [e], timeout: 30)
    }
}
