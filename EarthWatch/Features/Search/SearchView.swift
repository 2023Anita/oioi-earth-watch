// OiOi Earth Watch · search across vessels, satellites, quakes, cameras, channels, favourites and places.
// Copyright (c) 2026 Lixin Yin. MIT License.

import SwiftUI
import MapKit
import EarthWatchCore

struct SearchView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [SearchItem] = []
    @State private var places: [SearchItem] = []
    @State private var index: [SearchItem] = []
    @FocusState private var focused: Bool
    @State private var flightState: FlightSearchState = .idle

    enum FlightSearchState: Equatable { case idle, searching, message(String) }

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    if !model.library.favorites.isEmpty {
                        Section(L("favorites.title")) {
                            ForEach(model.library.favorites) { f in
                                row(SearchItem(id: f.refId, kind: f.kind, title: f.title, subtitle: nil,
                                               point: f.lat.flatMap { lat in f.lon.map { GeoPoint(lat: lat, lon: $0) } }))
                            }
                        }
                    }
                    Section { Text(L("search.hint")).foregroundStyle(DS.Colors.text3).font(.system(size: 14)) }
                } else {
                    if FlightQuery.looksLikeFlight(query) { flightSection }
                    if !results.isEmpty { Section(L("search.section.live")) { ForEach(results) { row($0) } } }
                    if !places.isEmpty { Section(L("search.section.places")) { ForEach(places) { row($0) } } }
                    if results.isEmpty && places.isEmpty && !FlightQuery.looksLikeFlight(query) {
                        ContentUnavailableView.search(text: query)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color(hex: "#070B12"))
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: L("search.placeholder"))
            .searchFocusedIfAvailable($focused)
            .onSubmit(of: .search) { if FlightQuery.looksLikeFlight(query) { findFlight() } }
            .onChange(of: query) { _, _ in if flightState != .searching { flightState = .idle } }
            .navigationTitle(L("search.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("common.close")) { dismiss() } } }
            .task { index = model.data.searchItems() + model.flights.searchItems(); focused = true }
            .task(id: query) {
                try? await Task.sleep(for: .milliseconds(160))   // debounce
                guard !Task.isCancelled else { return }
                let q = query
                let idx = index
                results = await Task.detached { SearchRanker.rank(idx, query: q) }.value
                places = await geocode(q)
            }
        }
    }

    /// Live flight lookup on adsb.lol — runs only when asked (tap or Return), so typing costs no allowance.
    private var flightSection: some View {
        Section {
            Button(action: findFlight) {
                HStack(spacing: 12) {
                    Image(systemName: "airplane").foregroundStyle(Color(hex: "#FFCF6E")).frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LF("flights.search.find", query.trimmingCharacters(in: .whitespaces).uppercased())).lineLimit(1)
                        Text(L("flights.search.hint")).font(.system(size: 12.5)).foregroundStyle(DS.Colors.text3).lineLimit(2)
                    }
                    Spacer()
                    if flightState == .searching { ProgressView() }
                }
            }
            .disabled(flightState == .searching)
            .listRowBackground(Color.white.opacity(0.05))
            if case .message(let key) = flightState {
                Text(L(key)).font(.system(size: 13)).foregroundStyle(DS.Colors.text2)
                    .listRowBackground(Color.white.opacity(0.05))
            }
        } header: {
            Text(L("search.section.flights"))
        } footer: {
            Text(L("flights.attribution")).font(.system(size: 11.5)).foregroundStyle(DS.Colors.text3)
        }
    }

    private func findFlight() {
        guard flightState != .searching else { return }
        let q = query
        flightState = .searching
        Task {
            let r = await model.flights.lookup(q)
            switch r {
            case .found(let a):
                flightState = .idle
                Haptics.success()
                dismiss()
                model.trackAircraft(a)
            case .notFound: flightState = .message("flights.search.notFound")
            case .rateLimited: flightState = .message("flights.notice.rateLimited")
            case .quotaOut: flightState = .message("flights.notice.quotaOut")
            case .offline: flightState = .message("flights.search.offline")
            }
        }
    }

    private func row(_ item: SearchItem) -> some View {
        Button { open(item) } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol(item.kind)).foregroundStyle(DS.Colors.cyan).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).lineLimit(1)
                    if let s = item.subtitle { Text(s).font(.system(size: 12.5)).foregroundStyle(DS.Colors.text3).lineLimit(1) }
                }
                Spacer()
                Text(L("search.kind.\(item.kind.rawValue)")).font(.system(size: 11.5)).foregroundStyle(DS.Colors.text3)
            }
        }
        .listRowBackground(Color.white.opacity(0.05))
    }

    private func open(_ item: SearchItem) {
        dismiss()
        switch item.kind {
        case .vessel: if let m = Int(item.id) { model.layers.set(.maritime, true); model.selection = .vessel(m) }
        case .satellite: if let n = Int(item.id) { model.layers.set(.satellites, true); model.selection = .satellite(n) }
        case .aircraft: model.selection = .aircraft(item.id)
        case .quake: model.layers.set(.earthquakes, true); model.selection = .quake(item.id)
        case .incident: model.selection = .incident(item.id)
        case .camera: model.layers.set(.cctv, true); model.selection = .camera(item.id)
        case .channel: model.layers.set(.live_news, true); model.selection = .channel(item.id)
        case .place: break
        }
        if let p = item.point { model.fly(to: p, zoom: item.kind == .place ? 6 : 7) }
        else if case .satellite(let n)? = model.selection, let g = try? model.data.satellites?.entry(norad: n)?.propagator.geodetic(at: Date()) {
            model.fly(to: g.point, zoom: 3)
        }
    }

    /// Places via Apple's on-device-backed geocoder (no extra service, no key).
    private func geocode(_ q: String) async -> [SearchItem] {
        guard q.count >= 3 else { return [] }
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = q
        req.resultTypes = [.address, .pointOfInterest]
        guard let resp = try? await MKLocalSearch(request: req).start() else { return [] }
        return resp.mapItems.prefix(5).map { m in
            let c = m.placemark.coordinate
            return SearchItem(id: "\(c.latitude),\(c.longitude)", kind: .place, title: m.name ?? q,
                              subtitle: m.placemark.country, point: GeoPoint(lat: c.latitude, lon: c.longitude))
        }
    }

    private func symbol(_ k: SearchItem.Kind) -> String {
        switch k {
        case .vessel: return "ferry.fill"
        case .satellite: return "dot.radiowaves.left.and.right"
        case .aircraft: return "airplane"
        case .quake: return "waveform.path.ecg"
        case .incident: return "exclamationmark.triangle.fill"
        case .camera: return "video.fill"
        case .channel: return "dot.radiowaves.forward"
        case .place: return "mappin.and.ellipse"
        }
    }
}

extension View {
    /// `searchFocused` exists from iOS 18; on iOS 17 the field simply isn't focused automatically.
    @ViewBuilder
    func searchFocusedIfAvailable(_ binding: FocusState<Bool>.Binding) -> some View {
        if #available(iOS 18.0, *) {
            self.searchFocused(binding)
        } else {
            self
        }
    }
}
