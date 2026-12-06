// OiOi Earth Watch · direct public sources (no server needed).
// When no Worker URL is configured the app reads every layer straight from the free public source:
// USGS, CelesTrak, GDELT, Fintraffic Digitraffic AIS (Baltic), government traffic-camera APIs and the
// curated list of broadcasters' official live channels. Output = the same models/envelopes as the Worker.
// Field mappings mirror worker/src (adapted from simplifaisoul/osiris, MIT).
// Copyright (c) 2026 Lixin Yin. MIT License.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - Source labels (shown in the "Source:" line)

public enum SourceName {
    public static let usgs = "USGS Earthquake Hazards Program"
    public static let gdelt = "GDELT Project"
    public static let celestrak = "CelesTrak"
    /// Fallback when CelesTrak cannot be reached: SatNOGS DB (Libre Space Foundation), CC BY-SA 4.0.
    public static let satnogs = "SatNOGS DB (CC BY-SA 4.0)"
    /// ISS elements when neither list carries it.
    public static let wheretheiss = "wheretheiss.at"
    public static let digitraffic = "Fintraffic Digitraffic (CC BY 4.0)"
    public static let cameras = "Government transport agencies"
    public static let channels = "Broadcasters’ official channels"
}

// MARK: - Official live channels (name + source + link; never re-streamed)

public enum LiveChannels {
    /// Broadcasters' own YouTube live pages (same list as worker/src/sources/basic.ts). Review yearly.
    public static let all: [LiveChannel] = [
        LiveChannel(id: "nbcnews", name: "NBC News NOW", city: "New York", country: "US", lat: 40.759, lon: -73.98, url: "https://www.youtube.com/channel/UCeY0bbntWzzVIaj2z3QigXg/live", language: "en"),
        LiveChannel(id: "cbsnews", name: "CBS News 24/7", city: "New York", country: "US", lat: 40.764, lon: -73.973, url: "https://www.youtube.com/channel/UC8p1vwvWtl6T73JiExfWs1g/live", language: "en"),
        LiveChannel(id: "abcnews", name: "ABC News Live", city: "New York", country: "US", lat: 40.763, lon: -73.979, url: "https://www.youtube.com/channel/UCBi2mrWuNuyYy4gbM6fU18Q/live", language: "en"),
        LiveChannel(id: "cspan", name: "C-SPAN", city: "Washington DC", country: "US", lat: 38.897, lon: -77.036, url: "https://www.youtube.com/channel/UCb--64Gl51jIEVE-GLDAVTg/live", language: "en"),
        LiveChannel(id: "cbc", name: "CBC News", city: "Toronto", country: "CA", lat: 43.644, lon: -79.387, url: "https://www.youtube.com/channel/UCKy1dAqELon0zgzZPOz9SVw/live", language: "en"),
        LiveChannel(id: "skynews", name: "Sky News", city: "London", country: "GB", lat: 51.5, lon: -0.118, url: "https://www.youtube.com/channel/UCoMdktPbSTixAyNGwb-UYkQ/live", language: "en"),
        LiveChannel(id: "france24en", name: "France 24 English", city: "Paris", country: "FR", lat: 48.83, lon: 2.28, url: "https://www.youtube.com/channel/UCQfwfsi5VrQ8yKZ-UWmAEFg/live", language: "en"),
        LiveChannel(id: "dwnews", name: "DW News", city: "Berlin", country: "DE", lat: 52.508, lon: 13.376, url: "https://www.youtube.com/channel/UCknLrEdhRCp1aegoMqRaCZg/live", language: "en"),
        LiveChannel(id: "aljazeera", name: "Al Jazeera English", city: "Doha", country: "QA", lat: 25.286, lon: 51.534, url: "https://www.youtube.com/channel/UCNye-wNBqNL5ZzHSJj3l8Bg/live", language: "en"),
        LiveChannel(id: "nhkworld", name: "NHK WORLD-JAPAN", city: "Tokyo", country: "JP", lat: 35.69, lon: 139.692, url: "https://www.youtube.com/channel/UCSPEjw8F2nQDtmUKPFNF7_A/live", language: "en"),
        LiveChannel(id: "cna", name: "CNA", city: "Singapore", country: "SG", lat: 1.29, lon: 103.852, url: "https://www.youtube.com/channel/UC83jt4dlz1Gjl58fzQrrKZg/live", language: "en"),
        LiveChannel(id: "wion", name: "WION", city: "New Delhi", country: "IN", lat: 28.614, lon: 77.209, url: "https://www.youtube.com/channel/UC_gUM8rL-Lrg6O3adPW9K1g/live", language: "en"),
        LiveChannel(id: "cgtn", name: "CGTN", city: "Beijing", country: "CN", lat: 39.904, lon: 116.407, url: "https://www.youtube.com/channel/UCgrNz-aDmcr2uuto8_DL2jg/live", language: "en"),
    ]
    /// When the list above was last reviewed.
    public static let reviewed = Date(timeIntervalSince1970: 1_796_515_200) // 2026-12-06T00:00:00Z
}

