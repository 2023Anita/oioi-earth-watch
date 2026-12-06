// OiOi Earth Watch · MapLibre renderer: owns every overlay source/layer and the motion loop.
// Copyright (c) 2026 Lixin Yin. MIT License.
//
// Smoothness rules (docs/plan-v2.md "顺滑硬指标"):
//  * Data sources are replaced only when their LiveData version changes (incremental, never per frame).
//  * Clustering happens on MapLibre's side (GeoJSON source option) for ships at low zoom.
//  * Per-frame work is limited to the "moving" sources: ships inside the padded viewport at zoom ≥ 5,
//    the selection halo, quake pulse rings. Everything else is static between updates.
//  * Satellites are re-propagated at a zoom-dependent rate (1–15 Hz) — they move < 1 px between.
//  * The display link pauses when nothing moves and in the background; Low Power caps at 60 Hz.

import UIKit
import QuartzCore
import MapLibre
import EarthWatchCore

@MainActor
final class MapRenderer: NSObject {
    private weak var mapView: MLNMapView?
    private weak var model: AppModel?
    private var style: MLNStyle?

    private var drawnVersions: [LayerID: Int] = [:]
    private var motions: [Int: TrackedMotion] = [:]   // ships with live interpolation
    private var planeMotions: [String: TrackedMotion] = [:]   // aircraft (adsb.lol), dead-reckoned between reports
    private var planeMeta: [String: (ground: Bool, label: String)] = [:]
    private var drawnFlightsVersion = -1
    private var lastPlaneUpdate: CFTimeInterval = 0
    private var displayLink: CADisplayLink?
    private var lastSatUpdate: CFTimeInterval = 0
    private var lastMovingUpdate: CFTimeInterval = 0
    private var lastNightUpdate: Date = .distantPast
    private var pulsePhase: Double = 0
    // Idle globe spin
    private(set) var isSpinning = false
    private var lastSpinTick: CFTimeInterval = 0
    private var lastOcclusionCheck: CFTimeInterval = 0
    private var issVisible = false

    // Source / layer identifiers
    enum ID {
        static let ships = "ew-ships", shipsMoving = "ew-ships-moving", naval = "ew-naval"
        static let sats = "ew-sats", satTrack = "ew-sat-track"
        static let quakes = "ew-quakes", incidents = "ew-incidents", channels = "ew-channels", cameras = "ew-cameras"
        static let seaLanes = "ew-sea-lanes", airLanes = "ew-air-lanes"
        static let night = "ew-night", twilight = "ew-twilight", terminator = "ew-terminator"
        static let selection = "ew-selection"
        static let aircraft = "ew-aircraft"
        static let iss = "ew-iss"
    }

    /// Layer ids that respond to taps, mapped to the selection kind they produce.
    static let tappable: Set<String> = ["ew-ships-pt", "ew-ships-arrow", "ew-ships-moving-arrow", "ew-ships-moving-pt",
                                        "ew-naval-pt", "ew-sats-pt", "ew-quakes-pt", "ew-incidents-pt",
                                        "ew-channels-pt", "ew-cameras-pt", "ew-ships-cluster", "ew-aircraft-icon",
                                        "ew-iss-icon"]

    init(mapView: MLNMapView, model: AppModel) {
        self.mapView = mapView
        self.model = model
        super.init()
    }

    // MARK: style lifecycle

    func styleDidLoad(_ style: MLNStyle) {
        self.style = style
        drawnVersions = [:]
        drawnFlightsVersion = -1
        installImages(style)
        installSourcesAndLayers(style)
        sync(force: true)
        startDisplayLink()
    }

    private func installImages(_ style: MLNStyle) {
        style.setImage(Glyphs.shipArrow(color: UIColor(hex: "#5FEBDD")), forName: "ship-arrow")
        style.setImage(Glyphs.shipArrow(color: UIColor(hex: "#C9D6E6")), forName: "naval-arrow")
        style.setImage(Glyphs.camera(), forName: "camera")
        style.setImage(Glyphs.broadcast(), forName: "broadcast")
        style.setImage(Glyphs.plane(color: UIColor(hex: "#FFCF6E")), forName: "plane")
        style.setImage(Glyphs.plane(color: UIColor(hex: "#9AA7B8")), forName: "plane-ground")
        style.setImage(Glyphs.station(), forName: "iss")
    }

