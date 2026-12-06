// OiOi Earth Watch · live aircraft from adsb.lol (https://api.adsb.lol/docs), read straight from the
// phone: no key, no server of ours. adsb.lol allows 500 requests per IP per day on /v2; its data is
// licensed ODbL 1.0 and must be attributed ("adsb.lol" + ODbL in the layer note and About).
// Route lookups (/api/0/routeset) are free and do not count against the allowance.
// Copyright (c) 2026 Lixin Yin. MIT License.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - Model

public struct Aircraft: Hashable, Sendable, Identifiable, Codable {
    /// ICAO 24-bit address, lowercase hex ("3965a1"); "~" prefix for non-ICAO (TIS-B) targets.
    public var hex: String
    /// Flight callsign, trimmed ("AFR279"); nil when not broadcast.
    public var callsign: String?
    public var registration: String?
    /// ICAO type designator ("B77W").
    public var type: String?
    public var lat: Double
    public var lon: Double
    /// Barometric altitude in feet; nil when unknown or on the ground.
    public var altFt: Double?
    public var onGround: Bool
    /// Ground speed, knots.
    public var speedKn: Double?
    /// Track over ground, degrees true.
    public var trackDeg: Double?
    /// Vertical rate, ft/min.
    public var verticalFpm: Double?
    public var squawk: String?
    /// Time of the position report.
    public var time: Date

    public init(hex: String, callsign: String? = nil, registration: String? = nil, type: String? = nil,
                lat: Double, lon: Double, altFt: Double? = nil, onGround: Bool = false, speedKn: Double? = nil,
                trackDeg: Double? = nil, verticalFpm: Double? = nil, squawk: String? = nil, time: Date) {
        self.hex = hex; self.callsign = callsign; self.registration = registration; self.type = type
        self.lat = lat; self.lon = lon; self.altFt = altFt; self.onGround = onGround; self.speedKn = speedKn
        self.trackDeg = trackDeg; self.verticalFpm = verticalFpm; self.squawk = squawk; self.time = time
    }

    public var id: String { hex }
    public var point: GeoPoint { GeoPoint(lat: lat, lon: lon) }
    /// Best name for a title: callsign, else registration, else hex.
    public var displayName: String { callsign ?? registration ?? hex.uppercased() }
    public var motionFix: MotionFix {
        MotionFix(point: point, speedKn: onGround ? min(speedKn ?? 0, 40) : (speedKn ?? 0), courseDeg: trackDeg,
                  headingDeg: trackDeg, time: time)
    }
}

/// Origin → destination as adsb.lol knows it (crowd-sourced; can be wrong, so it is checked for plausibility).
public struct FlightRoute: Hashable, Sendable, Codable {
    public struct Airport: Hashable, Sendable, Codable {
        public var icao: String?
        public var iata: String?
        public var name: String?
        public var location: String?
        public var country: String?
        public var lat: Double?
        public var lon: Double?
        public init(icao: String?, iata: String?, name: String?, location: String?, country: String?, lat: Double?, lon: Double?) {
            self.icao = icao; self.iata = iata; self.name = name; self.location = location; self.country = country
            self.lat = lat; self.lon = lon
        }
        /// "LHR" (IATA) or "EGLL" (ICAO).
        public var code: String { iata ?? icao ?? "?" }
        public var point: GeoPoint? { lat.flatMap { la in lon.map { GeoPoint(lat: la, lon: $0) } } }
    }

    public var callsign: String
    public var airports: [Airport]
    /// adsb.lol's own plausibility verdict, when it gives one.
    public var plausible: Bool?

    public init(callsign: String, airports: [Airport], plausible: Bool? = nil) {
        self.callsign = callsign; self.airports = airports; self.plausible = plausible
    }

    public var origin: Airport? { airports.first }
    public var destination: Airport? { airports.count > 1 ? airports.last : nil }

    /// A route is shown only if the aircraft sits roughly on the way between its first and last airport.
    public func isPlausible(for p: GeoPoint) -> Bool {
        if plausible == false { return false }
        guard airports.count >= 2, let a = origin?.point, let b = destination?.point else { return false }
        let direct = GeoMath.distanceKm(a, b)
        let via = GeoMath.distanceKm(a, p) + GeoMath.distanceKm(p, b)
        return via <= direct * 1.3 + 250
    }
}