// MARK: - TLE text

public enum TLEText {
    /// CelesTrak FORMAT=tle → [[name, line1, line2]] (same as worker parseTLEText).
    public static func parse(_ text: String) -> [[String]] {
        let lines = text.split(whereSeparator: \.isNewline).map { String($0).trimmingTrailingSpaces() }.filter { !$0.isEmpty }
        var sets: [[String]] = []
        var i = 0
        while i + 2 < lines.count {
            if !lines[i].hasPrefix("1 "), lines[i + 1].hasPrefix("1 "), lines[i + 2].hasPrefix("2 ") {
                sets.append([lines[i].trimmingCharacters(in: .whitespaces), lines[i + 1], lines[i + 2]])
                i += 3
            } else {
                i += 1
            }
        }
        return sets
    }
}

extension String {
    func trimmingTrailingSpaces() -> String {
        var s = Substring(self)
        while let last = s.last, last == " " || last == "\t" || last == "\r" { s.removeLast() }
        return String(s)
    }
}

// MARK: - SatNOGS DB TLE list (fallback)

public enum SatNOGSParser {
    struct Row: Decodable { let tle0: String?; let tle1: String?; let tle2: String?; let norad_cat_id: Int? }
    /// Crewed stations (ISS, Tiangong) go to "stations", everything else to "other".
    public static let stationIds: Set<Int> = [25544, 48274]

    public static func groups(_ data: Data) -> [TLEGroup] {
        guard let rows = try? JSONDecoder().decode([Row].self, from: data) else { return [] }
        var stations: [[String]] = [], other: [[String]] = []
        for r in rows {
            guard let l1 = r.tle1, let l2 = r.tle2, l1.hasPrefix("1 "), l2.hasPrefix("2 ") else { continue }
            var name = (r.tle0 ?? "").trimmingCharacters(in: .whitespaces)
            if name.hasPrefix("0 ") { name.removeFirst(2) }
            if name.isEmpty { name = "NORAD \(r.norad_cat_id ?? 0)" }
            let set = [name, l1, l2]
            if let n = r.norad_cat_id, stationIds.contains(n) { stations.append(set) } else { other.append(set) }
        }
        var out: [TLEGroup] = []
        if !stations.isEmpty { out.append(TLEGroup(group: "stations", sets: stations)) }
        if !other.isEmpty { out.append(TLEGroup(group: "satnogs", sets: other)) }
        return out
    }
}

extension TLEGroup {
    /// NORAD catalogue number from line 1 (columns 3–7) without a full parse.
    public static func noradId(line1: String) -> Int? {
        let chars = Array(line1)
        guard chars.count >= 7 else { return nil }
        return Int(String(chars[2..<7]).trimmingCharacters(in: .whitespaces))
    }

    public static func contains(_ groups: [TLEGroup], norad: Int) -> Bool {
        groups.contains { g in g.sets.contains { $0.count == 3 && noradId(line1: $0[1]) == norad } }
    }
}

// MARK: - Fintraffic Digitraffic AIS (Baltic, CC BY 4.0, no key)

/// Static AIS fields from /api/ais/v1/vessels.
public struct AISMeta: Codable, Sendable, Hashable {
    public var name: String?
    public var dest: String?
    public var type: Int?
    public var call: String?
    public var imo: Int?
    public var len: Double?
    public var beam: Double?
    public var draught: Double?
    public var eta: Int?
}

public enum DigitrafficParser {
    struct FC: Decodable { let features: [F]? }
    struct F: Decodable { let mmsi: Int?; let geometry: G?; let properties: P? }
    struct G: Decodable { let coordinates: [Double]? }
    struct P: Decodable {
        let mmsi: Int?; let sog: Double?; let cog: Double?; let heading: Double?; let navStat: Int?
        let timestampExternal: Int64?
    }
    struct V: Decodable {
        let mmsi: Int; let name: String?; let destination: String?; let shipType: Int?; let callSign: String?
        let imo: Int?; let referencePointA: Double?; let referencePointB: Double?; let referencePointC: Double?
        let referencePointD: Double?; let draught: Double?; let eta: Int?
    }

