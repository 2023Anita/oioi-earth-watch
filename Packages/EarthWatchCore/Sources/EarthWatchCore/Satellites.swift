// OiOi Earth Watch · the satellite field: thousands of propagators evaluated per frame.
// Copyright (c) 2026 Lixin Yin. MIT License.

import Foundation

public struct SatellitePosition: Sendable, Equatable {
    public var noradId: Int
    public var point: GeoPoint
    public var altitudeKm: Double
}

public enum SatelliteGroupKind: String, Sendable, CaseIterable, Codable {
    case stations, navigation, weather, starlink, other

    public static func from(celestrakGroup g: String) -> SatelliteGroupKind {
        switch g {
        case "stations": return .stations
        case "gps-ops", "galileo", "glo-ops", "beidou": return .navigation
        case "weather", "noaa", "goes": return .weather
        case "starlink": return .starlink
        default: return .other
        }
    }
}

public struct SatelliteField: Sendable {
    /// International Space Station (highlighted on the map).
    public static let issNorad = 25544
    public struct Entry: Sendable {
        public let propagator: SGP4Propagator
        public let group: SatelliteGroupKind
        public var tle: TLE { propagator.tle }
    }

    public private(set) var entries: [Entry] = []
    private var index: [Int: Int] = [:]

    public init(catalog: SatelliteCatalog) {
        for g in catalog.groups {
            let kind = SatelliteGroupKind.from(celestrakGroup: g.group)
            for tle in g.parsed() where index[tle.noradId] == nil {
                guard let p = try? SGP4Propagator(tle) else { continue }
                index[tle.noradId] = entries.count
                entries.append(Entry(propagator: p, group: kind))
            }
        }
    }

    public var count: Int { entries.count }

    public func entry(norad: Int) -> Entry? { index[norad].map { entries[$0] } }

    /// Positions of every satellite at `date`. Decayed / invalid objects are skipped.
    /// ~10k satellites take a few ms on an A-series chip; the renderer calls this at ≤ 30 Hz and
    /// interpolates in between (satellites move < 0.3 px per frame at globe zoom).
    public func positions(at date: Date, only groups: Set<SatelliteGroupKind>? = nil) -> [SatellitePosition] {
        let jd = Astro.julianDate(date)
        let g = Astro.gmst(jd)
        var out: [SatellitePosition] = []
        out.reserveCapacity(entries.count)
        for e in entries {
            if let groups, !groups.contains(e.group) { continue }
            let t = (jd - e.tle.epochJD) * 1440
            guard let sv = try? e.propagator.propagate(minutes: t) else { continue }
            let geo = Astro.temeToGeodetic(sv.r, gmst: g)
            out.append(SatellitePosition(noradId: e.tle.noradId, point: geo.point, altitudeKm: geo.altitudeKm))
        }
        return out
    }

    /// Ground track from `date - pastMinutes` to `date + futureMinutes`, split at the antimeridian
    /// so a Mercator line never streaks across the map.
    public func groundTrack(norad: Int, around date: Date, pastMinutes: Double = 45, futureMinutes: Double = 90,
                            stepSeconds: Double = 30) -> (past: [[GeoPoint]], future: [[GeoPoint]]) {
        guard let e = entry(norad: norad) else { return ([], []) }
        func seg(_ from: Double, _ to: Double) -> [[GeoPoint]] {
            var lines: [[GeoPoint]] = [[]]
            var t = from
            while t <= to + 1e-9 {
                let d = date.addingTimeInterval(t * 60)
                if let g = try? e.propagator.geodetic(at: d) {
                    if let last = lines[lines.count - 1].last, abs(g.point.lon - last.lon) > 180 { lines.append([]) }
                    lines[lines.count - 1].append(g.point)
                }
                t += stepSeconds / 60
            }
            return lines.filter { $0.count > 1 }
        }
        return (seg(-pastMinutes, 0), seg(0, futureMinutes))
    }
}

// MARK: - Languages

/// The app's localisations. Adding a language = add it here, add a column in
/// tools/strings_table.py, run tools/build_strings.py, add it to CFBundleLocalizations.
public enum AppLanguages {
    public static let all: [String] = ["zh-Hans", "zh-Hant", "en", "ja", "ko", "de", "es", "fr", "it", "pt-BR",
                                       "ru", "tr", "id", "el", "ar", "he"]
    public static let rightToLeft: Set<String> = ["ar", "he"]

    public static func isRTL(_ code: String) -> Bool {
        let base = code.split(separator: "-").first.map(String.init) ?? code
        return rightToLeft.contains(base)
    }

    /// Display name of the app in each store localisation (only zh-Hans and ja are translated).
    public static func appName(for code: String) -> String {
        switch code {
        case "zh-Hans": return "OiOi 地球瞭望"
        case "ja": return "OiOi 地球ウォッチ"
        default: return "OiOi Earth Watch"
        }
    }
}

// MARK: - Earthquake styling

public enum QuakeStyle {
    /// Marker radius in points; matches the visual draft (sub-linear growth so M7 does not swamp the map).
    public static func radius(magnitude m: Double?) -> Double {
        max(2.2, 0.84 * pow(max(m ?? 0, 0.5), 1.45))
    }

    /// Colour ramp from the draft: yellow → orange → red.
    public static func colorHex(magnitude m: Double?) -> String {
        switch m ?? 0 {
        case ..<2.5: return "#FFD166"
        case ..<4.5: return "#FF9A5C"
        case ..<6.0: return "#FF6B4A"
        default: return "#FF4D4D"
        }
    }

    /// Pulse ring for strong events.
    public static func pulses(magnitude m: Double?) -> Bool { (m ?? 0) >= 4.5 }
}