// MARK: - Parsing

public enum ADSBParser {
    /// /v2/* response → aircraft with a usable position. `now` is the server clock when present.
    public static func parse(_ data: Data) throws -> (aircraft: [Aircraft], now: Date) {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw DirectError.empty("adsb.lol") }
        let now = num(root["now"]).map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date()
        let list = root["ac"] as? [[String: Any]] ?? []
        var out: [Aircraft] = []
        out.reserveCapacity(list.count)
        for o in list {
            guard var hex = (o["hex"] as? String)?.lowercased(), !hex.isEmpty else { continue }
            hex = hex.trimmingCharacters(in: .whitespaces)
            var lat = num(o["lat"]), lon = num(o["lon"])
            var seen = num(o["seen_pos"]) ?? num(o["seen"]) ?? 0
            if lat == nil || lon == nil, let last = o["lastPosition"] as? [String: Any] {
                lat = num(last["lat"]); lon = num(last["lon"]); seen = num(last["seen_pos"]) ?? 120
            }
            guard let la = lat, let lo = lon, abs(la) <= 90, abs(lo) <= 180, seen < 300 else { continue }
            let ground = (o["alt_baro"] as? String)?.lowercased() == "ground"
            let alt = ground ? nil : (num(o["alt_baro"]) ?? num(o["alt_geom"]))
            out.append(Aircraft(hex: hex,
                                callsign: clean(o["flight"] as? String),
                                registration: clean(o["r"] as? String),
                                type: clean(o["t"] as? String),
                                lat: la, lon: lo, altFt: alt, onGround: ground,
                                speedKn: num(o["gs"]),
                                trackDeg: num(o["track"]) ?? num(o["true_heading"]),
                                verticalFpm: num(o["baro_rate"]) ?? num(o["geom_rate"]),
                                squawk: clean(o["squawk"] as? String),
                                time: now.addingTimeInterval(-max(0, seen))))
        }
        return (out, now)
    }

    /// /api/0/routeset (array) or a single standing-data route object.
    public static func parseRoutes(_ data: Data) -> [FlightRoute] {
        guard let any = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let objects: [[String: Any]]
        if let arr = any as? [[String: Any]] { objects = arr }
        else if let one = any as? [String: Any] { objects = [one] }
        else { return [] }
        return objects.compactMap { o in
            guard let cs = clean(o["callsign"] as? String) else { return nil }
            let airports = (o["_airports"] as? [[String: Any]] ?? []).map { a in
                FlightRoute.Airport(icao: clean(a["icao"] as? String), iata: clean(a["iata"] as? String),
                                    name: clean(a["name"] as? String), location: clean(a["location"] as? String),
                                    country: clean(a["countryiso2"] as? String), lat: num(a["lat"]), lon: num(a["lon"]))
            }
            guard !airports.isEmpty else { return nil }
            var plausible: Bool?
            if let b = o["plausible"] as? Bool { plausible = b } else if let n = num(o["plausible"]) { plausible = n != 0 }
            return FlightRoute(callsign: cs, airports: airports, plausible: plausible)
        }
    }

    static func num(_ v: Any?) -> Double? {
        if let d = v as? Double { return d.isFinite ? d : nil }
        if let i = v as? Int { return Double(i) }
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }

    static func clean(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }
}

// MARK: - What the user typed

public enum FlightQuery: Hashable, Sendable {
    case callsign(String)
    case registration(String)
    case hex(String)

