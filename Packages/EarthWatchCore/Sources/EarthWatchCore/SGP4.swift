// OiOi Earth Watch · TLE parsing + SGP4 orbit propagation (on-device, no network per frame).
// Copyright (c) 2026 Lixin Yin. MIT License.
//
// Near-earth SGP4 follows the published reference algorithm (Hoots & Roehrich, Spacetrack
// Report #3, as revised by Vallado, Crawford, Hujsak & Kelso, "Revisiting Spacetrack Report #3",
// AIAA 2006-6753), WGS-72 constants, "improved" operation mode.
//
// Deep-space objects (period >= 225 min: GPS, geostationary weather satellites) use a
// secular-J2 Keplerian propagator instead of full SDP4. Over the few days a TLE is used for,
// that stays within tens of km — invisible at the zoom levels where those orbits are drawn.
// The app labels positions as "computed from CelesTrak elements", never as observed.

import Foundation

public struct TLE: Hashable, Sendable, Codable {
    public let name: String
    public let line1: String
    public let line2: String
    public let noradId: Int
    public let intlDesignator: String
    /// Epoch as Julian date (UTC).
    public let epochJD: Double
    public let bstar: Double
    public let inclinationDeg: Double
    public let raanDeg: Double
    public let eccentricity: Double
    public let argPerigeeDeg: Double
    public let meanAnomalyDeg: Double
    /// Mean motion, revolutions per day (Kozai).
    public let meanMotion: Double

    public var epochDate: Date { Date(timeIntervalSince1970: (epochJD - 2440587.5) * 86400) }
    public var periodMinutes: Double { 1440 / meanMotion }
}

public enum TLEError: Error, Equatable {
    case malformed(String)
}

public enum TLEParser {
    /// Parses 2- or 3-line element sets. Lines that do not form a valid set are skipped.
    public static func parseMany(_ text: String) -> [TLE] {
        let lines = text.split(whereSeparator: \.isNewline).map { String($0).trimmingCharacters(in: .whitespaces) }
        var out: [TLE] = []
        var i = 0
        while i < lines.count {
            if lines[i].hasPrefix("1 "), i + 1 < lines.count, lines[i + 1].hasPrefix("2 ") {
                if let t = try? parse(name: nil, line1: lines[i], line2: lines[i + 1]) { out.append(t) }
                i += 2
            } else if i + 2 < lines.count, lines[i + 1].hasPrefix("1 "), lines[i + 2].hasPrefix("2 ") {
                if let t = try? parse(name: lines[i], line1: lines[i + 1], line2: lines[i + 2]) { out.append(t) }
                i += 3
            } else {
                i += 1
            }
        }
        return out
    }

    public static func parse(name: String?, line1: String, line2: String) throws -> TLE {
        let l1 = Array(line1), l2 = Array(line2)
        guard l1.count >= 63, l2.count >= 63 else { throw TLEError.malformed("short line") }
        func f(_ a: [Character], _ r: ClosedRange<Int>) -> String {
            String(a[r.lowerBound...min(r.upperBound, a.count - 1)]).trimmingCharacters(in: .whitespaces)
        }
        guard let norad = Int(f(l1, 2...6)),
              let epochYY = Int(f(l1, 18...19)),
              let epochDay = Double(f(l1, 20...31)),
              let inc = Double(f(l2, 8...15)),
              let raan = Double(f(l2, 17...24)),
              let eccDigits = Double("0." + f(l2, 26...32)),
              let argp = Double(f(l2, 34...41)),
              let ma = Double(f(l2, 43...50)),
              let mm = Double(f(l2, 52...62))
        else { throw TLEError.malformed("field") }
        let bstar = parseExpField(f(l1, 53...60))
        let year = epochYY < 57 ? 2000 + epochYY : 1900 + epochYY
        let jd = Astro.julianDate(year: year, month: 1, day: 1, hour: 0, minute: 0, second: 0) + epochDay - 1
        let cleanName = (name ?? "NORAD \(norad)").replacingOccurrences(of: "^0 ", with: "", options: .regularExpression)
        return TLE(name: cleanName, line1: line1, line2: line2, noradId: norad,
                   intlDesignator: f(l1, 9...16), epochJD: jd, bstar: bstar,
                   inclinationDeg: inc, raanDeg: raan, eccentricity: eccDigits,
                   argPerigeeDeg: argp, meanAnomalyDeg: ma, meanMotion: mm)
    }

