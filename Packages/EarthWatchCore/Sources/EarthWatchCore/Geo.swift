// OiOi Earth Watch · geodesy helpers shared by every layer.
// Copyright (c) 2026 Lixin Yin. MIT License.

import Foundation

/// A geographic coordinate in degrees. Longitude is kept in [-180, 180).
public struct GeoPoint: Hashable, Codable, Sendable {
    public var lat: Double
    public var lon: Double

    public init(lat: Double, lon: Double) {
        self.lat = lat
        self.lon = GeoMath.wrapLon(lon)
    }

    public var isValid: Bool {
        lat.isFinite && lon.isFinite && abs(lat) <= 90 && abs(lon) <= 180 && !(lat == 0 && lon == 0)
    }
}

public enum GeoMath {
    public static let earthRadiusKm = 6371.0088
    public static let deg = Double.pi / 180
    public static let knotsToKmh = 1.852

    /// Wraps any longitude into [-180, 180).
    @inlinable
    public static func wrapLon(_ lon: Double) -> Double {
        guard lon.isFinite else { return lon }
        var x = (lon + 180).truncatingRemainder(dividingBy: 360)
        if x < 0 { x += 360 }
        return x - 180
    }

    /// Signed shortest difference b - a in degrees of longitude, in (-180, 180].
    @inlinable
    public static func lonDelta(_ a: Double, _ b: Double) -> Double {
        var d = (b - a).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d <= -180 { d += 360 }
        return d
    }

    /// Great-circle distance in km (haversine).
    public static func distanceKm(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let p1 = a.lat * deg, p2 = b.lat * deg
        let dp = (b.lat - a.lat) * deg
        let dl = lonDelta(a.lon, b.lon) * deg
        let h = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * earthRadiusKm * asin(min(1, sqrt(h)))
    }

    /// Initial bearing a → b in degrees [0, 360).
    public static func bearing(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let p1 = a.lat * deg, p2 = b.lat * deg
        let dl = lonDelta(a.lon, b.lon) * deg
        let y = sin(dl) * cos(p2)
        let x = cos(p1) * sin(p2) - sin(p1) * cos(p2) * cos(dl)
        let t = atan2(y, x) / deg
        return (t + 360).truncatingRemainder(dividingBy: 360)
    }

    /// Destination after travelling `distanceKm` on initial bearing `bearingDeg` (great circle).
    public static func destination(from p: GeoPoint, bearingDeg: Double, distanceKm: Double) -> GeoPoint {
        guard distanceKm != 0 else { return p }
        let d = distanceKm / earthRadiusKm
        let b = bearingDeg * deg
        let p1 = p.lat * deg, l1 = p.lon * deg
        let p2 = asin(sin(p1) * cos(d) + cos(p1) * sin(d) * cos(b))
        let l2 = l1 + atan2(sin(b) * sin(d) * cos(p1), cos(d) - sin(p1) * sin(p2))
        return GeoPoint(lat: p2 / deg, lon: l2 / deg)
    }

    /// Spherical linear interpolation between two points (t in 0…1). Falls back to the
    /// start point for coincident inputs.
    public static func slerp(_ a: GeoPoint, _ b: GeoPoint, _ t: Double) -> GeoPoint {
        let va = unitVector(a), vb = unitVector(b)
        let dot = max(-1, min(1, va.0 * vb.0 + va.1 * vb.1 + va.2 * vb.2))
        let omega = acos(dot)
        if omega < 1e-12 { return a }
        let s = sin(omega)
        let k1 = sin((1 - t) * omega) / s, k2 = sin(t * omega) / s
        let v = (k1 * va.0 + k2 * vb.0, k1 * va.1 + k2 * vb.1, k1 * va.2 + k2 * vb.2)
        return fromUnitVector(v)
    }

    public static func unitVector(_ p: GeoPoint) -> (Double, Double, Double) {
        let la = p.lat * deg, lo = p.lon * deg
        return (cos(la) * cos(lo), cos(la) * sin(lo), sin(la))
    }

    public static func fromUnitVector(_ v: (Double, Double, Double)) -> GeoPoint {
        let n = sqrt(v.0 * v.0 + v.1 * v.1 + v.2 * v.2)
        guard n > 0 else { return GeoPoint(lat: 0, lon: 0) }
        return GeoPoint(lat: asin(v.2 / n) / deg, lon: atan2(v.1, v.0) / deg)
    }
}

/// A lon/lat bounding box that may cross the antimeridian (west > east).
public struct GeoBounds: Hashable, Codable, Sendable {
    public var south: Double
    public var west: Double
    public var north: Double
    public var east: Double

    public init(south: Double, west: Double, north: Double, east: Double) {
        self.south = min(south, north)
        self.north = max(south, north)
        self.west = GeoMath.wrapLon(west)
        self.east = east >= 180 ? 180 : GeoMath.wrapLon(east)
        if east - west >= 360 { self.west = -180; self.east = 180 }
    }

    public static let world = GeoBounds(south: -90, west: -180, north: 90, east: 180)

    public var crossesAntimeridian: Bool { west > east }

    public func contains(_ p: GeoPoint) -> Bool {
        guard p.lat >= south, p.lat <= north else { return false }
        if crossesAntimeridian { return p.lon >= west || p.lon <= east }
        return p.lon >= west && p.lon <= east
    }

    /// Grows the box by a fraction of its size on every side (used to prefetch just
    /// outside the viewport so panning never reveals an empty strip).
    public func padded(by fraction: Double) -> GeoBounds {
        let h = (north - south) * fraction
        let width = crossesAntimeridian ? (180 - west) + (east + 180) : east - west
        let w = width * fraction
        if width + 2 * w >= 360 { return GeoBounds(south: max(-90, south - h), west: -180, north: min(90, north + h), east: 180) }
        return GeoBounds(south: max(-90, south - h), west: west - w, north: min(90, north + h), east: east + w)
    }

    public var center: GeoPoint {
        let width = crossesAntimeridian ? (180 - west) + (east + 180) : east - west
        return GeoPoint(lat: (south + north) / 2, lon: west + width / 2)
    }
}
