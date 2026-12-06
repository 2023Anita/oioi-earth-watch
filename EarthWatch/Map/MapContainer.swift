// OiOi Earth Watch · SwiftUI wrapper around MLNMapView.
// Copyright (c) 2026 Lixin Yin. MIT License.
//
// Map gestures are never mirrored in RTL languages (Arabic/Hebrew): the map is geography,
// so the view is forced left-to-right while the UI around it mirrors.
//
// Globe (build 7, MapLibre 2026.11.2-globe): the style's "projection" decides globe or flat; the
// renderer spins the globe slowly while idle, any touch stops it, and a frame-rate watchdog falls
// back to the flat map when the device cannot keep the globe smooth.

import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import MapLibre
import EarthWatchCore

struct MapContainer: UIViewRepresentable {
    @Environment(AppModel.self) private var model

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> MLNMapView {
        let lang = AppLanguage.shared.code
        context.coordinator.language = lang
        let map = MLNMapView(frame: .zero, styleURL: MapStyle.fileURL(projection: model.projection, language: lang))
        map.semanticContentAttribute = .forceLeftToRight
        map.backgroundColor = UIColor(hex: "#03060C")
        map.delegate = context.coordinator
        map.logoView.isHidden = true                // attribution stays reachable (About + "i" button)
        map.attributionButtonPosition = .bottomRight
        map.compassView.isHidden = true             // our own compass button in the control stack
        map.showsScale = false
        map.isPitchEnabled = true
        map.maximumZoomLevel = 16
        map.minimumZoomLevel = 0.6
        map.automaticallyAdjustsContentInset = false
        map.anchorRotateOrZoomGesturesToCenterCoordinate = false

        if let c = LaunchOptions.current.camera {
            map.setCenter(CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon), zoomLevel: c.zoom, animated: false)
        } else if let c = model.savedCamera {
            map.setCenter(CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon), zoomLevel: c.zoom, direction: c.bearing, animated: false)
        } else {
            map.setCenter(CLLocationCoordinate2D(latitude: 28, longitude: 100), zoomLevel: 1.45, animated: false)
        }

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        for g in map.gestureRecognizers ?? [] where g is UITapGestureRecognizer { tap.require(toFail: g) }
        map.addGestureRecognizer(tap)
        // Any finger on the map stops the idle spin at once (before a pan is even recognised).
        let touch = TouchDownRecognizer { [weak coordinator = context.coordinator] in coordinator?.touched() }
        touch.delegate = context.coordinator
        map.addGestureRecognizer(touch)

        context.coordinator.attach(map)
        return map
    }

    func updateUIView(_ map: MLNMapView, context: Context) {
        let c = context.coordinator
        // Observation tracking: touching these here re-runs updateUIView when they change.
        _ = model.data.versions
        _ = model.layers
        _ = model.flights.version
        _ = model.selection
        c.renderer?.sync()
        c.renderer?.applyFramePlan()
        c.renderer?.updateSelectionTrack()

        // Projection or in-app language changed: reload the style (map labels follow the language).
        let lang = AppLanguage.shared.code
        if c.projection != model.projection || c.language != lang {
            if c.projection != model.projection { c.frameMonitor.reset() }
            c.projection = model.projection
            c.language = lang
            map.styleURL = MapStyle.fileURL(projection: model.projection, language: lang)
        }
        let insets = model.mapInsets
        if c.appliedInsets != insets {
            c.appliedInsets = insets
            map.setContentInset(insets, animated: c.styleReady, completionHandler: nil)
        }
        if map.showsUserLocation != model.location.showsPuck {
            map.showsUserLocation = model.location.showsPuck
        }
        if let req = model.cameraRequest, req != c.lastRequest {
            c.lastRequest = req
            c.fly(map, to: req)
        }
    }

    static func dismantleUIView(_ map: MLNMapView, coordinator: Coordinator) {
        coordinator.renderer?.tearDown()
    }

    @MainActor
    final class Coordinator: NSObject, @preconcurrency MLNMapViewDelegate, UIGestureRecognizerDelegate {
        let model: AppModel
        var renderer: MapRenderer?
        var projection: Projection
        var lastRequest: CameraRequest?
        var frameMonitor = FrameRateMonitor()
        private weak var map: MLNMapView?
        private(set) var flying = false
        private(set) var styleReady = false
        var appliedInsets = UIEdgeInsets.zero
        var language = ""
        private var lastCameraPush: CFTimeInterval = 0
        private var lastCameraSave: CFTimeInterval = 0

        init(model: AppModel) {
            self.model = model
            projection = model.projection
        }

        func attach(_ map: MLNMapView) {
            self.map = map
            renderer = MapRenderer(mapView: map, model: model)
        }

        func touched() {
            model.noteActivity()
            renderer?.stopSpin()
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        // MARK: style

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            renderer?.styleDidLoad(style)
            styleReady = true
            model.styleLoaded(projection)
            pushCamera(mapView, force: true)
        }

        func mapViewDidFailLoadingMap(_ mapView: MLNMapView, withError error: Error) {
            model.styleFailed(error.localizedDescription)
        }

        // MARK: camera

        func mapView(_ mapView: MLNMapView, regionWillChangeWith reason: MLNCameraChangeReason, animated: Bool) {
            if reason.contains(.gesturePan) || reason.contains(.gesturePinch) || reason.contains(.gestureRotate)
                || reason.contains(.gestureZoomIn) || reason.contains(.gestureZoomOut) || reason.contains(.gestureTilt)
                || reason.contains(.gestureOneFingerZoom) {
                model.setInteracting(true)
                model.followSelection = false
                renderer?.stopSpin()
            }
        }

        func mapView(_ mapView: MLNMapView, regionDidChangeWith reason: MLNCameraChangeReason, animated: Bool) {
            model.setInteracting(false)
            // The spin and the follow camera move the map every frame: push the viewport at most once a
            // second then (and save the camera every few seconds) instead of on every frame.
            let programmatic = (renderer?.isSpinning ?? false) || model.followSelection
            pushCamera(mapView, force: !programmatic)
            if flying { flying = false; Haptics.arrive() }
        }

        private func pushCamera(_ mapView: MLNMapView, force: Bool) {
            let now = CACurrentMediaTime()
            guard force || now - lastCameraPush > 1 else { return }
            lastCameraPush = now
            var bounds = GeoBounds(mapView.visibleCoordinateBounds)
            if ![bounds.south, bounds.north, bounds.west, bounds.east].allSatisfy(\.isFinite) { bounds = .world }
            let c = mapView.centerCoordinate
            model.cameraChanged(center: GeoPoint(lat: c.latitude, lon: c.longitude), zoom: mapView.zoomLevel, bounds: bounds)
            model.data.setViewport(bounds)
            model.flights.setViewport(bounds)
            if force || now - lastCameraSave > 5 {
                lastCameraSave = now
                model.savedCamera = .init(lat: c.latitude, lon: c.longitude, zoom: mapView.zoomLevel, bearing: mapView.direction)
            }
        }

        // MARK: frame-rate watchdog (globe only)

        func mapViewDidFinishRenderingFrame(_ mapView: MLNMapView, fullyRendered: Bool) {
            guard projection == .globe, model.projection == .globe, model.globeWatchdogEnabled else { return }
            let moving = model.conditions.isInteracting || (renderer?.isSpinning ?? false) || flying
            if frameMonitor.frame(at: CACurrentMediaTime(), moving: moving) {
                model.globeTooSlow()
            }
        }

        // MARK: taps

        @objc func handleTap(_ g: UITapGestureRecognizer) {
            guard let map = g.view as? MLNMapView, let r = renderer else { return }
            model.selectFromMap(r.select(at: g.location(in: map)))
        }

        func fly(_ map: MLNMapView, to req: CameraRequest) {
            renderer?.stopSpin()
            flying = true
            let target = CLLocationCoordinate2D(latitude: req.center.lat, longitude: req.center.lon)
            if model.conditions.reduceMotion {
                map.setCenter(target, zoomLevel: req.zoom, direction: req.resetNorth ? 0 : map.direction, animated: false)
                flying = false
                return
            }
            let cam = MLNMapCamera(lookingAtCenter: target, altitude: altitude(forZoom: req.zoom, at: req.center.lat, map: map),
                                   pitch: req.resetNorth ? 0 : map.camera.pitch, heading: req.resetNorth ? 0 : map.camera.heading)
            map.fly(to: cam, withDuration: 1.1, peakAltitude: -1, completionHandler: nil)
        }

        /// Approximate camera altitude for a zoom level at a latitude (MapLibre uses altitude for fly-to).
        private func altitude(forZoom z: Double, at lat: Double, map: MLNMapView) -> CLLocationDistance {
            let metersPerPixel = 156543.03392 * cos(lat * .pi / 180) / pow(2, z)
            let visibleMeters = metersPerPixel * Double(max(map.bounds.height, 1))
            return visibleMeters / (2 * tan(Double.pi / 12)) // 30° vertical FOV
        }
    }
}

/// Reports the first finger down and immediately fails, so it never blocks the map's own gestures.
final class TouchDownRecognizer: UIGestureRecognizer {
    private let onTouch: () -> Void

    init(_ onTouch: @escaping () -> Void) {
        self.onTouch = onTouch
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onTouch()
        state = .failed
    }
}