    /// Positions (dynamic data) → vessels without static fields.
    public static func locations(_ data: Data) throws -> [Vessel] {
        let fc = try JSONDecoder().decode(FC.self, from: data)
        return (fc.features ?? []).compactMap { f in
            guard let mmsi = f.mmsi ?? f.properties?.mmsi, let c = f.geometry?.coordinates, c.count >= 2,
                  c[0].isFinite, c[1].isFinite, !(c[0] == 0 && c[1] == 0) else { return nil }
            let p = f.properties
            return Vessel(mmsi: mmsi, lat: c[1], lon: c[0], sog: p?.sog, cog: p?.cog, hdg: p?.heading, nav: p?.navStat,
                          ts: p?.timestampExternal ?? Int64(Date().timeIntervalSince1970 * 1000))
        }
    }

    public static func vessels(_ data: Data) throws -> [Int: AISMeta] {
        let list = try JSONDecoder().decode([V].self, from: data)
        var out: [Int: AISMeta] = [:]
        out.reserveCapacity(list.count)
        for v in list {
            func nz(_ x: Double) -> Double? { x > 0 ? x : nil }
            let trimmedName = v.name?.trimmingCharacters(in: .whitespaces)
            let trimmedDest = v.destination?.trimmingCharacters(in: .whitespaces)
            out[v.mmsi] = AISMeta(
                name: trimmedName?.isEmpty == false ? trimmedName : nil,
                dest: trimmedDest?.isEmpty == false ? trimmedDest : nil,
                type: v.shipType, call: v.callSign?.trimmingCharacters(in: .whitespaces),
                imo: (v.imo ?? 0) > 0 ? v.imo : nil,
                len: nz((v.referencePointA ?? 0) + (v.referencePointB ?? 0)),
                beam: nz((v.referencePointC ?? 0) + (v.referencePointD ?? 0)),
                draught: v.draught.flatMap { $0 > 0 ? $0 / 10 : nil }, eta: v.eta)
        }
        return out
    }
}

// MARK: - Ship store (direct mode): merges position deltas + static data, keeps short tracks

public struct ShipStore: Sendable {
    public static let staleMs: Int64 = 30 * 60_000
    static let trackStepMs: Int64 = 5 * 60_000
    static let trackLen = 24 // ≈ 2 h at 5-min spacing

    public private(set) var ships: [Int: Vessel] = [:]
    public private(set) var tracks: [Int: [GeoPoint]] = [:]
    private var trackTimes: [Int: Int64] = [:]
    public private(set) var meta: [Int: AISMeta] = [:]
    /// Newest report time seen (epoch ms): the next incremental `from=`.
    public private(set) var newestTs: Int64 = 0

    public init() {}

    public mutating func setMeta(_ m: [Int: AISMeta]) {
        meta = m
        for (k, v) in ships { ships[k] = Self.apply(meta[k], to: v) }
    }

    public mutating func merge(_ positions: [Vessel]) {
        for p in positions {
            if let prev = ships[p.mmsi], prev.ts >= p.ts { continue }
            let v = Self.apply(meta[p.mmsi], to: p)
            ships[p.mmsi] = v
            newestTs = max(newestTs, v.ts)
            let last = trackTimes[p.mmsi] ?? 0
            if v.ts - last >= Self.trackStepMs {
                var tr = tracks[p.mmsi] ?? []
                tr.append(v.point)
                if tr.count > Self.trackLen { tr.removeFirst(tr.count - Self.trackLen) }
                tracks[p.mmsi] = tr
                trackTimes[p.mmsi] = v.ts
            }
        }
    }

    public mutating func prune(now: Int64) {
        for (k, v) in ships where now - v.ts > Self.staleMs {
            ships[k] = nil; tracks[k] = nil; trackTimes[k] = nil
        }
    }

    public func snapshot(in b: GeoBounds?, max: Int = 6000) -> [Vessel] {
        let list = ships.values.filter { b?.contains($0.point) ?? true }
        guard list.count > max else { return Array(list) }
        // Moving + most recent first, then an even sample of the rest (same rule as the Worker).
        let sorted = list.sorted { a, c in
            let am = (a.sog ?? 0) >= 0.5, cm = (c.sog ?? 0) >= 0.5
            return am != cm ? am : a.ts > c.ts
        }
        var head = Array(sorted.prefix(max / 2))
        let rest = sorted.dropFirst(max / 2)
        let step = Double(rest.count) / Double(max / 2)
        for i in 0..<(max / 2) { head.append(rest[rest.startIndex + Int(Double(i) * step)]) }
        return head
    }