    /// "28098-4" → 0.28098e-4 ; " 00000+0" → 0
    static func parseExpField(_ s: String) -> Double {
        let t = s.replacingOccurrences(of: " ", with: "")
        guard !t.isEmpty else { return 0 }
        var sign = 1.0
        var body = Substring(t)
        if body.first == "-" { sign = -1; body = body.dropFirst() } else if body.first == "+" { body = body.dropFirst() }
        guard let expIdx = body.lastIndex(where: { $0 == "-" || $0 == "+" }), expIdx != body.startIndex else {
            return sign * (Double("0." + body) ?? 0)
        }
        let mant = Double("0." + body[..<expIdx]) ?? 0
        let ex = Double(body[expIdx...]) ?? 0
        return sign * mant * pow(10, ex)
    }
}

/// Position/velocity in the TEME frame, km and km/s.
public struct StateVector: Sendable, Equatable {
    public var r: SIMD3<Double>
    public var v: SIMD3<Double>
}

public enum SGP4Error: Error, Equatable {
    case decayed
    case invalidElements
}

/// A satellite ready to propagate. Initialisation work is done once; `propagate` is cheap
/// (~1 µs), so the map can re-compute thousands of satellites every animation frame.
public struct SGP4Propagator: Sendable {
    // WGS-72
    static let mu = 398600.8
    static let re = 6378.135
    static let xke = 60.0 / sqrt(re * re * re / mu)
    static let j2 = 0.001082616
    static let j3 = -0.00000253881
    static let j4 = -0.00000165597
    static let j3oj2 = j3 / j2
    static let x2o3 = 2.0 / 3.0
    static let twoPi = 2 * Double.pi

    public let tle: TLE
    public let isDeepSpace: Bool

    // elements (radians, rad/min)
    let ecco, inclo, nodeo, argpo, mo, bstar: Double
    let no: Double // un-Kozai'd mean motion
    let ao: Double
    // derived
    var isimp = false
    var con41 = 0.0, x1mth2 = 0.0, x7thm1 = 0.0
    var cc1 = 0.0, cc4 = 0.0, cc5 = 0.0, d2 = 0.0, d3 = 0.0, d4 = 0.0
    var delmo = 0.0, eta = 0.0, argpdot = 0.0, omgcof = 0.0, sinmao = 0.0
    var t2cof = 0.0, t3cof = 0.0, t4cof = 0.0, t5cof = 0.0
    var xlcof = 0.0, aycof = 0.0, xmcof = 0.0, mdot = 0.0, nodecf = 0.0, nodedot = 0.0
    var sinio = 0.0, cosio = 0.0

