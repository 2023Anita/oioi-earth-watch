// OiOi Earth Watch · frame-to-frame motion for ships and aircraft.
// Copyright (c) 2026 Lixin Yin. MIT License.
//
// Reports arrive every few seconds to minutes; the screen redraws up to 120 times a second.
// Between reports we dead-reckon along course-over-ground at speed-over-ground, and when a
// new report lands we blend from where the marker *is drawn* to the new path instead of
// jumping — so nothing ever teleports, and a wrong extrapolation is corrected smoothly.

import Foundation

/// One position report.
public struct MotionFix: Hashable, Sendable, Codable {
    public var point: GeoPoint
    /// Speed over ground, knots.
    public var speedKn: Double
    /// Course over ground, degrees true; nil when unknown (AIS 360 / 511).
    public var courseDeg: Double?
    /// Heading, degrees true; nil when unknown.
    public var headingDeg: Double?
    public var time: Date

    public init(point: GeoPoint, speedKn: Double, courseDeg: Double?, headingDeg: Double? = nil, time: Date) {
        self.point = point
        self.speedKn = speedKn.isFinite ? max(0, speedKn) : 0
        self.courseDeg = courseDeg.flatMap { ($0 >= 0 && $0 < 360) ? $0 : nil }
        self.headingDeg = headingDeg.flatMap { ($0 >= 0 && $0 < 360) ? $0 : nil }
        self.time = time
    }

    /// AIS considers < 0.5 kn as not under way.
    public var isMoving: Bool { speedKn >= 0.5 && courseDeg != nil }

    /// Best available direction for drawing the glyph.
    public var displayHeading: Double? { headingDeg ?? courseDeg }
}

public struct MotionPolicy: Sendable, Equatable {
    /// Never extrapolate further than this past the last report (stale data should stop, not drift).
    public var maxExtrapolation: TimeInterval
    /// How long a correction blend takes after a new report.
    public var blendDuration: TimeInterval
    /// Corrections larger than this (km) snap instead of gliding (e.g. a vessel re-appearing far away).
    public var snapDistanceKm: Double

    public init(maxExtrapolation: TimeInterval, blendDuration: TimeInterval, snapDistanceKm: Double) {
        self.maxExtrapolation = maxExtrapolation
        self.blendDuration = blendDuration
        self.snapDistanceKm = snapDistanceKm
    }

    public static let ship = MotionPolicy(maxExtrapolation: 15 * 60, blendDuration: 1.2, snapDistanceKm: 25)
    public static let aircraft = MotionPolicy(maxExtrapolation: 90, blendDuration: 0.8, snapDistanceKm: 60)
    /// Reduce Motion: no gliding, no extrapolation — markers sit exactly on reported positions.
    public static let still = MotionPolicy(maxExtrapolation: 0, blendDuration: 0, snapDistanceKm: 0)
}

public enum DeadReckoning {
    /// Position of `fix` advanced to `date` along its course (great circle), clamped to the policy horizon.
    public static func position(of fix: MotionFix, at date: Date, policy: MotionPolicy) -> GeoPoint {
        guard fix.isMoving, let course = fix.courseDeg else { return fix.point }
        let dt = min(max(0, date.timeIntervalSince(fix.time)), policy.maxExtrapolation)
        guard dt > 0 else { return fix.point }
        let km = fix.speedKn * GeoMath.knotsToKmh * dt / 3600
        return GeoMath.destination(from: fix.point, bearingDeg: course, distanceKm: km)
    }
}

/// Smooth step with zero velocity at both ends — feels like a light spring, never overshoots.
@inlinable
public func easeInOut(_ x: Double) -> Double {
    let t = max(0, min(1, x))
    return t * t * t * (t * (t * 6 - 15) + 10)
}

/// Shortest-path angle interpolation in degrees.
@inlinable
public func lerpAngle(_ a: Double, _ b: Double, _ t: Double) -> Double {
    var d = (b - a).truncatingRemainder(dividingBy: 360)
    if d > 180 { d -= 360 }
    if d < -180 { d += 360 }
    var r = (a + d * t).truncatingRemainder(dividingBy: 360)
    if r < 0 { r += 360 }
    return r
}

/// Motion state for one tracked object.
public struct TrackedMotion: Sendable {
    public private(set) var fix: MotionFix
    private var previous: MotionFix?
    private var blendStart: Date?
    public let policy: MotionPolicy

    public init(fix: MotionFix, policy: MotionPolicy) {
        self.fix = fix
        self.policy = policy
    }

    /// Feeds a new report received at `now`. Older/duplicate reports are ignored.
    public mutating func update(_ newFix: MotionFix, now: Date) {
        guard newFix.time > fix.time else { return }
        let drawn = position(at: now)
        let target = DeadReckoning.position(of: newFix, at: now, policy: policy)
        if policy.blendDuration <= 0 || GeoMath.distanceKm(drawn, target) > policy.snapDistanceKm {
            previous = nil
            blendStart = nil
        } else {
            // Freeze the old path at what is on screen so the blend starts exactly there.
            previous = MotionFix(point: drawn, speedKn: 0, courseDeg: nil, headingDeg: displayHeading(at: now), time: now)
            blendStart = now
        }
        fix = newFix
    }

    public func blendProgress(at date: Date) -> Double {
        guard let start = blendStart, policy.blendDuration > 0 else { return 1 }
        return easeInOut(date.timeIntervalSince(start) / policy.blendDuration)
    }

    public func position(at date: Date) -> GeoPoint {
        let current = DeadReckoning.position(of: fix, at: date, policy: policy)
        guard let prev = previous else { return current }
        let k = blendProgress(at: date)
        if k >= 1 { return current }
        return GeoMath.slerp(prev.point, current, k)
    }

    public func displayHeading(at date: Date) -> Double? {
        guard let h = fix.displayHeading else { return previous?.headingDeg }
        guard let prev = previous?.headingDeg else { return h }
        return lerpAngle(prev, h, blendProgress(at: date))
    }

    /// True while a correction glide is still running — the renderer keeps the display link at
    /// full rate only while something is actually moving on screen.
    public func isAnimating(at date: Date) -> Bool {
        if blendProgress(at: date) < 1 { return true }
        return fix.isMoving && date.timeIntervalSince(fix.time) < policy.maxExtrapolation
    }
}

/// Linear interpolation along a time-stamped track (e.g. a vessel's recent real reports).
public enum TrackInterpolation {
    public struct Sample: Hashable, Sendable, Codable {
        public var time: Date
        public var point: GeoPoint
        public init(time: Date, point: GeoPoint) { self.time = time; self.point = point }
    }

    /// Position at `date`; clamps to the ends. Samples must be sorted by time.
    public static func position(in samples: [Sample], at date: Date) -> GeoPoint? {
        guard let first = samples.first, let last = samples.last else { return nil }
        if date <= first.time { return first.point }
        if date >= last.time { return last.point }
        var lo = 0, hi = samples.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if samples[mid].time <= date { lo = mid } else { hi = mid }
        }
        let a = samples[lo], b = samples[hi]
        let span = b.time.timeIntervalSince(a.time)
        let t = span > 0 ? date.timeIntervalSince(a.time) / span : 0
        return GeoMath.slerp(a.point, b.point, t)
    }
}
