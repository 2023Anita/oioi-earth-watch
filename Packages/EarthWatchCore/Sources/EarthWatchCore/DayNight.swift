// OiOi Earth Watch · day/night terminator, computed locally (no network).
// Copyright (c) 2026 Lixin Yin. MIT License.
//
// Sun position from the NOAA / Meeus low-precision solar formulae (accuracy ~0.01°),
// more than enough for a terminator line on a phone screen.

import Foundation

public enum Solar {
    /// Sub-solar point (where the sun is directly overhead) at `date`.
    public static func subsolarPoint(_ date: Date) -> GeoPoint {
        let jd = Astro.julianDate(date)
        let n = jd - 2451545.0
        let t = n / 36525.0
        let d = GeoMath.deg
        // geometric mean longitude / anomaly
        let l0 = (280.46646 + t * (36000.76983 + t * 0.0003032)).truncatingRemainder(dividingBy: 360)
        let m = 357.52911 + t * (35999.05029 - 0.0001537 * t)
        let e = 0.016708634 - t * (0.000042037 + 0.0000001267 * t)
        let c = sin(m * d) * (1.914602 - t * (0.004817 + 0.000014 * t))
            + sin(2 * m * d) * (0.019993 - 0.000101 * t) + sin(3 * m * d) * 0.000289
        let trueLong = l0 + c
        let omega = 125.04 - 1934.136 * t
        let lambda = trueLong - 0.00569 - 0.00478 * sin(omega * d)
        let eps0 = 23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60
        let eps = eps0 + 0.00256 * cos(omega * d)
        let decl = asin(sin(eps * d) * sin(lambda * d)) / d
        // equation of time (minutes)
        let y = pow(tan(eps * d / 2), 2)
        let eqt = 4 / d * (y * sin(2 * l0 * d) - 2 * e * sin(m * d) + 4 * e * y * sin(m * d) * cos(2 * l0 * d)
            - 0.5 * y * y * sin(4 * l0 * d) - 1.25 * e * e * sin(2 * m * d))
        // UTC minutes of day
        let secs = date.timeIntervalSince1970.truncatingRemainder(dividingBy: 86400)
        let utcMin = (secs < 0 ? secs + 86400 : secs) / 60
        let lon = -(utcMin + eqt - 720) / 4
        return GeoPoint(lat: decl, lon: lon)
    }

    /// Solar elevation angle (degrees) seen from `p` — positive is daytime.
    public static func elevation(at p: GeoPoint, date: Date) -> Double {
        let s = subsolarPoint(date)
        let a = GeoMath.unitVector(p), b = GeoMath.unitVector(s)
        let dot = max(-1, min(1, a.0 * b.0 + a.1 * b.1 + a.2 * b.2))
        return 90 - acos(dot) / GeoMath.deg
    }

    public static func isDaylight(at p: GeoPoint, date: Date) -> Bool { elevation(at: p, date: date) > -0.833 }
}

public enum Terminator {
    /// The terminator as a closed great circle 90° from the sub-solar point, `samples` points,
    /// starting at the westernmost meridian so a Mercator renderer can draw it without a seam.
    /// `offsetDeg` > 0 shifts the circle into the night side (−6 civil, −12 nautical, −18
    /// astronomical twilight are drawn as 6/12/18).
    public static func line(at date: Date, samples: Int = 361, offsetDeg: Double = 0) -> [GeoPoint] {
        let s = subsolar(date)
        let anti = GeoPoint(lat: -s.lat, lon: s.lon + 180)
        let radius = 90 - offsetDeg // angular distance from anti-solar point
        let distKm = radius * GeoMath.deg * GeoMath.earthRadiusKm
        var pts: [GeoPoint] = []
        pts.reserveCapacity(samples)
        for i in 0..<samples {
            let b = Double(i) * 360 / Double(samples - 1)
            pts.append(GeoMath.destination(from: anti, bearingDeg: b, distanceKm: distKm))
        }
        return pts
    }

    private static func subsolar(_ date: Date) -> GeoPoint { Solar.subsolarPoint(date) }

    /// Night polygon for a Mercator map: for each longitude, the latitude of the terminator,
    /// closed toward the dark pole. Returned as a single ring of lon/lat pairs.
    public static func nightPolygon(at date: Date, offsetDeg: Double = 0, step: Double = 2, maxLat: Double = 85) -> [GeoPoint] {
        let s = Solar.subsolarPoint(date)
        let d = GeoMath.deg
        let decl = s.lat * d
        // avoid the equinox singularity (tan(decl) → 0)
        let safeDecl = abs(decl) < 1e-4 ? (decl < 0 ? -1e-4 : 1e-4) : decl
        let off = offsetDeg * d
        var ring: [GeoPoint] = []
        var lon = -180.0
        while lon <= 180 + 1e-9 {
            let h = (lon - s.lon) * d // hour angle
            // points where solar elevation == -offset: sin(-off) = sin φ sin δ + cos φ cos δ cos h
            // solved for φ via the standard terminator form when off == 0, iterative otherwise.
            var lat: Double
            if off == 0 {
                lat = atan(-cos(h) / tan(safeDecl)) / d
            } else {
                lat = solveLat(h: h, decl: safeDecl, target: -off)
            }
            ring.append(GeoPoint(lat: max(-maxLat, min(maxLat, lat)), lon: min(lon, 179.999999)))
            lon += step
        }
        // night is the hemisphere opposite to the sun's declination
        let pole = decl > 0 ? -maxLat : maxLat
        ring.append(GeoPoint(lat: pole, lon: 179.999999))
        ring.append(GeoPoint(lat: pole, lon: -180))
        ring.append(ring[0])
        return ring
    }

    static func solveLat(h: Double, decl: Double, target: Double) -> Double {
        // f(φ) = sin φ sin δ + cos φ cos δ cos h − sin(target); bisection over [-90°, 90°]
        let st = sin(target)
        func f(_ p: Double) -> Double { sin(p) * sin(decl) + cos(p) * cos(decl) * cos(h) - st }
        var lo = -Double.pi / 2, hi = Double.pi / 2
        var flo = f(lo)
        if flo * f(hi) > 0 { return (decl > 0 ? -90.0 : 90.0) }
        for _ in 0..<60 {
            let mid = (lo + hi) / 2
            let fm = f(mid)
            if (fm < 0) == (flo < 0) { lo = mid; flo = fm } else { hi = mid }
        }
        return (lo + hi) / 2 / GeoMath.deg
    }
}
