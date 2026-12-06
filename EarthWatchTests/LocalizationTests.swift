// App-hosted checks that need the built bundle (compiled String Catalog, Info.plist config).
// Pure logic tests live in Packages/EarthWatchCore/Tests and also run on Linux.
import XCTest
import EarthWatchCore
@testable import EarthWatch

final class LocalizationTests: XCTestCase {
    func testEveryLanguageHasCompiledStrings() throws {
        let bundle = Bundle(for: AppModel.self)
        for lang in AppLanguages.all {
            let path = try XCTUnwrap(bundle.path(forResource: lang, ofType: "lproj"), "missing \(lang).lproj")
            let b = try XCTUnwrap(Bundle(path: path))
            for key in ["layers.title", "layer.maritime.title", "saved.title", "regions.recent", "about.disclaimer", "layer.flights.title", "flights.notice.zoomIn",
                        "chip.flights", "hint.ships.baltic", "onboarding.1.body", "map.myLocation", "toast.globeFellBack"] {
                let v = b.localizedString(forKey: key, value: "§", table: nil)
                XCTAssertNotEqual(v, "§", "\(lang) lacks \(key)")
                XCTAssertNotEqual(v, key, "\(lang) lacks \(key)")
            }
        }
    }

    func testDisplayNames() throws {
        let bundle = Bundle(for: AppModel.self)
        for (lang, expected) in [("zh-Hans", "OiOi 地球瞭望"), ("ja", "OiOi 地球ウォッチ"), ("ko", "OiOi Earth Watch"), ("he", "OiOi Earth Watch")] {
            let b = try XCTUnwrap(bundle.path(forResource: lang, ofType: "lproj").flatMap(Bundle.init(path:)))
            XCTAssertEqual(b.localizedString(forKey: "CFBundleDisplayName", value: nil, table: "InfoPlist"), expected)
        }
        for lang in AppLanguages.all {
            let b = try XCTUnwrap(bundle.path(forResource: lang, ofType: "lproj").flatMap(Bundle.init(path:)))
            let v = b.localizedString(forKey: "NSLocationWhenInUseUsageDescription", value: "§", table: "InfoPlist")
            XCTAssertNotEqual(v, "§", "\(lang) lacks the location purpose string")
        }
        XCTAssertNotNil(Bundle.main.object(forInfoDictionaryKey: "NSLocationWhenInUseUsageDescription"))
    }

    func testFormatStringsAcceptArguments() {
        // Must not crash for any language (placeholder types are validated by tools/build_strings.py --check).
        XCTAssertFalse(LF("layers.onCount", 5, 10).isEmpty)
        XCTAssertFalse(LF("regions.recent", 3).isEmpty)
        XCTAssertFalse(LF("card.source", "USGS").isEmpty)
        XCTAssertTrue(LF("flights.search.find", "CCA981").contains("CCA981"))
        XCTAssertTrue(LF("toast.flightNotFound", "CA981").contains("CA981"))
        XCTAssertTrue(LF("hint.offline", "USGS").contains("USGS"))
    }

    func testConfigNeverShipsPlaceholders() {
        // No Worker in 1.0 builds: the app reads public sources directly.
        if let api = AppConfig.current.apiBase {
            XCTAssertEqual(api.scheme, "https")
            XCTAssertFalse(api.absoluteString.contains("$("))
        }
    }

    @MainActor
    func testLocalLibraryPersists() {
        let name = "test-library-\(UUID().uuidString).json"
        let a = LocalLibrary(fileName: name)
        let f = Favorite(kind: .vessel, refId: "230145250", title: "TEST", lat: 60, lon: 25)
        a.toggleFavorite(f)
        a.addRegion(WatchRegion(name: "Japan", bounds: GeoBounds(south: 24, west: 122, north: 46, east: 146), minQuakeMag: 5))
        let b = LocalLibrary(fileName: name)
        XCTAssertTrue(b.isFavorite(kind: .vessel, refId: "230145250"))
        XCTAssertEqual(b.regions.first?.name, "Japan")
        b.toggleFavorite(f)
        XCTAssertFalse(LocalLibrary(fileName: name).isFavorite(kind: .vessel, refId: "230145250"))
    }
}