    /// Airline IATA → ICAO designators for the airlines people most often type by flight number
    /// ("CA981" → "CCA981"). ADS-B callsigns use the ICAO form.
    public static let iataToICAO: [String: String] = [
        "CA": "CCA", "MU": "CES", "CZ": "CSN", "HU": "CHH", "3U": "CSC", "ZH": "CSZ", "MF": "CXA", "FM": "CSH",
        "HO": "DKH", "9C": "CQH", "SC": "CDG", "KN": "CUA", "GS": "GCR", "JD": "CBJ", "8L": "LKE", "CX": "CPA",
        "UO": "HKE", "BR": "EVA", "CI": "CAL", "NH": "ANA", "JL": "JAL", "MM": "APJ", "GK": "JJP", "KE": "KAL",
        "OZ": "AAR", "SQ": "SIA", "TR": "TGW", "TG": "THA", "VN": "HVN", "MH": "MAS", "GA": "GIA", "PR": "PAL",
        "AK": "AXM", "QF": "QFA", "NZ": "ANZ", "EK": "UAE", "QR": "QTR", "EY": "ETD", "TK": "THY", "BA": "BAW",
        "VS": "VIR", "LH": "DLH", "AF": "AFR", "KL": "KLM", "IB": "IBE", "AY": "FIN", "SK": "SAS", "LX": "SWR",
        "OS": "AUA", "AZ": "ITY", "U2": "EZY", "FR": "RYR", "W6": "WZZ", "AA": "AAL", "DL": "DAL", "UA": "UAL",
        "WN": "SWA", "B6": "JBU", "AS": "ASA", "AC": "ACA", "WS": "WJA", "NK": "NKS", "F9": "FFT", "AM": "AMX",
        "LA": "LAN", "AI": "AIC", "6E": "IGO", "SU": "AFL", "ET": "ETH", "MS": "MSR", "SA": "SAA", "SV": "SVA",
        "HX": "CRK", "LO": "LOT", "TP": "TAP", "EI": "EIN", "SN": "BEL", "A3": "AEE", "UX": "AEA", "VY": "VLG",
    ]

    /// Candidate lookups for a query, most likely first (at most 3, so a miss costs little allowance).
    public static func candidates(_ raw: String) -> [FlightQuery] {
        let s = raw.uppercased().filter { !$0.isWhitespace }
        guard (2...10).contains(s.count), s.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }),
              s.contains(where: \.isNumber) || s.contains("-") else { return [] }   // G-XWBA has no digit
        var out: [FlightQuery] = []
        func add(_ q: FlightQuery) { if !out.contains(q) { out.append(q) } }
        func matches(_ pattern: String) -> Bool { s.range(of: pattern, options: .regularExpression) != nil }

        if s.contains("-") {
            if matches("^[A-Z0-9]{1,3}-[A-Z0-9]{2,5}$") { add(.registration(s)) }
            return out
        }
        // Registrations typed without the dash: Chinese B-1234 / B-30A1, US N-numbers, Japanese JA123A.
        if matches("^B[0-9][0-9A-Z]{3}$") { add(.registration("B-" + String(s.dropFirst()))) }
        if matches("^N[1-9][0-9A-Z]{0,4}$") { add(.registration(s)) }
        if matches("^JA[0-9]{3}[0-9A-Z]$") { add(.registration(s)) }
        // ICAO callsign: 3 letters + flight number.
        if matches("^[A-Z]{3}[0-9][0-9A-Z]{0,3}$") { add(.callsign(s)) }
        // IATA flight number: 2-character airline code + number.
        if matches("^[A-Z0-9]{2}[0-9]{1,4}[A-Z]?$"), s.prefix(2).contains(where: \.isLetter) {
            let code = String(s.prefix(2))
            var number = String(s.dropFirst(2))
            while number.count > 1, number.hasPrefix("0") { number.removeFirst() }
            if let icao = iataToICAO[code] { add(.callsign(icao + number)) }
        }
        // ICAO 24-bit address.
        if matches("^[0-9A-F]{6}$"), s.contains(where: \.isLetter) { add(.hex(s.lowercased())) }
        if out.isEmpty, matches("^[A-Z0-9]{3,8}$") { add(.callsign(s)) }
        return Array(out.prefix(3))
    }

    /// Worth offering a flight lookup for this search text.
    public static func looksLikeFlight(_ raw: String) -> Bool { !candidates(raw).isEmpty }

    var path: String {
        switch self {
        case .callsign(let c): return "v2/callsign/" + c
        case .registration(let r): return "v2/reg/" + r
        case .hex(let h): return "v2/hex/" + h
        }
    }
}

// MARK: - Daily allowance (500 /v2 requests per IP per day)

public struct ADSBQuota: Codable, Sendable, Equatable {
    public static let dailyLimit = 500

    public enum Level: Int, Sendable, Comparable {
        case normal, slow, critical, exhausted
        public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }

    public var used: Int
    public var limit: Int
    /// When the current window ends (from x-ratelimit-reset when the server sent it, else next UTC midnight).
    public var windowEnds: Date

    public init(now: Date = Date()) {
        used = 0
        limit = Self.dailyLimit
        windowEnds = Self.nextUTCMidnight(after: now)
    }

