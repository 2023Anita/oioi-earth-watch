// OiOi Earth Watch · parsers: Worker JSON, AIS fields, USGS GeoJSON fallback, GDELT export rows.
// Copyright (c) 2026 Lixin Yin. MIT License.

import Foundation

public enum APIDecoder {
    /// JSON decoder matching the Worker: ISO-8601 dates with or without fractional seconds.
    public static func make() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { dec in
            let c = try dec.singleValueContainer()
            if let ms = try? c.decode(Double.self) { return Date(timeIntervalSince1970: ms / 1000) }
            let s = try c.decode(String.self)
            if let date = ISO8601.parse(s) { return date }
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Bad date \(s)")
        }
        return d
    }

    public static func makeEncoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .custom { date, enc in
            var c = enc.singleValueContainer()
            try c.encode(ISO8601.format(date))
        }
        return e
    }
}

public enum ISO8601 {
    public static func parse(_ s: String) -> Date? {
        // Hand-rolled to stay identical on Linux and iOS and avoid formatter allocation per row.
        // Accepts YYYY-MM-DDTHH:MM:SS(.fff)?(Z|±HH:MM)
        let b = Array(s.utf8)
        guard b.count >= 19 else { return nil }
        func num(_ from: Int, _ len: Int) -> Int? {
            var v = 0
            for i in from..<(from + len) {
                guard i < b.count, b[i] >= 48, b[i] <= 57 else { return nil }
                v = v * 10 + Int(b[i] - 48)
            }
            return v
        }
        guard let y = num(0, 4), let mo = num(5, 2), let d = num(8, 2), let h = num(11, 2), let mi = num(14, 2),
              let se = num(17, 2) else { return nil }
        var i = 19
        var frac = 0.0
        if i < b.count, b[i] == UInt8(ascii: ".") {
            i += 1
            var scale = 0.1
            while i < b.count, b[i] >= 48, b[i] <= 57 { frac += Double(b[i] - 48) * scale; scale /= 10; i += 1 }
        }
        var offset = 0
        if i < b.count {
            if b[i] == UInt8(ascii: "Z") { offset = 0 } else if b[i] == UInt8(ascii: "+") || b[i] == UInt8(ascii: "-") {
                guard let oh = num(i + 1, 2) else { return nil }
                let om = num(i + 4, 2) ?? num(i + 3, 2) ?? 0
                offset = (oh * 3600 + om * 60) * (b[i] == UInt8(ascii: "-") ? -1 : 1)
            }
        }
        let secs = civilSeconds(year: y, month: mo, day: d, hour: h, minute: mi, second: se)
        return Date(timeIntervalSince1970: Double(secs - offset) + frac)
    }

    /// Exact UTC epoch seconds for a civil date (integer arithmetic, Howard Hinnant's algorithm).
    public static func civilSeconds(year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0, second: Int = 0) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (month + 9) % 12
        let doy = (153 * mp + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146097 + doe - 719468
        return days * 86400 + hour * 3600 + minute * 60 + second
    }

    public static func format(_ date: Date) -> String {
        let t = date.timeIntervalSince1970
        let whole = Int((t).rounded(.down) + ((t - t.rounded(.down)) > 0.9995 ? 1 : 0))
        var days = Int(floor(Double(whole) / 86400))
        var secs = whole - days * 86400
        if secs >= 86400 { secs -= 86400; days += 1 }
        // civil from days (Howard Hinnant)
        let z = days + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        var y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        if m <= 2 { y += 1 }
        func p2(_ v: Int) -> String { v < 10 ? "0\(v)" : "\(v)" }
        return "\(y)-\(p2(m))-\(p2(d))T\(p2(secs / 3600)):\(p2(secs % 3600 / 60)):\(p2(secs % 60))Z"
    }
}

public enum AIS {
    public enum Category: String, Codable, Sendable, CaseIterable {
        case cargo, tanker, passenger, fishing, tug, highSpeed, pleasure, sailing, military, lawEnforcement, sar, other
    }

    /// AIS ship-and-cargo type → display category (ITU-R M.1371-5, table 53).
    public static func category(forType t: Int?) -> Category {
        guard let t else { return .other }
        switch t {
        case 30: return .fishing
        case 31, 32, 52: return .tug
        case 35: return .military
        case 36: return .sailing
        case 37: return .pleasure
        case 40...49: return .highSpeed
        case 51: return .sar
        case 55: return .lawEnforcement
        case 60...69: return .passenger
        case 70...79: return .cargo
        case 80...89: return .tanker
        default: return .other
        }
    }

