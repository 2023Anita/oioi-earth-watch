// OiOi Earth Watch · model → MapLibre features, and the small marker glyphs.
// Copyright (c) 2026 Lixin Yin. MIT License.
//
// Attribute keys are one letter where they ride on thousands of features ("k" kind, "id").
// Colours travel as "#RRGGBB" strings; the style spec coerces them for colour properties.

import UIKit
import MapLibre
import EarthWatchCore

@MainActor
enum FeatureFactory {
    static let shipColors: [AIS.Category: String] = [
        .cargo: "#5FEBDD", .tanker: "#FFB547", .passenger: "#8EC5FF", .fishing: "#9FD8A8", .tug: "#C9D6E6",
        .highSpeed: "#B7ADFF", .pleasure: "#F5A3D0", .sailing: "#F5A3D0", .military: "#C9D6E6",
        .lawEnforcement: "#C9D6E6", .sar: "#FF7A8A", .other: "#7FA6B8",
    ]

    static func coord(_ p: GeoPoint) -> CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon) }

    static func point(_ p: GeoPoint, attrs: [String: Any]) -> MLNPointFeature {
        let f = MLNPointFeature()
        f.coordinate = coord(p)
        f.attributes = attrs
        return f
    }

    static func vessel(_ v: Vessel) -> MLNPointFeature {
        let fix = v.motionFix
        return point(v.point, attrs: ["k": "v", "id": v.mmsi, "moving": fix.isMoving, "hdg": fix.displayHeading ?? 0,
                                      "color": shipColors[v.category] ?? "#7FA6B8"])
    }

    static func movingShip(mmsi: Int, at p: GeoPoint, heading: Double) -> MLNPointFeature {
        point(p, attrs: ["k": "v", "id": mmsi, "hdg": heading])
    }

    static func aircraft(hex: String, at p: GeoPoint, heading: Double, ground: Bool, label: String) -> MLNPointFeature {
        point(p, attrs: ["k": "a", "id": hex, "hdg": heading, "g": ground, "cs": label])
    }

    static func satellite(_ s: SatellitePosition, group: SatelliteGroupKind) -> MLNPointFeature {
        let color: String
        switch group {
        case .stations: color = "#9FE8FF"
        case .weather: color = "#B7ADFF"
        case .navigation: color = "#E9C46A"
        case .starlink, .other: color = "#DDE9FF"
        }
        return point(s.point, attrs: ["k": "s", "id": s.noradId, "station": group == .stations, "color": color])
    }

    static func quake(_ q: Earthquake) -> MLNPointFeature {
        point(q.point, attrs: ["k": "q", "id": q.id, "r": QuakeStyle.radius(magnitude: q.mag),
                               "color": QuakeStyle.colorHex(magnitude: q.mag), "pulse": QuakeStyle.pulses(magnitude: q.mag)])
    }

    static func incident(_ e: Incident) -> MLNPointFeature {
        point(e.point, attrs: ["k": "i", "id": e.id, "quad": e.quad])
    }

    static func channel(_ c: LiveChannel) -> MLNPointFeature { point(c.point, attrs: ["k": "n", "id": c.id]) }

    static func camera(_ c: TrafficCamera) -> MLNPointFeature { point(c.point, attrs: ["k": "c", "id": c.id]) }

    static func polyline(_ pts: [GeoPoint], attrs: [String: Any]) -> MLNPolylineFeature {
        var c = pts.map(coord)
        let f = MLNPolylineFeature(coordinates: &c, count: UInt(c.count))
        f.attributes = attrs
        return f
    }

    static func line(_ l: LineFeature) -> MLNMultiPolylineFeature {
        let lines: [MLNPolyline] = l.lines.compactMap { pts in
            var c = pts.compactMap { $0.count >= 2 ? CLLocationCoordinate2D(latitude: $0[1], longitude: $0[0]) : nil }
            guard c.count > 1 else { return nil }
            return MLNPolyline(coordinates: &c, count: UInt(c.count))
        }
        let f = MLNMultiPolylineFeature(polylines: lines)
        f.attributes = ["id": l.id, "weight": l.weight ?? 0.5]
        return f
    }

    static func polygon(_ ring: [GeoPoint]) -> MLNPolygonFeature {
        var c = ring.map(coord)
        return MLNPolygonFeature(coordinates: &c, count: UInt(c.count))
    }
}

