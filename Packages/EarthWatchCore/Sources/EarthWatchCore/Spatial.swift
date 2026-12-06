// OiOi Earth Watch · spatial indexing: viewport culling, incremental diffs, clustering.
// Copyright (c) 2026 Lixin Yin. MIT License.
//
// MapLibre clusters point sources on the GPU for drawing. This file covers the CPU side:
//  * which objects are worth interpolating this frame (only those inside the padded viewport),
//  * what changed between two snapshots (so only changed features are re-uploaded),
//  * screen-space clustering for list views and for VoiceOver summaries of dense areas.

import Foundation

/// Uniform lon/lat grid index. Insert is O(1); a viewport query touches only overlapping cells.
public struct GridIndex<ID: Hashable & Sendable>: Sendable {
    public let cellDeg: Double
    private var cells: [Int: [ID]] = [:]
    private var points: [ID: GeoPoint] = [:]
    private let cols: Int
    private let rows: Int

    public init(cellDeg: Double = 2) {
        self.cellDeg = cellDeg
        cols = Int(ceil(360 / cellDeg))
        rows = Int(ceil(180 / cellDeg))
    }

    public var count: Int { points.count }

    private func cellKey(col: Int, row: Int) -> Int { row * cols + ((col % cols) + cols) % cols }

    private func cell(of p: GeoPoint) -> (Int, Int) {
        let c = min(cols - 1, max(0, Int((p.lon + 180) / cellDeg)))
        let r = min(rows - 1, max(0, Int((p.lat + 90) / cellDeg)))
        return (c, r)
    }

    public mutating func upsert(_ id: ID, at p: GeoPoint) {
        if let old = points[id] {
            let (oc, or) = cell(of: old), (nc, nr) = cell(of: p)
            if oc == nc && or == nr { points[id] = p; return }
            cells[cellKey(col: oc, row: or)]?.removeAll { $0 == id }
        }
        points[id] = p
        let (c, r) = cell(of: p)
        cells[cellKey(col: c, row: r), default: []].append(id)
    }

    public mutating func remove(_ id: ID) {
        guard let old = points.removeValue(forKey: id) else { return }
        let (c, r) = cell(of: old)
        cells[cellKey(col: c, row: r)]?.removeAll { $0 == id }
    }

    public func point(of id: ID) -> GeoPoint? { points[id] }

    public func query(_ b: GeoBounds) -> [ID] {
        let r0 = max(0, Int((b.south + 90) / cellDeg)), r1 = min(rows - 1, Int((b.north + 90) / cellDeg))
        var colRanges: [ClosedRange<Int>] = []
        let c0 = max(0, Int((b.west + 180) / cellDeg)), c1 = min(cols - 1, Int((b.east + 180) / cellDeg))
        if b.crossesAntimeridian { colRanges = [c0...(cols - 1), 0...c1] } else { colRanges = [c0...max(c0, c1)] }
        var out: [ID] = []
        for r in r0...max(r0, r1) {
            for range in colRanges {
                for c in range {
                    guard let ids = cells[cellKey(col: c, row: r)] else { continue }
                    for id in ids where b.contains(points[id]!) { out.append(id) }
                }
            }
        }
        return out
    }
}

/// What changed between two keyed snapshots.
public struct SnapshotDiff<ID: Hashable & Sendable>: Sendable, Equatable {
    public var added: Set<ID>
    public var removed: Set<ID>
    public var changed: Set<ID>

    public init(added: Set<ID> = [], removed: Set<ID> = [], changed: Set<ID> = []) {
        self.added = added
        self.removed = removed
        self.changed = changed
    }

    public var isEmpty: Bool { added.isEmpty && removed.isEmpty && changed.isEmpty }
    public var touched: Int { added.count + removed.count + changed.count }

    public static func between<T>(_ old: [ID: T], _ new: [ID: T], same: (T, T) -> Bool) -> SnapshotDiff {
        var added = Set<ID>(), removed = Set<ID>(), changed = Set<ID>()
        for (k, v) in new {
            if let o = old[k] { if !same(o, v) { changed.insert(k) } } else { added.insert(k) }
        }
        for k in old.keys where new[k] == nil { removed.insert(k) }
        return SnapshotDiff(added: added, removed: removed, changed: changed)
    }

    /// Re-uploading a whole GeoJSON source is cheaper than many per-feature edits once a large
    /// share of features changed; below this ratio the renderer patches in place.
    public func prefersFullReload(totalCount: Int, threshold: Double = 0.35) -> Bool {
        guard totalCount > 0 else { return true }
        return Double(touched) / Double(totalCount) > threshold
    }
}

/// Mercator projection used for screen-space work at a given zoom (256-px tiles).
public enum WebMercator {
    public static let maxLat = 85.05112878

    public static func project(_ p: GeoPoint, zoom: Double) -> (x: Double, y: Double) {
        let scale = 256 * pow(2, zoom)
        let lat = max(-maxLat, min(maxLat, p.lat)) * GeoMath.deg
        let x = (p.lon + 180) / 360 * scale
        let y = (1 - log(tan(lat) + 1 / cos(lat)) / .pi) / 2 * scale
        return (x, y)
    }

    public static func unproject(x: Double, y: Double, zoom: Double) -> GeoPoint {
        let scale = 256 * pow(2, zoom)
        let lon = x / scale * 360 - 180
        let n = Double.pi - 2 * Double.pi * y / scale
        let lat = atan(sinh(n)) / GeoMath.deg
        return GeoPoint(lat: lat, lon: lon)
    }
}

public struct Cluster<ID: Hashable & Sendable>: Sendable {
    public var center: GeoPoint
    public var members: [ID]
    public var count: Int { members.count }
}

/// Greedy screen-space grid clustering (the same family of algorithm as Supercluster's
/// per-zoom grid pass). Deterministic: input order does not change the output.
public enum Clusterer {
    public static func cluster<ID: Hashable & Sendable & Comparable>(_ items: [(ID, GeoPoint)], zoom: Double,
                                                                       radiusPx: Double = 44) -> [Cluster<ID>] {
        var buckets: [Int64: [(ID, GeoPoint)]] = [:]
        for (id, p) in items {
            let s = WebMercator.project(p, zoom: zoom)
            let key = Int64(floor(s.x / radiusPx)) << 32 | Int64(floor(s.y / radiusPx)) & 0xFFFF_FFFF
            buckets[key, default: []].append((id, p))
        }
        return buckets.keys.sorted().map { key in
            let members = buckets[key]!.sorted { $0.0 < $1.0 }
            var v = (0.0, 0.0, 0.0)
            for (_, p) in members {
                let u = GeoMath.unitVector(p)
                v.0 += u.0; v.1 += u.1; v.2 += u.2
            }
            return Cluster(center: GeoMath.fromUnitVector(v), members: members.map(\.0))
        }
    }
}
