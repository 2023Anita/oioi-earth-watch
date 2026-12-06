// OiOi Earth Watch · SwiftUI wrapper around MLNMapView.
// Copyright (c) 2026 Lixin Yin. MIT License.
//
// Map gestures are never mirrored in RTL languages (Arabic/Hebrew): the map is geography,
// so the view is forced left-to-right while the UI around it mirrors.

import SwiftUI
import MapLibre
import EarthWatchCore

struct MapContainer: UIViewRepresentable {
    @Environment(AppModel.self) private var model

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> MLNMapView {
        let lang = Bundle.main.preferredLocalizations.first ?? "en"
        let map = MLNMapView(frame: .zero, styleURL: MapStyle.fileURL(projection: model.projection, language: lang))
        map.semanticContentAttribute = .forceLeftToRight
        map.backgroundColor = UIColor(hex: "#03060C")
        map.delegate = context.coordinator
        map.logoView.isHidden = true                // attribution stays reachable (About + "i" button)
        map.attributionButtonPosition = .bottomLeft
        map.compassView.isHidden = true             // our own compass button in the control stack
        map.showsScale = false
        map.isPitchEnabled = true
        map.maximumZoomLevel = 16
        map.minimumZoomLevel = 0.6
        map.automaticallyAdjustsContentInset = false
        map.anchorRotateOrZoomGesturesToCenterCoordinate = false

        if let c = model.savedCamera {
            map.setCenter(CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon), zoomLevel: c.zoom, direction: c.bearing, animated: false)
        } else {
            map.setCenter(CLLocationCoordinate2D(latitude: 30, longitude: 60), zoomLevel: 1.2, animated: false)
        }

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        for g in map.gestureRecognizers ?? [] where g is UITapGestureRecognizer { tap.require(toFail: g) }
        map.addGestureRecognizer(tap)

        context.coordinator.attach(map)
        return map
    }

    func updateUIView(_ map: MLNMapView, context: Context) {
        let c = context.coordinator
        // Observation tracking: touching these here re-runs updateUIView when they change.
        _ = model.data.versions
        _ = model.layers
        _ = model.flights.version
        c.renderer?.sync()
        c.renderer?.applyFramePlan()
        c.renderer?.updateSelectionTrack()

        if c.projection != model.projection {
            c.projection = model.projection
            let lang = Bundle.main.preferredLocalizations.first ?? "en"
            map.styleURL = MapStyle.fileURL(projection: model.projection, language: lang)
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
    final class Coordinator: NSObject, MLNMapViewDelegate {
        let model: AppModel
        var renderer: MapRenderer?
        var projection: Projection
        var lastRequest: CameraRequest?
        private weak var map: MLNMapView?
        private var flying = false

        init(model: AppModel) {
            self.model = model
            projection = model.projection
        }

        func attach(_ map: MLNMapView) {
            self.map = map
            renderer = MapRenderer(mapView: map, model: model)
        }

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            renderer?.styleDidLoad(style)
            model.flights.setViewport(GeoBounds(mapView.visibleCoordinateBounds))
        }

        func mapView(_ mapView: MLNMapView, regionWillChangeWith reason: MLNCameraChangeReason, animated: Bool) {
            if reason.contains(.gesturePan) || reason.contains(.gesturePinch) || reason.contains(.gestureRotate) {
                model.setInteracting(true)
                model.followSelection = false
            }
        }

        func mapView(_ mapView: MLNMapView, regionDidChangeWith reason: MLNCameraChangeReason, animated: Bool) {
            model.setInteracting(false)
            model.data.setViewport(GeoBounds(mapView.visibleCoordinateBounds))
            model.flights.setViewport(GeoBounds(mapView.visibleCoordinateBounds))
            let c = mapView.centerCoordinate
            model.savedCamera = .init(lat: c.latitude, lon: c.longitude, zoom: mapView.zoomLevel, bearing: mapView.direction)
            if flying { flying = false; Haptics.arrive() }
        }

        @objc func handleTap(_ g: UITapGestureRecognizer) {
            guard let map = g.view as? MLNMapView, let r = renderer else { return }
            let sel = r.select(at: g.location(in: map))
            withAnimation(DS.Motion.card) { model.selection = sel }
        }

        func fly(_ map: MLNMapView, to req: CameraRequest) {
            flying = true
            let target = CLLocationCoordinate2D(latitude: req.center.lat, longitude: req.center.lon)
            if model.conditions.reduceMotion {
                map.setCenter(target, zoomLevel: req.zoom, animated: false)
                flying = false
                return
            }
            let cam = MLNMapCamera(lookingAtCenter: target, altitude: altitude(forZoom: req.zoom, map: map), pitch: map.camera.pitch, heading: map.camera.heading)
            map.fly(to: cam, withDuration: 1.1, peakAltitude: -1, completionHandler: nil)
        }

        /// Approximate camera altitude for a zoom level at the map's latitude (MapLibre uses altitude for fly-to).
        private func altitude(forZoom z: Double, map: MLNMapView) -> CLLocationDistance {
            let metersPerPixel = 156543.03392 * cos(map.centerCoordinate.latitude * .pi / 180) / pow(2, z)
            let visibleMeters = metersPerPixel * Double(map.bounds.height)
            return visibleMeters / (2 * tan(Double.pi / 12)) // 30° vertical FOV
        }
    }
}