    private func emptySource(_ id: String, clustered: Bool = false) -> MLNShapeSource {
        var opts: [MLNShapeSourceOption: Any] = [:]
        if clustered {
            opts[.clustered] = true
            opts[.clusterRadius] = 44
            opts[.maximumZoomLevelForClustering] = 4.9
        }
        return MLNShapeSource(identifier: id, shape: MLNShapeCollectionFeature(shapes: []), options: opts)
    }

    private func installSourcesAndLayers(_ style: MLNStyle) {
        let sources = [emptySource(ID.night), emptySource(ID.twilight), emptySource(ID.terminator),
                       emptySource(ID.seaLanes), emptySource(ID.airLanes),
                       emptySource(ID.quakes), emptySource(ID.incidents), emptySource(ID.cameras), emptySource(ID.channels),
                       emptySource(ID.ships, clustered: true), emptySource(ID.shipsMoving), emptySource(ID.naval),
                       emptySource(ID.sats), emptySource(ID.satTrack), emptySource(ID.aircraft), emptySource(ID.iss),
                       emptySource(ID.selection)]
        sources.forEach { style.addSource($0) }
        func src(_ id: String) -> MLNShapeSource { sources.first { $0.identifier == id }! }
        let anchor = style.layer(withIdentifier: "place-country")

        func add(_ l: MLNStyleLayer) { if let a = anchor { style.insertLayer(l, below: a) } else { style.addLayer(l) } }

        // Day / night: three soft twilight bands + night fill + a gold hairline (draft).
        let tw = MLNFillStyleLayer(identifier: "ew-twilight-fill", source: src(ID.twilight))
        tw.fillColor = NSExpression(forConstantValue: UIColor(hex: "#020409"))
        tw.fillOpacity = NSExpression(forConstantValue: 0.12)
        tw.fillAntialiased = NSExpression(forConstantValue: false)
        add(tw)
        let night = MLNFillStyleLayer(identifier: "ew-night-fill", source: src(ID.night))
        night.fillColor = NSExpression(forConstantValue: UIColor(hex: "#020409"))
        night.fillOpacity = NSExpression(forConstantValue: 0.28)
        add(night)
        let term = MLNLineStyleLayer(identifier: "ew-terminator-line", source: src(ID.terminator))
        term.lineColor = NSExpression(forConstantValue: UIColor(hex: "#E9C46A"))
        term.lineOpacity = NSExpression(forConstantValue: 0.38)
        term.lineWidth = NSExpression(forConstantValue: 0.9)
        add(term)

        // Lines
        for (id, color) in [(ID.seaLanes, "#5FEBDD"), (ID.airLanes, "#8EC5FF")] {
            let l = MLNLineStyleLayer(identifier: id + "-line", source: src(id))
            l.lineColor = NSExpression(forConstantValue: UIColor(hex: color))
            l.lineOpacity = NSExpression(format: "0.12 + 0.45 * weight")
            l.lineWidth = NSExpression(format: "mgl_interpolate:withCurveType:parameters:stops:($zoomLevel, 'linear', nil, %@)", [1: 0.6, 8: 2.2])
            l.lineCap = NSExpression(forConstantValue: "round")
            add(l)
        }

        // Events
        let iq = MLNCircleStyleLayer(identifier: "ew-incidents-pt", source: src(ID.incidents))
        iq.circleColor = NSExpression(format: "TERNARY(quad >= 3, %@, %@)", UIColor(hex: "#FFC857"), UIColor(hex: "#9FD8A8"))
        iq.circleRadius = NSExpression(format: "mgl_interpolate:withCurveType:parameters:stops:($zoomLevel, 'linear', nil, %@)", [1: 2.4, 8: 5])
        iq.circleOpacity = NSExpression(forConstantValue: 0.85)
        iq.circleStrokeColor = NSExpression(forConstantValue: UIColor.black.withAlphaComponent(0.4))
        iq.circleStrokeWidth = NSExpression(forConstantValue: 0.5)
        add(iq)

        let qGlow = MLNCircleStyleLayer(identifier: "ew-quakes-glow", source: src(ID.quakes))
        qGlow.circleColor = NSExpression(forKeyPath: "color")
        qGlow.circleRadius = NSExpression(format: "r * 3.2")
        qGlow.circleOpacity = NSExpression(forConstantValue: 0.18)
        qGlow.circleBlur = NSExpression(forConstantValue: 1)
        add(qGlow)
        let qPulse = MLNCircleStyleLayer(identifier: "ew-quakes-pulse", source: src(ID.quakes))
        qPulse.predicate = NSPredicate(format: "pulse == YES")
        qPulse.circleColor = NSExpression(forConstantValue: UIColor.clear)
        qPulse.circleStrokeColor = NSExpression(forKeyPath: "color")
        qPulse.circleStrokeWidth = NSExpression(forConstantValue: 1)
        qPulse.circleRadius = NSExpression(format: "r + 2.5")
        add(qPulse)
        let q = MLNCircleStyleLayer(identifier: "ew-quakes-pt", source: src(ID.quakes))
        q.circleColor = NSExpression(forKeyPath: "color")
        q.circleRadius = NSExpression(forKeyPath: "r")
        add(q)

        let cams = MLNSymbolStyleLayer(identifier: "ew-cameras-pt", source: src(ID.cameras))
        cams.iconImageName = NSExpression(forConstantValue: "camera")
        cams.iconScale = NSExpression(format: "mgl_interpolate:withCurveType:parameters:stops:($zoomLevel, 'linear', nil, %@)", [2: 0.5, 10: 1.0])
        cams.iconAllowsOverlap = NSExpression(forConstantValue: false)
        cams.minimumZoomLevel = 3
        add(cams)
        let ch = MLNSymbolStyleLayer(identifier: "ew-channels-pt", source: src(ID.channels))
        ch.iconImageName = NSExpression(forConstantValue: "broadcast")
        ch.iconAllowsOverlap = NSExpression(forConstantValue: true)
        add(ch)

        // Ships: GPU clusters at low zoom, static points / arrows at high zoom, moving arrows on top.
        let cl = MLNCircleStyleLayer(identifier: "ew-ships-cluster", source: src(ID.ships))
        cl.predicate = NSPredicate(format: "cluster == YES")
        cl.circleColor = NSExpression(forConstantValue: UIColor(hex: "#5FEBDD", alpha: 0.75))
        cl.circleRadius = NSExpression(format: "mgl_step:from:stops:(point_count, 1.6, %@)", [20: 2.2, 100: 2.8, 500: 3.4])
        cl.circleBlur = NSExpression(forConstantValue: 0.4)
        add(cl)
        let sp = MLNCircleStyleLayer(identifier: "ew-ships-pt", source: src(ID.ships))
        sp.predicate = NSPredicate(format: "cluster != YES AND moving == NO")
        sp.circleColor = NSExpression(forKeyPath: "color")
        sp.circleRadius = NSExpression(format: "mgl_interpolate:withCurveType:parameters:stops:($zoomLevel, 'linear', nil, %@)", [2: 0.9, 9: 2.4])
        sp.circleOpacity = NSExpression(forConstantValue: 0.75)
        add(sp)
        let sa = MLNSymbolStyleLayer(identifier: "ew-ships-arrow", source: src(ID.ships))
        sa.predicate = NSPredicate(format: "cluster != YES AND moving == YES")
        sa.maximumZoomLevel = 5   // above z5 the moving source takes over
        configureArrow(sa, image: "ship-arrow")
        add(sa)
        let mv = MLNSymbolStyleLayer(identifier: "ew-ships-moving-arrow", source: src(ID.shipsMoving))
        mv.minimumZoomLevel = 5
        configureArrow(mv, image: "ship-arrow")
        add(mv)
        let nv = MLNSymbolStyleLayer(identifier: "ew-naval-pt", source: src(ID.naval))
        configureArrow(nv, image: "naval-arrow")
        add(nv)

        // Satellites + selected ground track
        let track = MLNLineStyleLayer(identifier: "ew-sat-track-line", source: src(ID.satTrack))
        track.lineColor = NSExpression(forConstantValue: UIColor(hex: "#9FE8FF"))
        track.lineOpacity = NSExpression(format: "TERNARY(future == YES, 0.35, 0.8)")
        track.lineWidth = NSExpression(format: "TERNARY(future == YES, 1.0, 1.6)")
        track.lineDashPattern = NSExpression(forConstantValue: [2, 4])
        add(track)
        let sats = MLNCircleStyleLayer(identifier: "ew-sats-pt", source: src(ID.sats))
        sats.circleColor = NSExpression(forKeyPath: "color")
        // A zoom expression must be the top-level interpolate (MapLibre throws otherwise): put the
        // station/other choice inside the stops instead of wrapping the interpolate in a TERNARY.
        sats.circleRadius = NSExpression(format: "mgl_interpolate:withCurveType:parameters:stops:($zoomLevel, 'linear', nil, %@)",
                                         [1: NSExpression(format: "TERNARY(station == YES, 3.2, 0.8)"),
                                          6: NSExpression(format: "TERNARY(station == YES, 3.2, 1.6)")])
        sats.circleOpacity = NSExpression(format: "TERNARY(station == YES, 1, 0.5)")
        add(sats)

        // ISS: always-visible highlight (pulsing ring + station glyph + label), moved every frame.
        let issRing = MLNCircleStyleLayer(identifier: "ew-iss-ring", source: src(ID.iss))
        issRing.circleColor = NSExpression(forConstantValue: UIColor(hex: "#9FE8FF", alpha: 0.10))
        issRing.circleStrokeColor = NSExpression(forConstantValue: UIColor(hex: "#9FE8FF"))
        issRing.circleStrokeWidth = NSExpression(forConstantValue: 1.2)
        issRing.circleStrokeOpacity = NSExpression(forConstantValue: 0.6)
        issRing.circleRadius = NSExpression(forConstantValue: 14)
        add(issRing)
        let issIcon = MLNSymbolStyleLayer(identifier: "ew-iss-icon", source: src(ID.iss))
        issIcon.iconImageName = NSExpression(forConstantValue: "iss")
        issIcon.iconAllowsOverlap = NSExpression(forConstantValue: true)
        issIcon.iconIgnoresPlacement = NSExpression(forConstantValue: true)
        issIcon.text = NSExpression(forConstantValue: "ISS")
        issIcon.textFontNames = NSExpression(forConstantValue: ["Noto Sans Regular"])
        issIcon.textFontSize = NSExpression(forConstantValue: 11.5)
        issIcon.textColor = NSExpression(forConstantValue: UIColor(hex: "#CFF6FF"))
        issIcon.textHaloColor = NSExpression(forConstantValue: UIColor(hex: "#03060C", alpha: 0.9))
        issIcon.textHaloWidth = NSExpression(forConstantValue: 1.4)
        issIcon.textOffset = NSExpression(forConstantValue: NSValue(cgVector: CGVector(dx: 0, dy: 1.6)))
        issIcon.textAnchor = NSExpression(forConstantValue: "top")
        issIcon.textAllowsOverlap = NSExpression(forConstantValue: true)
        issIcon.textIgnoresPlacement = NSExpression(forConstantValue: true)
        add(issIcon)

        // Aircraft (above satellites): rotated plane glyphs, callsign labels from zoom 7.
        let planes = MLNSymbolStyleLayer(identifier: "ew-aircraft-icon", source: src(ID.aircraft))
        planes.iconImageName = NSExpression(format: "TERNARY(g == YES, 'plane-ground', 'plane')")
        planes.iconRotation = NSExpression(forKeyPath: "hdg")
        planes.iconRotationAlignment = NSExpression(forConstantValue: "map")
        planes.iconAllowsOverlap = NSExpression(forConstantValue: true)
        planes.iconIgnoresPlacement = NSExpression(forConstantValue: true)
        planes.iconScale = NSExpression(format: "mgl_interpolate:withCurveType:parameters:stops:($zoomLevel, 'linear', nil, %@)", [4: 0.55, 8: 0.85, 12: 1.0])
        add(planes)
        let planeLabels = MLNSymbolStyleLayer(identifier: "ew-aircraft-label", source: src(ID.aircraft))
        planeLabels.minimumZoomLevel = 7
        planeLabels.text = NSExpression(forKeyPath: "cs")
        planeLabels.textFontNames = NSExpression(forConstantValue: ["Noto Sans Regular"])
        planeLabels.textFontSize = NSExpression(forConstantValue: 10.5)
        planeLabels.textColor = NSExpression(forConstantValue: UIColor(hex: "#FFE3A8"))
        planeLabels.textHaloColor = NSExpression(forConstantValue: UIColor(hex: "#03060C", alpha: 0.85))
        planeLabels.textHaloWidth = NSExpression(forConstantValue: 1.2)
        planeLabels.textOffset = NSExpression(forConstantValue: NSValue(cgVector: CGVector(dx: 0, dy: 1.5)))
        planeLabels.textAnchor = NSExpression(forConstantValue: "top")
        planeLabels.textAllowsOverlap = NSExpression(forConstantValue: false)
        add(planeLabels)

        // Selection halo (always on top)
        let halo = MLNCircleStyleLayer(identifier: "ew-selection-halo", source: src(ID.selection))
        halo.circleColor = NSExpression(forConstantValue: UIColor(hex: "#5FE3F0", alpha: 0.18))
        halo.circleRadius = NSExpression(forConstantValue: 22)
        halo.circleStrokeColor = NSExpression(forConstantValue: UIColor.white.withAlphaComponent(0.9))
        halo.circleStrokeWidth = NSExpression(forConstantValue: 1.5)
        halo.circlePitchAlignment = NSExpression(forConstantValue: "map")
        add(halo)
    }

