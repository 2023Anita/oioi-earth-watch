// OiOi Earth Watch · saved items: favourites and watched regions (on this device only, no account).
// Copyright (c) 2026 Lixin Yin. MIT License.

import SwiftUI
import EarthWatchCore

struct SavedView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var addingRegion = false

    var body: some View {
        let lib = model.library
        NavigationStack {
            List {
                Section {
                    if lib.favorites.isEmpty {
                        Text(L("favorites.empty")).foregroundStyle(DS.Colors.text3)
                    }
                    ForEach(lib.favorites) { f in
                        Button {
                            model.showSaved = false
                            if f.kind == .aircraft { model.openFlightFavorite(f); return }
                            if let lat = f.lat, let lon = f.lon { model.fly(to: GeoPoint(lat: lat, lon: lon), zoom: 7) }
                            model.selection = selection(for: f)
                        } label: { Label(f.title, systemImage: f.kind == .aircraft ? "airplane" : "star.fill").lineLimit(1) }
                    }
                    .onDelete { idx in for i in idx.sorted(by: >) { lib.removeFavorite(lib.favorites[i]) } }
                } header: { Text(L("favorites.title")) }

                Section {
                    ForEach(lib.regions) { r in
                        let recent = lib.recentQuakes(in: r, from: model.data.quakes)
                        Button {
                            let b = r.bounds
                            let span = max(b.north - b.south, abs(GeoMath.lonDelta(b.west, b.east)), 0.5)
                            model.layers.set(.earthquakes, true)
                            model.fly(to: b.center, zoom: max(1, min(10, log2(360 / span))))
                            model.showSaved = false
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.name).foregroundStyle(DS.Colors.text)
                                if let m = r.minQuakeMag {
                                    Text(LF("regions.alertAbove", Fmt.magnitude(m))).font(.system(size: 12.5)).foregroundStyle(DS.Colors.text3)
                                }
                                Text(LF("regions.recent", recent.count))
                                    .font(.system(size: 12.5, weight: recent.isEmpty ? .regular : .semibold))
                                    .foregroundStyle(recent.isEmpty ? DS.Colors.text3 : Color(hex: "#FF9A5C"))
                            }
                        }
                    }
                    .onDelete { idx in for i in idx.sorted(by: >) { lib.removeRegion(lib.regions[i]) } }
                    Button { addingRegion = true } label: { Label(L("regions.addCurrent"), systemImage: "plus.viewfinder") }
                } header: { Text(L("regions.title")) } footer: { Text(L("regions.footer")) }

                Section {
                    Label(L("saved.onDevice"), systemImage: "iphone")
                        .font(.system(size: 12.5)).foregroundStyle(DS.Colors.text3)
                }
                .listRowBackground(Color.clear)
            }
            .scrollContentBackground(.hidden)
            .background(Color(hex: "#070B12").ignoresSafeArea())
            .navigationTitle(L("saved.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("common.close")) { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink { SettingsList() } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel(L("settings.title"))
                }
            }
            .sheet(isPresented: $addingRegion) { AddRegionView().presentationDetents([.medium]).appLanguage() }
        }
    }

    private func selection(for f: Favorite) -> Selection? {
        switch f.kind {
        case .vessel: return Int(f.refId).map(Selection.vessel)
        case .satellite: return Int(f.refId).map(Selection.satellite)
        case .camera: return .camera(f.refId)
        case .channel: return .channel(f.refId)
        case .quake: return .quake(f.refId)
        case .incident: return .incident(f.refId)
        case .aircraft, .place: return nil
        }
    }
}

struct AddRegionView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var minMag = 5.0

    var body: some View {
        NavigationStack {
            Form {
                Section { TextField(L("regions.name.placeholder"), text: $name) } footer: { Text(L("regions.usesView")) }
                Section(L("regions.minMagnitude")) {
                    Stepper(value: $minMag, in: 3...8, step: 0.5) { Text(Fmt.magnitude(minMag)).monospacedDigit() }
                }
            }
            .navigationTitle(L("regions.new"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("common.cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("common.save")) {
                        let cam = model.savedCamera
                        let span = 360 / pow(2, (cam?.zoom ?? 2)) // approx visible degrees
                        let c = GeoPoint(lat: cam?.lat ?? 0, lon: cam?.lon ?? 0)
                        let b = GeoBounds(south: max(-90, c.lat - span / 2), west: c.lon - span / 2, north: min(90, c.lat + span / 2), east: c.lon + span / 2)
                        let r = WatchRegion(name: name.isEmpty ? L("regions.defaultName") : name, bounds: b, minQuakeMag: minMag)
                        model.library.addRegion(r)
                        Haptics.success()
                        dismiss()
                    }
                }
            }
        }
    }
}
