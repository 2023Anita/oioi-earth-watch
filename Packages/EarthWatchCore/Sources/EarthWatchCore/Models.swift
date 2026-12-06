// OiOi Earth Watch · data models = the JSON contract of the Cloudflare Worker (worker/src/types.ts).
// Copyright (c) 2026 Lixin Yin. MIT License.
//
// Keys are short on purpose: the ship snapshot can hold 20k rows. Keep this file and
// worker/src/types.ts in sync; ContractTests decode fixtures written in the Worker's format.

import Foundation

// MARK: - Envelope

public struct Envelope<Payload: Codable & Sendable>: Codable, Sendable {
    /// ISO-8601 time the Worker built this snapshot.
    public var updatedAt: Date
    /// Human-readable upstream attribution, e.g. "USGS", "Fintraffic Digitraffic · aisstream.io".
    public var source: String
    public var data: Payload

    public init(updatedAt: Date, source: String, data: Payload) {
        self.updatedAt = updatedAt
        self.source = source
        self.data = data
    }
}

// MARK: - Ships (maritime, sdk_naval)

public struct Vessel: Codable, Hashable, Sendable, Identifiable {
    public var mmsi: Int
    public var name: String?
    public var lat: Double
    public var lon: Double
    /// Speed over ground, knots.
    public var sog: Double?
    /// Course over ground, degrees; 360 = unknown.
    public var cog: Double?
    /// True heading, degrees; 511 = unknown.
    public var hdg: Double?
    /// AIS navigational status code.
    public var nav: Int?
    /// AIS ship-and-cargo type code.
    public var type: Int?
    /// Report time, epoch ms.
    public var ts: Int64
    public var dest: String?
    public var call: String?
    public var imo: Int?
    public var len: Double?
    public var beam: Double?
    /// Draught in metres.
    public var draught: Double?
    /// AIS ETA raw bit-field (month<<16 | day<<11 | hour<<6 | minute).
    public var eta: Int?

    public var id: Int { mmsi }

    public init(mmsi: Int, name: String? = nil, lat: Double, lon: Double, sog: Double? = nil, cog: Double? = nil,
                hdg: Double? = nil, nav: Int? = nil, type: Int? = nil, ts: Int64, dest: String? = nil,
                call: String? = nil, imo: Int? = nil, len: Double? = nil, beam: Double? = nil,
                draught: Double? = nil, eta: Int? = nil) {
        self.mmsi = mmsi; self.name = name; self.lat = lat; self.lon = lon; self.sog = sog; self.cog = cog
        self.hdg = hdg; self.nav = nav; self.type = type; self.ts = ts; self.dest = dest; self.call = call
        self.imo = imo; self.len = len; self.beam = beam; self.draught = draught; self.eta = eta
    }

    public var point: GeoPoint { GeoPoint(lat: lat, lon: lon) }
    public var time: Date { Date(timeIntervalSince1970: Double(ts) / 1000) }
    public var category: AIS.Category { AIS.category(forType: type) }
    /// Only ships that declare themselves as military/law-enforcement in public AIS (type 35, 55).
    public var isNavalByAIS: Bool { type == 35 }
    public var motionFix: MotionFix {
        MotionFix(point: point, speedKn: sog ?? 0, courseDeg: cog, headingDeg: hdg, time: time)
    }
}

public struct ShipSnapshot: Codable, Sendable {
    public var ships: [Vessel]
    public init(ships: [Vessel]) { self.ships = ships }
}

// MARK: - Satellites

public struct TLEGroup: Codable, Sendable, Hashable {
    /// CelesTrak group, e.g. "stations", "gps-ops", "weather", "starlink".
    public var group: String
    /// [name, line1, line2]
    public var sets: [[String]]
    public init(group: String, sets: [[String]]) { self.group = group; self.sets = sets }

    public func parsed() -> [TLE] {
        sets.compactMap { s in
            guard s.count == 3 else { return nil }
            return try? TLEParser.parse(name: s[0], line1: s[1], line2: s[2])
        }
    }
}

public struct SatelliteCatalog: Codable, Sendable {
    public var groups: [TLEGroup]
    public init(groups: [TLEGroup]) { self.groups = groups }
}

// MARK: - Earthquakes

public struct Earthquake: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var lat: Double
    public var lon: Double
    public var depth: Double?
    public var mag: Double?
    public var place: String?
    /// epoch ms
    public var time: Int64
    public var url: String?
    public var tsunami: Int?
    /// PAGER alert level: green / yellow / orange / red
    public var alert: String?

    public init(id: String, lat: Double, lon: Double, depth: Double?, mag: Double?, place: String?, time: Int64,
                url: String?, tsunami: Int?, alert: String?) {
        self.id = id; self.lat = lat; self.lon = lon; self.depth = depth; self.mag = mag; self.place = place
        self.time = time; self.url = url; self.tsunami = tsunami; self.alert = alert
    }

    public var point: GeoPoint { GeoPoint(lat: lat, lon: lon) }
    public var date: Date { Date(timeIntervalSince1970: Double(time) / 1000) }
}