    public static func nextUTCMidnight(after d: Date) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let start = cal.startOfDay(for: d)
        return cal.date(byAdding: .day, value: 1, to: start) ?? d.addingTimeInterval(86400)
    }

    public var remaining: Int { max(0, limit - used) }

    public mutating func roll(now: Date) {
        if now >= windowEnds {
            used = 0
            windowEnds = Self.nextUTCMidnight(after: now)
        }
    }

    /// Count one request made on this device.
    public mutating func record(now: Date) {
        roll(now: now)
        used += 1
    }

    /// The server's view wins (other apps behind the same IP share the allowance).
    public mutating func adopt(_ h: RateHeaders, now: Date) {
        if let l = h.limit, l > 0 { limit = l }
        if let r = h.remaining { used = max(0, limit - r) }
        if let s = h.resetIn, s > 0, s <= 2 * 86400 { windowEnds = now.addingTimeInterval(s) }
    }

    public var level: Level {
        let f = Double(used) / Double(max(1, limit))
        if used >= limit - 15 { return .exhausted }
        if f >= 0.84 { return .critical }
        if f >= 0.6 { return .slow }
        return .normal
    }

    /// Interval for automatic refreshes, or nil = pause them (a user's own search may still run).
    public func backgroundInterval(base: TimeInterval) -> TimeInterval? {
        switch level {
        case .normal: return base
        case .slow: return base * 2
        case .critical: return base * 4
        case .exhausted: return nil
        }
    }

    /// Keep the last few requests for searches the user asks for explicitly.
    public var allowsUserSearch: Bool { used < limit - 2 }
}

public struct RateHeaders: Sendable, Equatable {
    public var limit: Int?
    public var remaining: Int?
    public var resetIn: TimeInterval?
    public init(limit: Int? = nil, remaining: Int? = nil, resetIn: TimeInterval? = nil) {
        self.limit = limit; self.remaining = remaining; self.resetIn = resetIn
    }

    /// x-ratelimit-limit: "500, 500;w=86400" · x-ratelimit-remaining: "397" · x-ratelimit-reset: "69791"
    public init(_ header: (String) -> String?) {
        func firstInt(_ s: String?) -> Int? {
            guard let s else { return nil }
            let digits = s.trimmingCharacters(in: .whitespaces).prefix { $0.isNumber }
            return Int(digits)
        }
        limit = firstInt(header("x-ratelimit-limit"))
        remaining = firstInt(header("x-ratelimit-remaining"))
        resetIn = firstInt(header("x-ratelimit-reset")).map(TimeInterval.init)
    }

    /// Retry-After: seconds or an HTTP date. Clamped to 10 s … 1 h; 60 s when missing.
    public static func retryAfter(_ value: String?, now: Date = Date()) -> TimeInterval {
        guard let v = value?.trimmingCharacters(in: .whitespaces), !v.isEmpty else { return 60 }
        if let s = Double(v) { return min(3600, max(10, s)) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let d = f.date(from: v) { return min(3600, max(10, d.timeIntervalSince(now))) }
        return 60
    }
}

// MARK: - Nearby layer planning

public struct NearbyQuery: Hashable, Sendable {
    public var center: GeoPoint
    /// Nautical miles, 1…250 (adsb.lol maximum).
    public var radiusNm: Int
    public init(center: GeoPoint, radiusNm: Int) { self.center = center; self.radiusNm = radiusNm }
}

public enum NearbyPlanner {
    public static let maxRadiusNm = 250
    /// Show aircraft only while the view is no wider than this (beyond: "zoom in" hint).
    public static let maxViewRadiusNm = 420.0

    /// Circle around the viewport centre covering the view (capped at 250 NM), nil when zoomed out too far.
    public static func query(for b: GeoBounds) -> NearbyQuery? {
        let c = b.center
        let corners = [GeoPoint(lat: b.north, lon: b.east), GeoPoint(lat: b.south, lon: b.west),
                       GeoPoint(lat: b.north, lon: b.west), GeoPoint(lat: b.south, lon: b.east)]
        let km = corners.map { GeoMath.distanceKm(c, $0) }.max() ?? 0
        let nm = km / 1.852
        guard nm.isFinite, nm <= maxViewRadiusNm else { return nil }
        // The centre is rounded to 0.1° (≈ 11 km, coarse) so a map centred on the user's own position
        // never sends a precise location; the radius grows by 5 NM to cover the rounding.
        return NearbyQuery(center: GeoPoint(lat: (c.lat * 10).rounded() / 10, lon: (c.lon * 10).rounded() / 10),
                           radiusNm: max(5, min(maxRadiusNm, Int(nm.rounded(.up)) + 5)))
    }