    private func configureArrow(_ l: MLNSymbolStyleLayer, image: String) {
        l.iconImageName = NSExpression(forConstantValue: image)
        l.iconRotation = NSExpression(forKeyPath: "hdg")
        l.iconRotationAlignment = NSExpression(forConstantValue: "map")
        l.iconAllowsOverlap = NSExpression(forConstantValue: true)
        l.iconIgnoresPlacement = NSExpression(forConstantValue: true)
        l.iconScale = NSExpression(format: "mgl_interpolate:withCurveType:parameters:stops:($zoomLevel, 'linear', nil, %@)", [3: 0.45, 8: 0.8, 12: 1.0])
    }

    // MARK: data → sources (only on version change)

    func sync(force: Bool = false) {
        guard let style, let model else { return }
        let d = model.data
        let L = model.layers

        func changed(_ id: LayerID) -> Bool {
            let v = d.versions[id, default: 0]
            defer { drawnVersions[id] = v }
            return force || drawnVersions[id] != v
        }
        func set(_ sourceId: String, _ features: [MLNShape & MLNFeature]) {
            (style.source(withIdentifier: sourceId) as? MLNShapeSource)?.shape = MLNShapeCollectionFeature(shapes: features)
        }
        func visibility(_ prefix: String, _ on: Bool) {
            for layer in style.layers where layer.identifier.hasPrefix(prefix) { layer.isVisible = on }
        }

        visibility("ew-ships", L.isEffective(.maritime))
        visibility("ew-naval", L.isEffective(.sdk_naval))
        visibility("ew-sats", L.isEffective(.satellites))
        visibility("ew-sat-track", L.isEffective(.satellites))
        visibility("ew-iss", L.isEffective(.satellites))
        visibility("ew-quakes", L.isEffective(.earthquakes))
        visibility("ew-incidents", L.isEffective(.global_incidents))
        visibility("ew-channels", L.isEffective(.live_news))
        visibility("ew-cameras", L.isEffective(.cctv))
        visibility("ew-sea-lanes", L.isEffective(.sdk_sea))
        visibility("ew-air-lanes", L.isEffective(.sdk_air))
        // Aircraft: the layer, or just the selected/followed flight when the layer is off.
        syncAircraft()
        for id in ["ew-night-fill", "ew-twilight-fill", "ew-terminator-line"] { style.layer(withIdentifier: id)?.isVisible = L.isEffective(.day_night) }

        if changed(.maritime) {
            set(ID.ships, d.ships.values.map(FeatureFactory.vessel))
            let now = Date()
            let policy = model.framePlan.interpolate ? MotionPolicy.ship : .still
            var next: [Int: TrackedMotion] = [:]
            for v in d.ships.values where v.motionFix.isMoving {
                if var m = motions[v.mmsi], m.policy == policy { m.update(v.motionFix, now: now); next[v.mmsi] = m }
                else { next[v.mmsi] = TrackedMotion(fix: v.motionFix, policy: policy) }
            }
            motions = next
        }
        if changed(.sdk_naval) { set(ID.naval, d.naval.values.map(FeatureFactory.vessel)) }
        if changed(.earthquakes) { set(ID.quakes, d.quakes.map(FeatureFactory.quake)) }
        if changed(.global_incidents) { set(ID.incidents, d.incidents.map(FeatureFactory.incident)) }
        if changed(.live_news) { set(ID.channels, d.channels.map(FeatureFactory.channel)) }
        if changed(.cctv) { set(ID.cameras, d.cameras.map(FeatureFactory.camera)) }
        if changed(.sdk_sea) { set(ID.seaLanes, d.seaLanes.map { FeatureFactory.line($0) }) }
        if changed(.sdk_air) { set(ID.airLanes, d.airLanes.map { FeatureFactory.line($0) }) }
        if changed(.satellites) { lastSatUpdate = 0 }
        if force { lastNightUpdate = .distantPast }
        updateSelectionTrack()
    }