    public init(_ tle: TLE) throws {
        self.tle = tle
        let d = Double.pi / 180
        ecco = tle.eccentricity
        inclo = tle.inclinationDeg * d
        nodeo = tle.raanDeg * d
        argpo = tle.argPerigeeDeg * d
        mo = tle.meanAnomalyDeg * d
        bstar = tle.bstar
        let noKozai = tle.meanMotion * Self.twoPi / 1440.0
        guard noKozai > 0, ecco >= 0, ecco < 1 else { throw SGP4Error.invalidElements }

        // --- initl ---
        let eccsq = ecco * ecco
        let omeosq = 1 - eccsq
        let rteosq = sqrt(omeosq)
        cosio = cos(inclo)
        let cosio2 = cosio * cosio
        let ak = pow(Self.xke / noKozai, Self.x2o3)
        let d1 = 0.75 * Self.j2 * (3 * cosio2 - 1) / (rteosq * omeosq)
        var del = d1 / (ak * ak)
        let adel = ak * (1 - del * del - del * (1.0 / 3.0 + 134 * del * del / 81))
        del = d1 / (adel * adel)
        no = noKozai / (1 + del)
        ao = pow(Self.xke / no, Self.x2o3)
        sinio = sin(inclo)
        let po = ao * omeosq
        let con42 = 1 - 5 * cosio2
        con41 = -con42 - cosio2 - cosio2
        let posq = po * po
        let rp = ao * (1 - ecco)
        isDeepSpace = (Self.twoPi / no) >= 225.0

        // --- sgp4init (near-earth part; also gives J2 secular rates for the deep-space fallback) ---
        let ss = 78.0 / Self.re + 1
        let qzms2t = pow((120.0 - 78.0) / Self.re, 4)
        isimp = rp < (220.0 / Self.re + 1)
        var sfour = ss
        var qzms24 = qzms2t
        let perige = (rp - 1) * Self.re
        if perige < 156 {
            sfour = perige - 78
            if perige < 98 { sfour = 20 }
            qzms24 = pow((120 - sfour) / Self.re, 4)
            sfour = sfour / Self.re + 1
        }
        let pinvsq = 1 / posq
        let tsi = 1 / (ao - sfour)
        eta = ao * ecco * tsi
        let etasq = eta * eta
        let eeta = ecco * eta
        let psisq = abs(1 - etasq)
        let coef = qzms24 * pow(tsi, 4)
        let coef1 = coef / pow(psisq, 3.5)
        let cc2 = coef1 * no * (ao * (1 + 1.5 * etasq + eeta * (4 + etasq))
            + 0.375 * Self.j2 * tsi / psisq * con41 * (8 + 3 * etasq * (8 + etasq)))
        cc1 = bstar * cc2
        var cc3 = 0.0
        if ecco > 1e-4 { cc3 = -2 * coef * tsi * Self.j3oj2 * no * sinio / ecco }
        x1mth2 = 1 - cosio2
        cc4 = 2 * no * coef1 * ao * omeosq * (eta * (2 + 0.5 * etasq) + ecco * (0.5 + 2 * etasq)
            - Self.j2 * tsi / (ao * psisq) * (-3 * con41 * (1 - 2 * eeta + etasq * (1.5 - 0.5 * eeta))
            + 0.75 * x1mth2 * (2 * etasq - eeta * (1 + etasq)) * cos(2 * argpo)))
        cc5 = 2 * coef1 * ao * omeosq * (1 + 2.75 * (etasq + eeta) + eeta * etasq)
        let cosio4 = cosio2 * cosio2
        let temp1 = 1.5 * Self.j2 * pinvsq * no
        let temp2 = 0.5 * temp1 * Self.j2 * pinvsq
        let temp3 = -0.46875 * Self.j4 * pinvsq * pinvsq * no
        mdot = no + 0.5 * temp1 * rteosq * con41 + 0.0625 * temp2 * rteosq * (13 - 78 * cosio2 + 137 * cosio4)
        argpdot = -0.5 * temp1 * con42 + 0.0625 * temp2 * (7 - 114 * cosio2 + 395 * cosio4)
            + temp3 * (3 - 36 * cosio2 + 49 * cosio4)
        let xhdot1 = -temp1 * cosio
        nodedot = xhdot1 + (0.5 * temp2 * (4 - 19 * cosio2) + 2 * temp3 * (3 - 7 * cosio2)) * cosio
        omgcof = bstar * cc3 * cos(argpo)
        if ecco > 1e-4 { xmcof = -Self.x2o3 * coef * bstar / eeta }
        nodecf = 3.5 * omeosq * xhdot1 * cc1
        t2cof = 1.5 * cc1
        if abs(cosio + 1) > 1.5e-12 {
            xlcof = -0.25 * Self.j3oj2 * sinio * (3 + 5 * cosio) / (1 + cosio)
        } else {
            xlcof = -0.25 * Self.j3oj2 * sinio * (3 + 5 * cosio) / 1.5e-12
        }
        aycof = -0.5 * Self.j3oj2 * sinio
        delmo = pow(1 + eta * cos(mo), 3)
        sinmao = sin(mo)
        x7thm1 = 7 * cosio2 - 1
        if !isimp {
            let cc1sq = cc1 * cc1
            d2 = 4 * ao * tsi * cc1sq
            let temp = d2 * tsi * cc1 / 3
            d3 = (17 * ao + sfour) * temp
            d4 = 0.5 * temp * ao * tsi * (221 * ao + 31 * sfour) * cc1
            t3cof = d2 + 2 * cc1sq
            t4cof = 0.25 * (3 * d3 + cc1 * (12 * d2 + 10 * cc1sq))
            t5cof = 0.2 * (3 * d4 + 12 * cc1 * d3 + 6 * d2 * d2 + 15 * cc1sq * (2 * d2 + cc1sq))
        }
    }