    /// Navigational status → string-catalog key.
    public static func navStatusKey(_ code: Int?) -> String? {
        switch code {
        case 0: return "nav.underway"
        case 1: return "nav.anchored"
        case 2: return "nav.notUnderCommand"
        case 3: return "nav.restricted"
        case 4: return "nav.constrained"
        case 5: return "nav.moored"
        case 6: return "nav.aground"
        case 7: return "nav.fishing"
        case 8: return "nav.sailing"
        default: return nil
        }
    }

    public struct ETA: Equatable, Sendable {
        public var month: Int, day: Int, hour: Int, minute: Int
    }

    /// Decodes the 20-bit AIS ETA field; nil when "not available" (month 0, day 0, hour 24, minute 60).
    public static func decodeETA(_ raw: Int?) -> ETA? {
        guard let e = raw else { return nil }
        let eta = ETA(month: (e >> 16) & 15, day: (e >> 11) & 31, hour: (e >> 6) & 31, minute: e & 63)
        guard (1...12).contains(eta.month), (1...31).contains(eta.day), eta.hour < 24, eta.minute < 60 else { return nil }
        return eta
    }

    /// Next date (UTC) matching the ETA, relative to `now` — AIS ETAs carry no year.
    public static func etaDate(_ eta: ETA, now: Date) -> Date? {
        let jdNow = Astro.julianDate(now)
        let yearNow = Int(ISO8601.format(now).prefix(4)) ?? 2026
        for y in [yearNow, yearNow + 1] {
            let secs = ISO8601.civilSeconds(year: y, month: eta.month, day: eta.day, hour: eta.hour, minute: eta.minute)
            let jd = Double(secs) / 86400 + 2440587.5
            if jd >= jdNow - 1 { return Date(timeIntervalSince1970: Double(secs)) }
        }
        return nil
    }

    /// Maritime Identification Digits → ISO 3166 alpha-2 flag state (subset covering ~95% of traffic;
    /// unknown MIDs return nil and the card simply omits the flag line).
    public static func flagState(mmsi: Int) -> String? {
        let s = String(mmsi)
        guard s.count == 9, let mid = Int(s.prefix(3)) else { return nil }
        return midTable[mid]
    }

    static let midTable: [Int: String] = [
        201: "AL", 205: "BE", 209: "CY", 210: "CY", 211: "DE", 212: "CY", 213: "GE", 214: "MD", 215: "MT",
        218: "DE", 219: "DK", 220: "DK", 224: "ES", 225: "ES", 226: "FR", 227: "FR", 228: "FR", 229: "MT",
        230: "FI", 231: "FO", 232: "GB", 233: "GB", 234: "GB", 235: "GB", 236: "GI", 237: "GR", 238: "HR",
        239: "GR", 240: "GR", 241: "GR", 242: "MA", 243: "HU", 244: "NL", 245: "NL", 246: "NL", 247: "IT",
        248: "MT", 249: "MT", 250: "IE", 251: "IS", 255: "PT", 256: "MT", 257: "NO", 258: "NO", 259: "NO",
        261: "PL", 263: "PT", 265: "SE", 266: "SE", 267: "SK", 269: "CH", 271: "TR", 272: "UA", 273: "RU",
        275: "LV", 276: "EE", 277: "LT", 278: "SI", 303: "US", 304: "AG", 305: "AG", 308: "BS", 309: "BS",
        310: "BM", 311: "BS", 312: "BZ", 316: "CA", 319: "KY", 338: "US", 341: "KN", 345: "MX", 351: "PA",
        352: "PA", 353: "PA", 354: "PA", 355: "PA", 356: "PA", 357: "PA", 366: "US", 367: "US", 368: "US",
        369: "US", 370: "PA", 371: "PA", 372: "PA", 373: "PA", 374: "PA", 375: "VC", 376: "VC", 377: "VC",
        403: "SA", 412: "CN", 413: "CN", 414: "CN", 416: "TW", 419: "IN", 422: "IR", 431: "JP", 432: "JP",
        440: "KR", 441: "KR", 450: "LB", 457: "MN", 463: "PK", 470: "AE", 471: "AE", 477: "HK", 503: "AU",
        512: "NZ", 525: "ID", 533: "MY", 538: "MH", 548: "PH", 563: "SG", 564: "SG", 565: "SG", 566: "SG",
        567: "TH", 574: "VN", 577: "VU", 603: "AO", 620: "KM", 622: "EG", 636: "LR", 637: "LR", 657: "NG",
        667: "SL", 668: "ST", 701: "AR", 710: "BR", 725: "CL", 730: "CO", 760: "PE", 770: "UY", 775: "VE",
    ]
}