    public var naval: [Vessel] { ships.values.filter(\.isNavalByAIS) }

    public func lanes() -> [LineFeature] {
        LaneBuilder.build(Array(tracks.values), cellDeg: 0.25, minCount: 2, maxJumpDeg: 2)
    }

    static func apply(_ m: AISMeta?, to p: Vessel) -> Vessel {
        guard let m else { return p }
        var v = p
        v.name = m.name ?? v.name; v.dest = m.dest ?? v.dest; v.type = m.type ?? v.type; v.call = m.call ?? v.call
        v.imo = m.imo ?? v.imo; v.len = m.len ?? v.len; v.beam = m.beam ?? v.beam; v.draught = m.draught ?? v.draught
        v.eta = m.eta ?? v.eta
        return v
    }
}

// MARK: - Lanes (grid-snapped track edges, same as worker/src/lanes.ts)

public enum LaneBuilder {
    public static func build(_ tracks: [[GeoPoint]], cellDeg: Double, minCount: Int, maxJumpDeg: Double,
                             maxFeatures: Int = 4000) -> [LineFeature] {
        struct Cell: Hashable, Comparable {
            let a: Int, b: Int
            static func < (l: Cell, r: Cell) -> Bool { (l.a, l.b) < (r.a, r.b) }
        }
        struct Edge: Hashable { let p: Cell, q: Cell }
        func cell(_ p: GeoPoint) -> Cell { Cell(a: Int((p.lat / cellDeg).rounded()), b: Int((p.lon / cellDeg).rounded())) }
        var edges: [Edge: Int] = [:]
        for tr in tracks where tr.count > 1 {
            var seen = Set<Edge>()
            for i in 1..<tr.count {
                let a = tr[i - 1], b = tr[i]
                if abs(a.lon - b.lon) > 180 { continue }
                if abs(a.lat - b.lat) > maxJumpDeg || abs(a.lon - b.lon) > maxJumpDeg { continue }
                let ka = cell(a), kb = cell(b)
                if ka == kb { continue }
                let e = ka < kb ? Edge(p: ka, q: kb) : Edge(p: kb, q: ka)
                if seen.insert(e).inserted { edges[e, default: 0] += 1 }
            }
        }
        let maxCount = max(1, edges.values.max() ?? 1)
        let kept = edges.filter { $0.value >= minCount }
            .sorted { $0.value != $1.value ? $0.value > $1.value : ($0.key.p, $0.key.q) < ($1.key.p, $1.key.q) }
            .prefix(maxFeatures)
        return kept.enumerated().map { i, kv in
            let p = kv.key.p, q = kv.key.q
            let line: [[Double]] = [[Double(p.b) * cellDeg, Double(p.a) * cellDeg], [Double(q.b) * cellDeg, Double(q.a) * cellDeg]]
            return LineFeature(id: "l\(i)", name: nil, lines: [line], weight: (Double(kv.value) / Double(maxCount) * 100).rounded() / 100)
        }
    }
}

// MARK: - Government traffic cameras (whitelist; docs/cctv-whitelist.md)

public enum CameraSources {
    public struct Source: Sendable {
        public let id: String
        public let name: String
        public let listURL: String
        /// URL prefixes an image may come from (HTTPS only).
        public let imagePrefixes: [String]
    }

    public static let all: [Source] = [
        Source(id: "tfl", name: "Transport for London", listURL: "https://api.tfl.gov.uk/Place/Type/JamCam",
               imagePrefixes: ["https://s3-eu-west-1.amazonaws.com/jamcams.tfl.gov.uk/"]),
        Source(id: "lta-sg", name: "Land Transport Authority (Singapore)", listURL: "https://api.data.gov.sg/v1/transport/traffic-images",
               imagePrefixes: ["https://images.data.gov.sg/api/traffic-images/"]),
        Source(id: "hk-td", name: "Transport Department (Hong Kong)", listURL: "https://static.data.gov.hk/td/traffic-snapshot-images/code/Traffic_Camera_Locations_En.xml",
               imagePrefixes: ["https://tdcctv.data.one.gov.hk/"]),
        Source(id: "digitraffic-fi", name: "Fintraffic Digitraffic (Finland)", listURL: "https://tie.digitraffic.fi/api/weathercam/v1/stations",
               imagePrefixes: ["https://weathercam.digitraffic.fi/"]),
        Source(id: "nzta", name: "NZ Transport Agency Waka Kotahi", listURL: "https://trafficnz.info/service/traffic/rest/4/cameras/all",
               imagePrefixes: ["https://trafficnz.info/camera/", "https://www.trafficnz.info/camera/"]),
        Source(id: "caltrans", name: "California Department of Transportation",
               listURL: "https://caltrans-gis.dot.ca.gov/arcgis/rest/services/CHhighway/CCTV/FeatureServer/0/query?where=1%3D1&outFields=*&f=json",
               imagePrefixes: ["https://cwwp2.dot.ca.gov/data/"]),
        Source(id: "drivebc", name: "BC Ministry of Transportation (DriveBC)", listURL: "https://www.drivebc.ca/api/webcams/",
               imagePrefixes: ["https://www.drivebc.ca/images/"]),
    ]