/// Marker images drawn in code (crisp at every scale, no asset round-trip).
enum Glyphs {
    /// Arrow pointing up (north); MapLibre rotates it by heading.
    static func shipArrow(color: UIColor) -> UIImage {
        let size = CGSize(width: 18, height: 22)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let p = UIBezierPath()
            p.move(to: CGPoint(x: 9, y: 1))
            p.addLine(to: CGPoint(x: 16.5, y: 20))
            p.addLine(to: CGPoint(x: 9, y: 15.5))
            p.addLine(to: CGPoint(x: 1.5, y: 20))
            p.close()
            ctx.cgContext.setShadow(offset: .zero, blur: 3, color: color.withAlphaComponent(0.8).cgColor)
            color.setFill()
            p.fill()
        }
    }

    /// Top-view airliner pointing up (north); MapLibre rotates it by track.
    static func plane(color: UIColor) -> UIImage {
        let size = CGSize(width: 24, height: 24)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let p = UIBezierPath()
            p.move(to: CGPoint(x: 12, y: 1.5))          // nose
            p.addCurve(to: CGPoint(x: 13.4, y: 8), controlPoint1: CGPoint(x: 13.1, y: 2.6), controlPoint2: CGPoint(x: 13.4, y: 5))
            p.addLine(to: CGPoint(x: 22.5, y: 13.5))    // right wing
            p.addLine(to: CGPoint(x: 22.5, y: 15.5))
            p.addLine(to: CGPoint(x: 13.4, y: 12.8))
            p.addLine(to: CGPoint(x: 13.1, y: 18.6))
            p.addLine(to: CGPoint(x: 16.2, y: 21))      // right tailplane
            p.addLine(to: CGPoint(x: 16.2, y: 22.5))
            p.addLine(to: CGPoint(x: 12, y: 21.4))
            p.addLine(to: CGPoint(x: 7.8, y: 22.5))
            p.addLine(to: CGPoint(x: 7.8, y: 21))
            p.addLine(to: CGPoint(x: 10.9, y: 18.6))
            p.addLine(to: CGPoint(x: 10.6, y: 12.8))
            p.addLine(to: CGPoint(x: 1.5, y: 15.5))     // left wing
            p.addLine(to: CGPoint(x: 1.5, y: 13.5))
            p.addLine(to: CGPoint(x: 10.6, y: 8))
            p.addCurve(to: CGPoint(x: 12, y: 1.5), controlPoint1: CGPoint(x: 10.6, y: 5), controlPoint2: CGPoint(x: 10.9, y: 2.6))
            p.close()
            ctx.cgContext.setShadow(offset: .zero, blur: 3, color: UIColor.black.withAlphaComponent(0.7).cgColor)
            color.setFill()
            p.fill()
        }
    }

    /// Space station seen from above: truss with two pairs of solar wings around a pressurised module.
    static func station() -> UIImage {
        let size = CGSize(width: 30, height: 22)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let cg = ctx.cgContext
            cg.setShadow(offset: .zero, blur: 4, color: UIColor(hex: "#9FE8FF").withAlphaComponent(0.9).cgColor)
            UIColor(hex: "#DDF7FF").setFill()
            UIBezierPath(roundedRect: CGRect(x: 2, y: 10, width: 26, height: 2), cornerRadius: 1).fill()        // truss
            UIBezierPath(roundedRect: CGRect(x: 12, y: 7, width: 6, height: 8), cornerRadius: 1.5).fill()     // module
            UIColor(hex: "#7FC8FF").setFill()
            for x in [3.0, 8.0, 18.0, 23.0] {                                                                // solar wings
                UIBezierPath(rect: CGRect(x: x, y: 2, width: 4, height: 7)).fill()
                UIBezierPath(rect: CGRect(x: x, y: 13, width: 4, height: 7)).fill()
            }
        }
    }

    static func camera() -> UIImage { symbolBadge("video.fill", tint: UIColor(hex: "#B8C4D6")) }
    static func broadcast() -> UIImage { symbolBadge("dot.radiowaves.forward", tint: UIColor(hex: "#FF7A8A")) }

    private static func symbolBadge(_ name: String, tint: UIColor) -> UIImage {
        let size = CGSize(width: 26, height: 26)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let circle = UIBezierPath(ovalIn: CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1))
            UIColor(hex: "#0A101A", alpha: 0.82).setFill()
            circle.fill()
            tint.withAlphaComponent(0.6).setStroke()
            circle.lineWidth = 1
            circle.stroke()
            let cfg = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
            if let img = UIImage(systemName: name, withConfiguration: cfg)?.withTintColor(tint, renderingMode: .alwaysOriginal) {
                img.draw(at: CGPoint(x: (size.width - img.size.width) / 2, y: (size.height - img.size.height) / 2))
            }
        }
    }
}