    /// Minutes since the element-set epoch for a given date.
    public func minutesSinceEpoch(_ date: Date) -> Double {
        (Astro.julianDate(date) - tle.epochJD) * 1440
    }

    public func propagate(minutes t: Double) throws -> StateVector {
        isDeepSpace ? try keplerJ2(t) : try sgp4(t)
    }

    public func propagate(at date: Date) throws -> StateVector {
        try propagate(minutes: minutesSinceEpoch(date))
    }

    /// Sub-satellite point and altitude.
    public func geodetic(at date: Date) throws -> (point: GeoPoint, altitudeKm: Double) {
        let sv = try propagate(at: date)
        return Astro.temeToGeodetic(sv.r, gmst: Astro.gmst(Astro.julianDate(date)))
    }

    // MARK: near-earth SGP4

    private func sgp4(_ t: Double) throws -> StateVector {
        let tp = Self.twoPi
        let xmdf = mo + mdot * t
        let argpdf = argpo + argpdot * t
        let nodedf = nodeo + nodedot * t
        var argpm = argpdf
        var mm = xmdf
        let t2 = t * t
        var nodem = nodedf + nodecf * t2
        var tempa = 1 - cc1 * t
        var tempe = bstar * cc4 * t
        var templ = t2cof * t2
        if !isimp {
            let delomg = omgcof * t
            let delmtemp = 1 + eta * cos(xmdf)
            let delm = xmcof * (delmtemp * delmtemp * delmtemp - delmo)
            let temp = delomg + delm
            mm = xmdf + temp
            argpm = argpdf - temp
            let t3 = t2 * t, t4 = t3 * t
            tempa = tempa - d2 * t2 - d3 * t3 - d4 * t4
            tempe = tempe + bstar * cc5 * (sin(mm) - sinmao)
            templ = templ + t3cof * t3 + t4 * (t4cof + t * t5cof)
        }
        var em = ecco
        let am = pow(Self.xke / no, Self.x2o3) * tempa * tempa
        let nm = Self.xke / pow(am, 1.5)
        em = em - tempe
        guard em < 1, em >= -0.001, am >= 0.95 else { throw SGP4Error.decayed }
        if em < 1e-6 { em = 1e-6 }
        mm = mm + no * templ
        var xlm = mm + argpm + nodem
        nodem = nodem.truncatingRemainder(dividingBy: tp)
        argpm = argpm.truncatingRemainder(dividingBy: tp)
        xlm = xlm.truncatingRemainder(dividingBy: tp)
        mm = (xlm - argpm - nodem).truncatingRemainder(dividingBy: tp)
        return try finish(am: am, nm: nm, ep: em, xincp: inclo, argpp: argpm, nodep: nodem, mp: mm,
                          con41: con41, x1mth2: x1mth2, x7thm1: x7thm1, sinip: sinio, cosip: cosio)
    }

