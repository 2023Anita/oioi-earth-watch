// OiOi Earth Watch · favourites and watched regions, stored on this device only.
// 1.0 has no accounts and no server: nothing leaves the phone. A small JSON file in Application
// Support (part of the user's own device backup).
// Copyright (c) 2026 Lixin Yin. MIT License.

import Foundation
import Observation
import EarthWatchCore

@MainActor
@Observable
final class LocalLibrary {
    private(set) var favorites: [Favorite] = []
    private(set) var regions: [WatchRegion] = []

    private struct Stored: Codable {
        var version = 1
        var favorites: [Favorite]
        var regions: [WatchRegion]
    }

    private let url: URL

    init(fileName: String = "library.json") {
        let fm = FileManager.default
        let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("EarthWatch", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent(fileName)
        if let d = try? Data(contentsOf: url), let s = try? APIDecoder.make().decode(Stored.self, from: d) {
            favorites = s.favorites
            regions = s.regions
        }
    }

    // MARK: favourites

    func isFavorite(kind: SearchItem.Kind, refId: String) -> Bool {
        favorites.contains { $0.kind == kind && $0.refId == refId }
    }

    func toggleFavorite(_ f: Favorite) {
        if let existing = favorites.first(where: { $0.kind == f.kind && $0.refId == f.refId }) {
            favorites.removeAll { $0.id == existing.id }
        } else {
            favorites.insert(f, at: 0)
        }
        save()
    }

    func removeFavorite(_ f: Favorite) {
        favorites.removeAll { $0.id == f.id }
        save()
    }

    // MARK: watched regions

    func addRegion(_ r: WatchRegion) {
        regions.insert(r, at: 0)
        save()
    }

    func removeRegion(_ r: WatchRegion) {
        regions.removeAll { $0.id == r.id }
        save()
    }

    /// Earthquakes in the current USGS list (past 24 h, M2.5+) that count for this region.
    func recentQuakes(in r: WatchRegion, from quakes: [Earthquake]) -> [Earthquake] {
        quakes.filter { r.matches($0) }
    }

    // MARK: storage

    private func save() {
        let s = Stored(favorites: favorites, regions: regions)
        guard let d = try? APIDecoder.makeEncoder().encode(s) else { return }
        try? d.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