    /// Aircraft reports → motion state (only when FlightService's version changes). The per-frame
    /// placement happens in tick(); between reports planes glide along their track at ground speed.
    private func syncAircraft() {
        guard let model else { return }
        let f = model.flights
        guard f.version != drawnFlightsVersion else { return }
        drawnFlightsVersion = f.version
        var list = Array(f.nearby.values)
        if let t = f.tracked, f.nearby[t.hex] == nil { list.append(t) }
        let now = Date()
        let policy = model.framePlan.interpolate ? MotionPolicy.aircraft : .still
        var next: [String: TrackedMotion] = [:]
        var meta: [String: (ground: Bool, label: String)] = [:]
        next.reserveCapacity(list.count)
        for a in list {
            let fix = a.motionFix
            if var m = planeMotions[a.hex], m.policy == policy { m.update(fix, now: now); next[a.hex] = m }
            else { next[a.hex] = TrackedMotion(fix: fix, policy: policy) }
            meta[a.hex] = (a.onGround, a.callsign ?? a.registration ?? "")
        }
        planeMotions = next
        planeMeta = meta
        lastPlaneUpdate = 0
    }

    func updateSelectionTrack() {
        guard let style, let model else { return }
        var feats: [MLNShape & MLNFeature] = []
        if case .satellite(let norad)? = model.selection, let field = model.data.satellites {
            let t = field.groundTrack(norad: norad, around: Date())
            for line in t.past { feats.append(FeatureFactory.polyline(line, attrs: ["future": false])) }
            for line in t.future { feats.append(FeatureFactory.polyline(line, attrs: ["future": true])) }
        }
        (style.source(withIdentifier: ID.satTrack) as? MLNShapeSource)?.shape = MLNShapeCollectionFeature(shapes: feats)
    }