    /// Only HTTPS images under the camera's own agency prefix may be loaded.
    public static func isAllowedImage(source: String, url: String) -> Bool {
        guard let s = all.first(where: { $0.id == source }), let u = URLComponents(string: url),
              u.scheme?.lowercased() == "https", let host = u.host else { return false }
        let normalized = "https://\(host)\(u.percentEncodedPath)"
        if normalized.contains("..") { return false }
        return s.imagePrefixes.contains { normalized.hasPrefix($0) }
    }

    static func ok(_ lat: Double?, _ lon: Double?) -> Bool {
        guard let lat, let lon else { return false }
        return lat.isFinite && lon.isFinite && !(lat == 0 && lon == 0) && abs(lat) <= 90 && abs(lon) <= 180
    }

    static func https(_ s: String) -> String { s.hasPrefix("http://") ? "https://" + s.dropFirst(7) : s }

    static func xmlTag(_ block: Substring, _ name: String) -> String {
        guard let a = block.range(of: "<\(name)>"), let b = block.range(of: "</\(name)>", range: a.upperBound..<block.endIndex) else { return "" }
        return String(block[a.upperBound..<b.lowerBound])
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func json(_ data: Data) throws -> Any { try JSONSerialization.jsonObject(with: data) }

    static func cam(_ id: String, _ lat: Double, _ lon: Double, _ name: String, city: String?, country: String,
                    source: String, sourceName: String, image: String, page: String) -> TrafficCamera {
        TrafficCamera(id: id, lat: lat, lon: lon, name: name, city: city, country: country, source: source,
                      sourceName: sourceName, image: image, stream: nil, streamType: .jpg, page: page)
    }

    static func num(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let s = v as? String { return Double(s) }
        return nil
    }

    static func str(_ v: Any?) -> String? {
        if let s = v as? String { return s }
        if let i = v as? Int { return String(i) }
        return nil
    }

    /// Parse one source's list response.
    public static func parse(_ sourceId: String, _ data: Data) throws -> [TrafficCamera] {
        switch sourceId {
        case "tfl":
            guard let arr = try json(data) as? [[String: Any]] else { return [] }
            return arr.compactMap { c in
                let props = c["additionalProperties"] as? [[String: Any]] ?? []
                guard let img = props.first(where: { ($0["key"] as? String) == "imageUrl" })?["value"] as? String,
                      ok(num(c["lat"]), num(c["lon"])), let id = str(c["id"]) else { return nil }
                return cam("tfl-\(id.replacingOccurrences(of: "JamCams_", with: ""))", num(c["lat"])!, num(c["lon"])!,
                           str(c["commonName"]) ?? "JamCam", city: "London", country: "GB", source: "tfl",
                           sourceName: "Transport for London", image: https(img), page: "https://tfl.gov.uk/traffic/status/")
            }
        case "lta-sg":
            guard let o = try json(data) as? [String: Any], let items = o["items"] as? [[String: Any]],
                  let cams = items.first?["cameras"] as? [[String: Any]] else { return [] }
            return cams.compactMap { c in
                let loc = c["location"] as? [String: Any]
                guard let lat = num(loc?["latitude"]), let lon = num(loc?["longitude"]), ok(lat, lon),
                      let img = str(c["image"]), let id = str(c["camera_id"]) else { return nil }
                return cam("sg-\(id)", lat, lon, "LTA \(id)", city: "Singapore", country: "SG", source: "lta-sg",
                           sourceName: "LTA Singapore", image: https(img),
                           page: "https://onemotoring.lta.gov.sg/content/onemotoring/home/driving/traffic_information/traffic-cameras.html")
            }
        case "hk-td":
            let xml = String(decoding: data, as: UTF8.self)
            return xml.components(separatedBy: "<image>").dropFirst().compactMap { raw in
                let b = Substring(raw)
                let key = xmlTag(b, "key"), url = xmlTag(b, "url")
                guard !key.isEmpty, !url.isEmpty, let lat = Double(xmlTag(b, "latitude")), let lon = Double(xmlTag(b, "longitude")),
                      ok(lat, lon) else { return nil }
                var name = xmlTag(b, "description")
                if let r = name.range(of: #"\s*\[[^\]]*\]\s*$"#, options: .regularExpression) { name.removeSubrange(r) }
                let district = xmlTag(b, "district")
                return cam("hk-\(key)", lat, lon, name.isEmpty ? key : name, city: district.isEmpty ? "Hong Kong" : district,
                           country: "HK", source: "hk-td", sourceName: "HK Transport Department", image: https(url),
                           page: "https://www.td.gov.hk/en/transport_in_hong_kong/its/index.html")
            }
        case "digitraffic-fi":
            guard let o = try json(data) as? [String: Any], let fs = o["features"] as? [[String: Any]] else { return [] }
            return fs.compactMap { f in
                let c = (f["geometry"] as? [String: Any])?["coordinates"] as? [Any] ?? []
                let p = f["properties"] as? [String: Any] ?? [:]
                guard c.count >= 2, let lon = num(c[0]), let lat = num(c[1]), ok(lat, lon),
                      let preset = (p["presets"] as? [[String: Any]])?.first, let pid = str(preset["id"]) else { return nil }
                let id = str(f["id"]) ?? str(p["id"]) ?? pid
                let img = str(preset["imageUrl"]) ?? "https://weathercam.digitraffic.fi/\(pid).jpg"
                return cam("fi-\(id)", lat, lon, str(p["name"]) ?? "Kelikamera", city: str(p["municipality"]), country: "FI",
                           source: "digitraffic-fi", sourceName: "Fintraffic Digitraffic", image: https(img),
                           page: "https://liikennetilanne.fintraffic.fi/")
            }
        case "nzta":
            let xml = String(decoding: data, as: UTF8.self)
            return xml.components(separatedBy: "<camera>").dropFirst().compactMap { raw in
                var b = raw.components(separatedBy: "</camera>").first ?? raw
                for tag in ["journey", "journeyLeg", "region", "way"] {
                    while let a = b.range(of: "<\(tag)>"), let z = b.range(of: "</\(tag)>", range: a.upperBound..<b.endIndex) {
                        b.removeSubrange(a.lowerBound..<z.upperBound)
                    }
                }
                let s = Substring(b)
                let id = xmlTag(s, "id"), img = xmlTag(s, "imageUrl")
                guard !id.isEmpty, !img.isEmpty, let lat = Double(xmlTag(s, "latitude")), let lon = Double(xmlTag(s, "longitude")),
                      ok(lat, lon), xmlTag(s, "offline") != "true" else { return nil }
                let name = xmlTag(s, "name")
                return cam("nz-\(id)", lat, lon, name.isEmpty ? "NZTA \(id)" : name, city: nil, country: "NZ", source: "nzta",
                           sourceName: "NZTA Waka Kotahi", image: img.hasPrefix("http") ? https(img) : "https://trafficnz.info\(img)",
                           page: "https://www.journeys.nzta.govt.nz/traffic-cameras")
            }
        case "caltrans":
            guard let o = try json(data) as? [String: Any], let fs = o["features"] as? [[String: Any]] else { return [] }
            return fs.compactMap { f in
                let p = f["attributes"] as? [String: Any] ?? [:]
                guard let lat = num(p["latitude"]), let lon = num(p["longitude"]), ok(lat, lon),
                      let img = str(p["currentImageURL"]), !img.isEmpty, let oid = str(p["OBJECTID"]) else { return nil }
                return cam("cal-\(oid)", lat, lon, str(p["locationName"]) ?? "Caltrans", city: str(p["nearbyPlace"]) ?? str(p["county"]),
                           country: "US", source: "caltrans", sourceName: "Caltrans", image: https(img), page: "https://quickmap.dot.ca.gov/")
            }
        case "drivebc":
            guard let arr = try json(data) as? [[String: Any]] else { return [] }
            return arr.compactMap { c in
                let co = (c["location"] as? [String: Any])?["coordinates"] as? [Any] ?? []
                guard co.count >= 2, let lon = num(co[0]), let lat = num(co[1]), ok(lat, lon),
                      let disp = str((c["links"] as? [String: Any])?["imageDisplay"]), let id = str(c["id"]) else { return nil }
                let path = disp.components(separatedBy: "?").first ?? disp
                let img = path.hasPrefix("http") ? https(path) : "https://www.drivebc.ca\(path)"
                return cam("bc-\(id)", lat, lon, str(c["name"]) ?? str(c["caption"]) ?? "DriveBC", city: "British Columbia",
                           country: "CA", source: "drivebc", sourceName: "DriveBC", image: img, page: "https://www.drivebc.ca/")
            }
        default:
            return []
        }
    }
}

// MARK: - HTTP client for the public sources

public enum DirectError: Error, Equatable {
    case http(Int, String)
    case empty(String)
}

/// Reads every layer straight from its public source. Polite by design: the app calls each source no
/// more often than LayerCatalog's refresh interval, sends an identifying User-Agent (and the
/// Digitraffic-User header Fintraffic asks for), and keeps a disk cache between launches.
public actor DirectClient {
    public static let userAgent = "OiOi-EarthWatch/1.0 (iOS app; +https://github.com/2023Anita/oioi-earth-watch)"
    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 25
            cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
            cfg.urlCache = nil
            cfg.httpAdditionalHeaders = ["User-Agent": Self.userAgent, "Accept-Encoding": "gzip, deflate, br"]
            self.session = URLSession(configuration: cfg)
        }
    }