public struct QuakeList: Codable, Sendable {
    public var quakes: [Earthquake]
    public init(quakes: [Earthquake]) { self.quakes = quakes }
}

// MARK: - Global incidents (GDELT)

public struct Incident: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var lat: Double
    public var lon: Double
    /// Location name as geocoded by GDELT.
    public var name: String
    public var country: String?
    /// CAMEO root code ("14" protest, "19" fight…)
    public var root: String?
    /// CAMEO QuadClass 1…4
    public var quad: Int
    public var goldstein: Double?
    public var tone: Double?
    public var articles: Int
    /// First source article (link out only — never fetched or rendered in-app).
    public var url: String
    public var date: Date

    public init(id: String, lat: Double, lon: Double, name: String, country: String?, root: String?, quad: Int,
                goldstein: Double?, tone: Double?, articles: Int, url: String, date: Date) {
        self.id = id; self.lat = lat; self.lon = lon; self.name = name; self.country = country; self.root = root
        self.quad = quad; self.goldstein = goldstein; self.tone = tone; self.articles = articles; self.url = url
        self.date = date
    }

    public var point: GeoPoint { GeoPoint(lat: lat, lon: lon) }
    /// Publisher host shown as the source line (e.g. "reuters.com").
    public var sourceHost: String? { SourceLink.host(url) }
}

public struct IncidentList: Codable, Sendable {
    public var window: String
    public var events: [Incident]
    public init(window: String, events: [Incident]) { self.window = window; self.events = events }
}

// MARK: - Live news (official broadcaster live channels: name + source + link)

public struct LiveChannel: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var city: String
    public var country: String
    public var lat: Double
    public var lon: Double
    /// Official channel page (opens in Safari/YouTube; never re-streamed).
    public var url: String
    public var language: String
    public init(id: String, name: String, city: String, country: String, lat: Double, lon: Double, url: String, language: String) {
        self.id = id; self.name = name; self.city = city; self.country = country; self.lat = lat; self.lon = lon
        self.url = url; self.language = language
    }
    public var point: GeoPoint { GeoPoint(lat: lat, lon: lon) }
}

public struct ChannelList: Codable, Sendable {
    public var channels: [LiveChannel]
    public init(channels: [LiveChannel]) { self.channels = channels }
}

// MARK: - Cameras (government / transport agencies only)

public enum CameraStreamType: String, Codable, Sendable {
    case jpg, youtube
}

public struct TrafficCamera: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var lat: Double
    public var lon: Double
    public var name: String
    public var city: String?
    public var country: String
    /// Whitelist id, e.g. "tfl", "lta-sg" (see docs/cctv-whitelist.md).
    public var source: String
    /// Agency display name, e.g. "Transport for London" (proper noun, not translated).
    public var sourceName: String?
    /// Still image (served through the Worker's /v1/cameras/frame proxy, HTTPS, cached ~60 s).
    public var image: String?
    public var stream: String?
    public var streamType: CameraStreamType
    /// Agency page for the camera, if any.
    public var page: String?

    public init(id: String, lat: Double, lon: Double, name: String, city: String?, country: String, source: String,
                sourceName: String? = nil, image: String?, stream: String?, streamType: CameraStreamType, page: String?) {
        self.id = id; self.lat = lat; self.lon = lon; self.name = name; self.city = city; self.country = country
        self.source = source; self.sourceName = sourceName; self.image = image; self.stream = stream; self.streamType = streamType; self.page = page
    }
    public var point: GeoPoint { GeoPoint(lat: lat, lon: lon) }
}

public struct CameraList: Codable, Sendable {
    public var cameras: [TrafficCamera]
    public init(cameras: [TrafficCamera]) { self.cameras = cameras }
}

// MARK: - Lines (cables, sea lanes, air lanes)

public struct LineFeature: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String?
    /// One or more polylines, each [[lon, lat], ...]
    public var lines: [[[Double]]]
    /// 0…1 relative traffic weight for lanes; nil for cables.
    public var weight: Double?
    public var color: String?
    public init(id: String, name: String?, lines: [[[Double]]], weight: Double? = nil, color: String? = nil) {
        self.id = id; self.name = name; self.lines = lines; self.weight = weight; self.color = color
    }
}

public struct LineCollection: Codable, Sendable {
    public var features: [LineFeature]
    public init(features: [LineFeature]) { self.features = features }
}

// MARK: - Source links

public enum SourceLink {
    /// Host without "www.", or nil for non-http(s) links.
    public static func host(_ s: String) -> String? {
        guard let u = URL(string: s), let scheme = u.scheme?.lowercased(), scheme == "https" || scheme == "http",
              var h = u.host?.lowercased() else { return nil }
        if h.hasPrefix("www.") { h.removeFirst(4) }
        return h
    }

    /// Only http(s) links may be opened from the app.
    public static func isSafeExternal(_ s: String) -> Bool {
        guard let u = URL(string: s), let scheme = u.scheme?.lowercased() else { return false }
        return (scheme == "https" || scheme == "http") && u.host != nil
    }
}