    /// Does the circle already fetched cover most of the new one? (Then a camera move needs no request.)
    public static func covers(_ old: NearbyQuery, _ new: NearbyQuery) -> Bool {
        let d = GeoMath.distanceKm(old.center, new.center) / 1.852
        return d + Double(new.radiusNm) * 0.8 <= Double(old.radiusNm)
    }
}

// MARK: - Client

public enum ADSBError: Error, Equatable {
    case rateLimited(retryAfter: TimeInterval)
    case http(Int)
}

/// One adsb.lol response: aircraft + the rate-limit headers that came with it.
public struct ADSBResponse: Sendable {
    public var aircraft: [Aircraft]
    public var now: Date
    public var rate: RateHeaders
}

public actor ADSBClient {
    public static let base = URL(string: "https://api.adsb.lol/")!
    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session { self.session = session; return }
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        cfg.httpAdditionalHeaders = ["User-Agent": DirectClient.userAgent, "Accept": "application/json"]
        self.session = URLSession(configuration: cfg)
    }

    public static func url(_ q: FlightQuery) -> URL { URL(string: q.path, relativeTo: base)!.absoluteURL }

    public static func url(_ q: NearbyQuery) -> URL {
        URL(string: String(format: "v2/point/%.3f/%.3f/%ld", q.center.lat, q.center.lon, q.radiusNm), relativeTo: base)!.absoluteURL
    }

    public func lookup(_ q: FlightQuery) async throws -> ADSBResponse { try await get(Self.url(q)) }

    public func nearby(_ q: NearbyQuery) async throws -> ADSBResponse { try await get(Self.url(q)) }

    private func get(_ url: URL) async throws -> ADSBResponse {
        var req = URLRequest(url: url)
        req.setValue(DirectClient.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await session.data(for: req)
        let http = resp as? HTTPURLResponse
        let code = http?.statusCode ?? 0
        let rate = RateHeaders { http?.value(forHTTPHeaderField: $0) }
        if code == 429 { throw ADSBError.rateLimited(retryAfter: RateHeaders.retryAfter(http?.value(forHTTPHeaderField: "Retry-After"))) }
        guard (200..<300).contains(code) else { throw ADSBError.http(code) }
        let parsed = try ADSBParser.parse(data)
        return ADSBResponse(aircraft: parsed.aircraft, now: parsed.now, rate: rate)
    }

    /// Origin/destination. Tries the free routeset endpoint, then adsb.lol's standing-data file. nil = unknown.
    public func route(callsign: String, at p: GeoPoint) async -> FlightRoute? {
        let cs = callsign.uppercased()
        var post = URLRequest(url: URL(string: "api/0/routeset", relativeTo: Self.base)!.absoluteURL)
        post.httpMethod = "POST"
        post.setValue("application/json", forHTTPHeaderField: "Content-Type")
        post.setValue(DirectClient.userAgent, forHTTPHeaderField: "User-Agent")
        post.httpBody = try? JSONSerialization.data(withJSONObject: ["planes": [["callsign": cs, "lat": p.lat, "lng": p.lon]]])
        if let (data, resp) = try? await session.data(for: post), ((resp as? HTTPURLResponse)?.statusCode ?? 0) < 300,
           let r = ADSBParser.parseRoutes(data).first(where: { $0.callsign.uppercased() == cs }) {
            return r.isPlausible(for: p) ? r : nil
        }
        guard cs.count >= 3, cs.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
              let url = URL(string: "https://vrs-standing-data.adsb.lol/routes/\(cs.prefix(2))/\(cs).json") else { return nil }
        var req = URLRequest(url: url)
        req.setValue(DirectClient.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req), ((resp as? HTTPURLResponse)?.statusCode ?? 0) == 200,
              let r = ADSBParser.parseRoutes(data).first else { return nil }
        return r.isPlausible(for: p) ? r : nil
    }
}

public enum ADSBAttribution {
    public static let source = "adsb.lol (ODbL 1.0)"
}