    public func get(_ urlString: String, headers: [String: String] = [:], timeout: TimeInterval? = nil) async throws -> Data {
        guard let url = URL(string: urlString) else { throw DirectError.http(0, urlString) }
        var req = URLRequest(url: url)
        if let timeout { req.timeoutInterval = timeout }
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw DirectError.http(code, url.host ?? urlString) }
        return data
    }

    // USGS — M2.5+ past day.
    public func earthquakes() async throws -> Envelope<QuakeList> {
        let d = try await get("https://earthquake.usgs.gov/earthquakes/feed/v1.0/summary/2.5_day.geojson")
        return Envelope(updatedAt: Date(), source: SourceName.usgs, data: QuakeList(quakes: try USGSParser.parse(d)))
    }

    // GDELT 2.0 — newest 15-minute export (walks back up to 3 windows if the newest is not there yet).
    public func incidents(limit: Int = 1500) async throws -> Envelope<IncidentList> {
        let manifest = String(decoding: try await get("https://data.gdeltproject.org/gdeltv2/lastupdate.txt"), as: UTF8.self)
        guard let url = manifest.split(whereSeparator: \.isNewline)
            .compactMap({ $0.split(separator: " ").last.map(String.init) })
            .first(where: { $0.hasSuffix(".export.CSV.zip") }) else { throw DirectError.empty("gdelt manifest") }
        var candidates = [url]
        if let r = url.range(of: #"\d{14}(?=\.export\.CSV\.zip$)"#, options: .regularExpression) {
            let stamp = String(url[r])
            let a = Array(stamp)
            func n(_ x: Range<Int>) -> Int { Int(String(a[x])) ?? 0 }
            let t = ISO8601.civilSeconds(year: n(0..<4), month: n(4..<6), day: n(6..<8), hour: n(8..<10), minute: n(10..<12), second: n(12..<14))
            for k in 1...3 {
                let d = Date(timeIntervalSince1970: Double(t - k * 900))
                var cal = Calendar(identifier: .gregorian)
                cal.timeZone = TimeZone(identifier: "UTC")!
                let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: d)
                let s = String(format: "%04d%02d%02d%02d%02d%02d", c.year!, c.month!, c.day!, c.hour!, c.minute!, c.second!)
                candidates.append(url.replacingCharacters(in: r, with: s))
            }
        }
        for u in candidates {
            let https = u.hasPrefix("http://") ? "https://" + u.dropFirst(7) : u
            let zip: Data
            do { zip = try await get(https) } catch DirectError.http(404, _) { continue }
            let csv = String(decoding: try Inflate.firstZipEntry(zip), as: UTF8.self)
            var events: [Incident] = []
            for row in csv.split(separator: "\n") where events.count < limit {
                if let e = GDELTParser.parseRow(row), e.articles >= 2 { events.append(e) }   // 1-article rows are mostly noise
            }
            return Envelope(updatedAt: Date(), source: SourceName.gdelt,
                            data: IncidentList(window: https.split(separator: "/").last.map(String.init) ?? "", events: events))
        }
        throw DirectError.empty("gdelt export")
    }

    // CelesTrak — four groups. CelesTrak asks clients to cache; the app refreshes at most every 6 h.
    // If CelesTrak cannot be reached (it rate-limits busy IPs; some networks block it) the app falls back
    // to SatNOGS DB's public TLE list (≈1,700 objects, CC BY-SA 4.0), and always makes sure the ISS is in.
    public static let tleGroups = ["stations", "gps-ops", "weather", "starlink"]
    public static let celestrakHosts = ["https://celestrak.org", "https://celestrak.com"]
    public static let satnogsTLE = "https://db.satnogs.org/api/tle/?format=json"
    public static let issTLE = "https://api.wheretheiss.at/v1/satellites/25544/tles?format=text"

    public func satellites() async throws -> Envelope<SatelliteCatalog> {
        var groups: [TLEGroup] = []
        var sources: [String] = []
        // Probe with the small "stations" group (short timeout) and keep the host that answered.
        var host: String?
        for h in Self.celestrakHosts {
            if let d = try? await get("\(h)/NORAD/elements/gp.php?GROUP=stations&FORMAT=tle", timeout: 12) {
                let sets = TLEText.parse(String(decoding: d, as: UTF8.self))
                if !sets.isEmpty { groups.append(TLEGroup(group: "stations", sets: sets)); host = h; break }
            }
        }
        if let host {
            for g in Self.tleGroups where g != "stations" {
                if let d = try? await get("\(host)/NORAD/elements/gp.php?GROUP=\(g)&FORMAT=tle", timeout: 30) {
                    let sets = TLEText.parse(String(decoding: d, as: UTF8.self))
                    if !sets.isEmpty { groups.append(TLEGroup(group: g, sets: sets)) }
                }
            }
            sources.append(SourceName.celestrak)
        } else if let d = try? await get(Self.satnogsTLE, timeout: 30) {
            let fallback = SatNOGSParser.groups(d)
            if !fallback.isEmpty { groups += fallback; sources.append(SourceName.satnogs) }
        }
        if !TLEGroup.contains(groups, norad: SatelliteField.issNorad),
           let d = try? await get(Self.issTLE, timeout: 15) {
            let sets = TLEText.parse(String(decoding: d, as: UTF8.self))
            if !sets.isEmpty { groups.append(TLEGroup(group: "stations", sets: sets)); sources.append(SourceName.wheretheiss) }
        }
        guard !groups.isEmpty else { throw DirectError.empty("celestrak") }
        return Envelope(updatedAt: Date(), source: sources.joined(separator: " · "), data: SatelliteCatalog(groups: groups))
    }

    // Government traffic cameras — all whitelisted agencies in parallel; failures are skipped.
    public func cameras() async throws -> Envelope<CameraList> {
        let results = await withTaskGroup(of: [TrafficCamera].self) { group -> [TrafficCamera] in
            for s in CameraSources.all {
                group.addTask {
                    let headers = s.id == "digitraffic-fi" ? ["Digitraffic-User": "OiOi-EarthWatch"] : (s.id == "nzta" ? ["Accept": "application/xml"] : [:])
                    guard let d = try? await self.get(s.listURL, headers: headers) else { return [] }
                    return (try? CameraSources.parse(s.id, d)) ?? []
                }
            }
            var all: [TrafficCamera] = []
            for await part in group { all.append(contentsOf: part) }
            return all
        }
        guard !results.isEmpty else { throw DirectError.empty("cameras") }
        return Envelope(updatedAt: Date(), source: SourceName.cameras, data: CameraList(cameras: results.sorted { $0.id < $1.id }))
    }

    public nonisolated func channels() -> Envelope<ChannelList> {
        Envelope(updatedAt: LiveChannels.reviewed, source: SourceName.channels, data: ChannelList(channels: LiveChannels.all))
    }

    // Digitraffic AIS — incremental positions since `sinceMs`, and the static vessel list.
    static let digitrafficHeaders = ["Digitraffic-User": "OiOi-EarthWatch", "Accept": "application/json"]

    public func aisLocations(sinceMs: Int64) async throws -> [Vessel] {
        let d = try await get("https://meri.digitraffic.fi/api/ais/v1/locations?from=\(sinceMs)", headers: Self.digitrafficHeaders)
        return try DigitrafficParser.locations(d)
    }

    public func aisVessels() async throws -> (meta: [Int: AISMeta], raw: Data) {
        let d = try await get("https://meri.digitraffic.fi/api/ais/v1/vessels", headers: Self.digitrafficHeaders)
        return (try DigitrafficParser.vessels(d), d)
    }
}