    // MARK: deep-space fallback (secular J2 + Kepler)

    private func keplerJ2(_ t: Double) throws -> StateVector {
        let tp = Self.twoPi
        let mm = (mo + mdot * t).truncatingRemainder(dividingBy: tp)
        let argp = (argpo + argpdot * t).truncatingRemainder(dividingBy: tp)
        let node = (nodeo + nodedot * t).truncatingRemainder(dividingBy: tp)
        let a = ao * Self.re // km
        var e0 = mm
        for _ in 0..<12 {
            let f = e0 - ecco * sin(e0) - mm
            let step = f / (1 - ecco * cos(e0))
            e0 -= step
            if abs(step) < 1e-12 { break }
        }
        let cosE = cos(e0), sinE = sin(e0)
        let px = a * (cosE - ecco)
        let py = a * sqrt(1 - ecco * ecco) * sinE
        let rmag = a * (1 - ecco * cosE)
        let nrad = sqrt(Self.mu / (a * a * a)) // rad/s
        let vx = -a * nrad * sinE * a / rmag
        let vy = a * nrad * sqrt(1 - ecco * ecco) * cosE * a / rmag
        let r = Self.perifocalToInertial(px, py, argp: argp, incl: inclo, node: node)
        let v = Self.perifocalToInertial(vx, vy, argp: argp, incl: inclo, node: node)
        return StateVector(r: r, v: v)
    }

    static func perifocalToInertial(_ x: Double, _ y: Double, argp: Double, incl: Double, node: Double) -> SIMD3<Double> {
        let cw = cos(argp), sw = sin(argp), ci = cos(incl), si = sin(incl), co = cos(node), so = sin(node)
        let xx = (co * cw - so * sw * ci) * x + (-co * sw - so * cw * ci) * y
        let yy = (so * cw + co * sw * ci) * x + (-so * sw + co * cw * ci) * y
        let zz = (sw * si) * x + (cw * si) * y
        return SIMD3(xx, yy, zz)
    }

    // MARK: shared short-period / orientation step

    private func finish(am: Double, nm: Double, ep: Double, xincp: Double, argpp: Double, nodep: Double, mp: Double,
                        con41: Double, x1mth2: Double, x7thm1: Double, sinip: Double, cosip: Double) throws -> StateVector {
        let tp = Self.twoPi
        let axnl = ep * cos(argpp)
        var temp = 1 / (am * (1 - ep * ep))
        let aynl = ep * sin(argpp) + temp * aycof
        let xl = mp + argpp + nodep + temp * xlcof * axnl
        let u = (xl - nodep).truncatingRemainder(dividingBy: tp)
        var eo1 = u
        var tem5 = 9999.9
        var ktr = 1
        var sineo1 = 0.0, coseo1 = 0.0
        while abs(tem5) >= 1e-12 && ktr <= 10 {
            sineo1 = sin(eo1)
            coseo1 = cos(eo1)
            tem5 = 1 - coseo1 * axnl - sineo1 * aynl
            tem5 = (u - aynl * coseo1 + axnl * sineo1 - eo1) / tem5
            if abs(tem5) >= 0.95 { tem5 = tem5 > 0 ? 0.95 : -0.95 }
            eo1 += tem5
            ktr += 1
        }
        let ecose = axnl * coseo1 + aynl * sineo1
        let esine = axnl * sineo1 - aynl * coseo1
        let el2 = axnl * axnl + aynl * aynl
        let pl = am * (1 - el2)
        guard pl >= 0 else { throw SGP4Error.decayed }
        let rl = am * (1 - ecose)
        let rdotl = sqrt(am) * esine / rl
        let rvdotl = sqrt(pl) / rl
        let betal = sqrt(1 - el2)
        temp = esine / (1 + betal)
        let sinu = am / rl * (sineo1 - aynl - axnl * temp)
        let cosu = am / rl * (coseo1 - axnl + aynl * temp)
        var su = atan2(sinu, cosu)
        let sin2u = (cosu + cosu) * sinu
        let cos2u = 1 - 2 * sinu * sinu
        temp = 1 / pl
        let temp1 = 0.5 * Self.j2 * temp
        let temp2 = temp1 * temp
        let mrt = rl * (1 - 1.5 * temp2 * betal * con41) + 0.5 * temp1 * x1mth2 * cos2u
        su = su - 0.25 * temp2 * x7thm1 * sin2u
        let xnode = nodep + 1.5 * temp2 * cosip * sin2u
        let xinc = xincp + 1.5 * temp2 * cosip * sinip * cos2u
        let mvt = rdotl - nm * temp1 * x1mth2 * sin2u / Self.xke
        let rvdot = rvdotl + nm * temp1 * (x1mth2 * cos2u + 1.5 * con41) / Self.xke
        let sinsu = sin(su), cossu = cos(su), snod = sin(xnode), cnod = cos(xnode)
        let sini = sin(xinc), cosi = cos(xinc)
        let xmx = -snod * cosi, xmy = cnod * cosi
        let ux = xmx * sinsu + cnod * cossu
        let uy = xmy * sinsu + snod * cossu
        let uz = sini * sinsu
        let vx = xmx * cossu - cnod * sinsu
        let vy = xmy * cossu - snod * sinsu
        let vz = sini * cossu
        guard mrt >= 1 else { throw SGP4Error.decayed }
        let vkmpersec = Self.re * Self.xke / 60
        let r = SIMD3(mrt * ux, mrt * uy, mrt * uz) * Self.re
        let v = SIMD3(mvt * ux + rvdot * vx, mvt * uy + rvdot * vy, mvt * uz + rvdot * vz) * vkmpersec
        return StateVector(r: r, v: v)
    }
}