/// Direct USGS GeoJSON parser (fallback when the Worker is unreachable; same output as the Worker).
public enum USGSParser {
    struct FC: Decodable { let features: [F] }
    struct F: Decodable { let id: String; let properties: P; let geometry: G }
    struct P: Decodable { let mag: Double?; let place: String?; let time: Int64; let url: String?; let tsunami: Int?; let alert: String? }
    struct G: Decodable { let coordinates: [Double] }

    public static func parse(_ data: Data) throws -> [Earthquake] {
        let fc = try JSONDecoder().decode(FC.self, from: data)
        return fc.features.compactMap { f in
            guard f.geometry.coordinates.count >= 2 else { return nil }
            let c = f.geometry.coordinates
            return Earthquake(id: f.id, lat: c[1], lon: c[0], depth: c.count > 2 ? c[2] : nil, mag: f.properties.mag,
                              place: f.properties.place, time: f.properties.time, url: f.properties.url,
                              tsunami: f.properties.tsunami, alert: f.properties.alert)
        }
        .sorted { ($0.mag ?? -9) > ($1.mag ?? -9) }
    }
}

/// GDELT 2.0 Events export row parser (61 tab-separated columns). Mirrors worker/src/sources/gdelt.ts.
public enum GDELTParser {
    static let colId = 0, colSqlDate = 1, colRoot = 28, colQuad = 29, colGoldstein = 30, colArticles = 33,
               colTone = 34, colGeoName = 52, colGeoCountry = 53, colLat = 56, colLon = 57, colDateAdded = 59, colURL = 60

    public static func parseRow(_ row: Substring) -> Incident? {
        let c = row.split(separator: "\t", omittingEmptySubsequences: false)
        guard c.count >= 61, let lat = Double(c[colLat]), let lon = Double(c[colLon]),
              lat.isFinite, lon.isFinite, !(lat == 0 && lon == 0) else { return nil }
        let url = String(c[colURL]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard SourceLink.isSafeExternal(url) else { return nil }
        return Incident(id: String(c[colId]), lat: lat, lon: lon,
                        name: c[colGeoName].isEmpty ? "—" : String(c[colGeoName]),
                        country: c[colGeoCountry].isEmpty ? nil : String(c[colGeoCountry]),
                        root: c[colRoot].isEmpty ? nil : String(c[colRoot]),
                        quad: Int(c[colQuad]) ?? 0, goldstein: Double(c[colGoldstein]), tone: Double(c[colTone]),
                        articles: Int(c[colArticles]) ?? 0, url: url,
                        date: gdeltDate(String(c[colDateAdded]), String(c[colSqlDate])) ?? Date(timeIntervalSince1970: 0))
    }

    public static func parse(_ csv: String, limit: Int = 2000) -> [Incident] {
        var out: [Incident] = []
        for row in csv.split(separator: "\n") where out.count < limit {
            if let e = parseRow(row) { out.append(e) }
        }
        return out
    }

    static func gdeltDate(_ added: String, _ sql: String) -> Date? {
        let s = added.count == 14 ? added : (sql.count == 8 ? sql + "000000" : "")
        guard s.count == 14 else { return nil }
        let a = Array(s)
        func n(_ r: Range<Int>) -> Int { Int(String(a[r])) ?? 0 }
        return Date(timeIntervalSince1970: Double(ISO8601.civilSeconds(year: n(0..<4), month: n(4..<6), day: n(6..<8),
                                                                        hour: n(8..<10), minute: n(10..<12), second: n(12..<14))))
    }

    /// CAMEO root code → string-catalog key for the event type line.
    public static func rootKey(_ root: String?) -> String {
        switch root {
        case "01", "02", "03", "04", "05": return "incident.root.diplomacy"
        case "06", "07": return "incident.root.aid"
        case "08": return "incident.root.concession"
        case "09": return "incident.root.investigation"
        case "10", "11", "12": return "incident.root.dispute"
        case "13": return "incident.root.threat"
        case "14": return "incident.root.protest"
        case "15": return "incident.root.forcePosture"
        case "16": return "incident.root.reduceRelations"
        case "17": return "incident.root.coercion"
        case "18", "19", "20": return "incident.root.violence"
        default: return "incident.root.other"
        }
    }
}