    // MARK: motion loop

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: DisplayLinkProxy(self), selector: #selector(DisplayLinkProxy.tick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
        applyFramePlan()
    }

    func applyFramePlan() {
        guard let model else { return }
        let plan = model.framePlan
        displayLink?.isPaused = plan.preferredFPS == 0
        let maxRate = Float(plan.preferredFPS)
        displayLink?.preferredFrameRateRange = CAFrameRateRange(minimum: Float(max(1, plan.minimumFPS)), maximum: max(1, maxRate), preferred: max(1, maxRate))
        mapView?.preferredFramesPerSecond = MLNMapViewPreferredFramesPerSecond(rawValue: plan.preferredFPS == 0 ? 1 : max(plan.preferredFPS, model.conditions.isInteracting ? plan.preferredFPS : 60))
    }

    fileprivate func tick(_ link: CADisplayLink) {
        guard let style, let mapView, let model else { return }
        let now = Date()
        let t = link.targetTimestamp
        let zoom = mapView.zoomLevel
        let bounds = GeoBounds(mapView.visibleCoordinateBounds).padded(by: 0.2)
        var anyMotion = false

        // Moving ships (zoom ≥ 5): re-place visible ones at ≤ 60 Hz; MapLibre draws at the display rate.
        if model.layers.isEffective(.maritime), zoom >= 5, t - lastMovingUpdate >= 1.0 / 60 {
            lastMovingUpdate = t
            var feats: [MLNShape & MLNFeature] = []
            feats.reserveCapacity(min(motions.count, 2000))
            for (mmsi, m) in motions {
                let p = m.position(at: now)
                guard bounds.contains(p) else { continue }   // never interpolate off-screen ships
                if m.isAnimating(at: now) { anyMotion = true }
                feats.append(FeatureFactory.movingShip(mmsi: mmsi, at: p, heading: m.displayHeading(at: now) ?? 0))
                if feats.count >= 2000 { break }
            }
            (style.source(withIdentifier: ID.shipsMoving) as? MLNShapeSource)?.shape = MLNShapeCollectionFeature(shapes: feats)
        }

        // Aircraft: ≤ 30 Hz is plenty (a jet at z8 moves ~1 px per frame at 30 Hz); capped at 1500 on screen.
        if !planeMotions.isEmpty, t - lastPlaneUpdate >= 1.0 / 30 {
            lastPlaneUpdate = t
            var feats: [MLNShape & MLNFeature] = []
            feats.reserveCapacity(min(planeMotions.count, 1500))
            for (hex, m) in planeMotions {
                let p = m.position(at: now)
                guard bounds.contains(p) else { continue }
                if m.isAnimating(at: now) { anyMotion = true }
                let meta = planeMeta[hex]
                feats.append(FeatureFactory.aircraft(hex: hex, at: p, heading: m.displayHeading(at: now) ?? 0,
                                                     ground: meta?.ground ?? false, label: meta?.label ?? ""))
                if feats.count >= 1500 { break }
            }
            (style.source(withIdentifier: ID.aircraft) as? MLNShapeSource)?.shape = MLNShapeCollectionFeature(shapes: feats)
        } else if planeMotions.isEmpty, lastPlaneUpdate != -1 {
            lastPlaneUpdate = -1
            (style.source(withIdentifier: ID.aircraft) as? MLNShapeSource)?.shape = MLNShapeCollectionFeature(shapes: [])
        }

        // Satellites: zoom-dependent cadence.
        if model.layers.isEffective(.satellites), let field = model.data.satellites {
            let hz: Double = zoom < 2.5 ? 2 : zoom < 5 ? 6 : 15
            if t - lastSatUpdate >= 1 / hz {
                lastSatUpdate = t
                let positions = field.positions(at: now)
                let feats = positions.compactMap { p -> (MLNShape & MLNFeature)? in
                    guard zoom < 3 || bounds.contains(p.point) else { return nil }
                    return FeatureFactory.satellite(p, group: field.entry(norad: p.noradId)?.group ?? .other)
                }
                (style.source(withIdentifier: ID.sats) as? MLNShapeSource)?.shape = MLNShapeCollectionFeature(shapes: feats)
            }
            anyMotion = true
        }

        // Quake pulse rings (M ≥ 4.5), off with Reduce Motion.
        if model.layers.isEffective(.earthquakes), model.framePlan.interpolate {
            pulsePhase = (pulsePhase + link.duration / 2.2).truncatingRemainder(dividingBy: 1)
            if let pulse = style.layer(withIdentifier: "ew-quakes-pulse") as? MLNCircleStyleLayer {
                pulse.circleRadius = NSExpression(format: "r + 2.5 + %f", pulsePhase * 9)
                pulse.circleStrokeOpacity = NSExpression(forConstantValue: (1 - pulsePhase) * 0.55)
            }
            anyMotion = true
        }

        // Day/night every 60 s (the terminator moves 0.25°/min).
        if model.layers.isEffective(.day_night), now.timeIntervalSince(lastNightUpdate) > 60 {
            lastNightUpdate = now
            (style.source(withIdentifier: ID.night) as? MLNShapeSource)?.shape = FeatureFactory.polygon(Terminator.nightPolygon(at: now))
            let bands = [6.0, 12.0, 18.0].map { FeatureFactory.polygon(Terminator.nightPolygon(at: now, offsetDeg: -$0)) }
            (style.source(withIdentifier: ID.twilight) as? MLNShapeSource)?.shape = MLNShapeCollectionFeature(shapes: bands)
            (style.source(withIdentifier: ID.terminator) as? MLNShapeSource)?.shape = FeatureFactory.polyline(Terminator.line(at: now), attrs: [:])
        }

        // ISS highlight: re-placed every frame (one feature), so it glides smoothly at any zoom.
        if model.layers.isEffective(.satellites), let field = model.data.satellites,
           let e = field.entry(norad: SatelliteField.issNorad), let g = try? e.propagator.geodetic(at: now) {
            let feature = FeatureFactory.point(g.point, attrs: ["k": "s", "id": SatelliteField.issNorad])
            (style.source(withIdentifier: ID.iss) as? MLNShapeSource)?.shape = MLNShapeCollectionFeature(shapes: [feature])
            issVisible = true
            if let ring = style.layer(withIdentifier: "ew-iss-ring") as? MLNCircleStyleLayer, model.framePlan.interpolate {
                let phase = (t / 2.4).truncatingRemainder(dividingBy: 1)
                ring.circleRadius = NSExpression(forConstantValue: 10 + phase * 12)
                ring.circleStrokeOpacity = NSExpression(forConstantValue: 0.75 * (1 - phase))
            }
        } else if issVisible {
            issVisible = false
            (style.source(withIdentifier: ID.iss) as? MLNShapeSource)?.shape = MLNShapeCollectionFeature(shapes: [])
        }

        // Selection halo follows the selected object.
        if let p = selectionPoint(now: now) {
            (style.source(withIdentifier: ID.selection) as? MLNShapeSource)?.shape = MLNShapeCollectionFeature(shapes: [FeatureFactory.point(p, attrs: [:])])
            if model.followSelection, !model.conditions.isInteracting {
                mapView.setCenter(CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon), animated: false)
            }
            // On the globe, tell the UI when the selected object has gone round the far side (≤ 4 Hz).
            if t - lastOcclusionCheck > 0.25 {
                lastOcclusionCheck = t
                let hidden = model.projection == .globe && !model.followSelection
                    && mapView.isCoordinateOccluded(CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon))
                if model.selectionOccluded != hidden { model.selectionOccluded = hidden }
            }
        } else {
            (style.source(withIdentifier: ID.selection) as? MLNShapeSource)?.shape = MLNShapeCollectionFeature(shapes: [])
        }

        // Idle spin: the globe turns slowly while nobody touches it.
        let spinInputs = GlobeSpin.Inputs(globe: model.projection == .globe && model.loadedProjection == .globe,
                                          idleFor: Date().timeIntervalSince(model.lastActivity), zoom: zoom,
                                          hasSelection: model.selection != nil, reduceMotion: model.conditions.reduceMotion,
                                          foreground: model.conditions.isForeground,
                                          interacting: model.conditions.isInteracting || model.showOnboarding)
        if GlobeSpin.shouldSpin(spinInputs), !LaunchOptions.current.screenshot || UserDefaults.standard.bool(forKey: "ewPromoSpin") {
            let dt = isSpinning ? t - lastSpinTick : 0
            isSpinning = true
            lastSpinTick = t
            if dt > 0 {
                let c = mapView.centerCoordinate
                mapView.setCenter(CLLocationCoordinate2D(latitude: c.latitude, longitude: GlobeSpin.step(lon: c.longitude, dt: dt)), animated: false)
            }
            anyMotion = true
        } else if isSpinning {
            isSpinning = false
        }

        model.setHasMotion(anyMotion || model.selection != nil)
    }

    /// A touch or a fly-to: stop turning now (the next idle period restarts it).
    func stopSpin() { isSpinning = false }

    func selectionPoint(now: Date) -> GeoPoint? {
        guard let model, let sel = model.selection else { return nil }
        switch sel {
        case .vessel(let m):
            if let mo = motions[m] { return mo.position(at: now) }
            return model.data.ships[m]?.point ?? model.data.naval[m]?.point
        case .satellite(let n):
            return (try? model.data.satellites?.entry(norad: n)?.propagator.geodetic(at: now))?.point
        case .quake(let id): return model.data.quakes.first { $0.id == id }?.point
        case .incident(let id): return model.data.incidents.first { $0.id == id }?.point
        case .channel(let id): return model.data.channels.first { $0.id == id }?.point
        case .camera(let id): return model.data.cameras.first { $0.id == id }?.point
        case .aircraft(let hex):
            if let mo = planeMotions[hex] { return mo.position(at: now) }
            return model.flights.aircraft(hex)?.point
        }
    }

    // MARK: hit testing

    func select(at point: CGPoint) -> Selection? {
        guard let mapView else { return nil }
        let rect = CGRect(x: point.x - 18, y: point.y - 18, width: 36, height: 36)
        // Never pick something on the far side of the globe.
        let feats = mapView.visibleFeatures(in: rect, styleLayerIdentifiers: Self.tappable)
            .filter { !mapView.isCoordinateOccluded($0.coordinate) }
        // Prefer the feature nearest to the finger.
        let sorted = feats.sorted {
            let a = mapView.convert($0.coordinate, toPointTo: mapView), b = mapView.convert($1.coordinate, toPointTo: mapView)
            return hypot(a.x - point.x, a.y - point.y) < hypot(b.x - point.x, b.y - point.y)
        }
        for f in sorted {
            if let count = f.attribute(forKey: "point_count") as? Int, count > 0 {
                // Tap on a cluster: zoom in toward it instead of selecting.
                mapView.setCenter(f.coordinate, zoomLevel: min(mapView.zoomLevel + 2.5, 6), animated: true)
                return nil
            }
            guard let kind = f.attribute(forKey: "k") as? String, let id = f.attribute(forKey: "id") else { continue }
            switch kind {
            case "v": if let m = (id as? Int) ?? Int("\(id)") { return .vessel(m) }
            case "s": if let n = (id as? Int) ?? Int("\(id)") { return .satellite(n) }
            case "q": return .quake("\(id)")
            case "i": return .incident("\(id)")
            case "n": return .channel("\(id)")
            case "c": return .camera("\(id)")
            case "a": return .aircraft("\(id)")
            default: continue
            }
        }
        return nil
    }

    func tearDown() {
        displayLink?.invalidate()
        displayLink = nil
    }
}

/// Breaks the CADisplayLink → target retain cycle.
private final class DisplayLinkProxy: NSObject {
    weak var renderer: MapRenderer?
    init(_ r: MapRenderer) { renderer = r }
    @objc func tick(_ link: CADisplayLink) { MainActor.assumeIsolated { renderer?.tick(link) } }
}

extension GeoBounds {
    init(_ b: MLNCoordinateBounds) {
        self.init(south: b.sw.latitude, west: b.sw.longitude, north: b.ne.latitude, east: b.ne.longitude)
    }
}