/// Astronomical time and frame helpers.
public enum Astro {
    public static func julianDate(_ date: Date) -> Double {
        date.timeIntervalSince1970 / 86400 + 2440587.5
    }

    public static func julianDate(year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Double) -> Double {
        let y = Double(year), m = Double(month), d = Double(day)
        let jd = 367 * y - floor(7 * (y + floor((m + 9) / 12)) * 0.25) + floor(275 * m / 9) + d + 1721013.5
        return jd + ((second / 60 + Double(minute)) / 60 + Double(hour)) / 24
    }

    /// Greenwich mean sidereal time, radians (IAU-82, as used with SGP4).
    public static func gmst(_ jdut1: Double) -> Double {
        let tut1 = (jdut1 - 2451545.0) / 36525.0
        var temp = -6.2e-6 * tut1 * tut1 * tut1 + 0.093104 * tut1 * tut1
            + (876600.0 * 3600 + 8640184.812866) * tut1 + 67310.54841
        temp = (temp * GeoMath.deg / 240.0).truncatingRemainder(dividingBy: 2 * .pi)
        if temp < 0 { temp += 2 * .pi }
        return temp
    }

    /// TEME position (km) → WGS-84 geodetic point + altitude (km). Polar motion ignored.
    public static func temeToGeodetic(_ r: SIMD3<Double>, gmst: Double) -> (point: GeoPoint, altitudeKm: Double) {
        let c = cos(gmst), s = sin(gmst)
        let x = c * r.x + s * r.y
        let y = -s * r.x + c * r.y
        let z = r.z
        let a = 6378.137, f = 1 / 298.257223563
        let e2 = f * (2 - f)
        let p = sqrt(x * x + y * y)
        var lat = atan2(z, p * (1 - e2))
        var h = 0.0
        for _ in 0..<5 {
            let sl = sin(lat)
            let n = a / sqrt(1 - e2 * sl * sl)
            h = p / cos(lat) - n
            lat = atan2(z, p * (1 - e2 * n / (n + h)))
        }
        let lon = atan2(y, x)
        return (GeoPoint(lat: lat / GeoMath.deg, lon: lon / GeoMath.deg), h)
    }
}
