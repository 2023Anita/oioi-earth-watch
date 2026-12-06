// OiOi Earth Watch · layer panel (ios-design/v1/screens/03 + 04 RTL).
// Copyright (c) 2026 Lixin Yin. MIT License.

import SwiftUI
import EarthWatchCore

struct LayersPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var filter: LayerFilter = .all

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("layers.title")).font(.system(size: 28, weight: .bold))
                    Text(LF("layers.onCount", model.layers.primaryOnCount(serverEnabled: model.data.serverEnabled), LayerCatalog.primary(serverEnabled: model.data.serverEnabled).count))
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(DS.Colors.text3)
                        .contentTransition(.numericText())
                }
                Spacer()
                Button(L("common.done")) { dismiss() }
                    .font(.system(size: 15.5, weight: .semibold)).foregroundStyle(DS.Colors.onCyan)
                    .padding(.horizontal, 18).frame(height: 38)
                    .background(Capsule().fill(LinearGradient(colors: [Color(hex: "#8FF3FA"), Color(hex: "#45D6E6")], startPoint: .top, endPoint: .bottom)))
            }
            .padding(.horizontal, 4).padding(.top, 18)

            Picker(L("layers.filter.label"), selection: $filter) {
                ForEach(LayerFilter.allCases, id: \.self) { Text(L($0.titleKey)).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.top, 12)
            .onChange(of: filter) { _, _ in Haptics.select() }

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(LayerGroup.allCases, id: \.self) { group in
                        let rows = LayerCatalog.layers(in: group).filter { LayerCatalog.visible($0, filter: filter) && (model.data.serverEnabled || !LayerCatalog.serverOnly.contains($0.id)) }
                        if !rows.isEmpty {
                            Text(L(group.titleKey)).font(.system(size: 12, weight: .semibold)).foregroundStyle(DS.Colors.text3)
                                .textCase(.uppercase).padding(.horizontal, 8).padding(.top, 14).padding(.bottom, 6)
                            VStack(spacing: 0) {
                                ForEach(Array(rows.enumerated()), id: \.element.id) { i, spec in
                                    if i > 0 { Divider().overlay(Color.white.opacity(0.09)).padding(.leading, 55) }
                                    LayerRow(spec: spec)
                                }
                            }
                            .tileBackground(DS.Radius.row)
                        }
                    }
                    Text(L("layers.note")).font(.system(size: 12)).foregroundStyle(DS.Colors.text3)
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 14)
                    Text(L("flights.layerNote")).font(.system(size: 12)).foregroundStyle(DS.Colors.text3)
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 6).padding(.bottom, 30)
                }
                .animation(DS.Motion.snappy, value: filter)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.horizontal, DS.Spacing.page)
        .background(Color(hex: "#0A0E16").opacity(0.4).ignoresSafeArea())
        .glass(38)
        .dynamicTypeSize(...DS.TypeCap.body)
    }
}

struct LayerRow: View {
    @Environment(AppModel.self) private var model
    let spec: LayerSpec

    var body: some View {
        let parentOff = spec.parent.map { !model.layers.isOn($0) } ?? false
        let status = model.data.status[spec.id]
        HStack(spacing: 12) {
            Image(systemName: spec.symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color(hex: spec.color))
                .frame(width: 32, height: 32).background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: spec.color).opacity(0.13)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(L(spec.titleKey)).font(.system(size: 15.5, weight: .medium)).lineLimit(1)
                Text(subtitle(status)).font(.system(size: 12)).foregroundStyle(DS.Colors.text3).lineLimit(1)
            }
            Spacer(minLength: 4)
            if let n = count, model.layers.isOn(spec.id) {
                Text(Fmt.int(n)).font(.system(size: 13.5, weight: .medium)).foregroundStyle(DS.Colors.text2).monospacedDigit()
                    .contentTransition(.numericText())
            }
            Toggle(isOn: Binding(get: { model.layers.isOn(spec.id) }, set: { _ in model.toggle(spec.id) })) { EmptyView() }
                .labelsHidden().tint(Color(hex: "#2FCFC3"))
                .accessibilityLabel(L(spec.titleKey))
        }
        .padding(.leading, spec.parent == nil ? 11 : 32).padding(.trailing, 14)
        .frame(minHeight: 52)
        .opacity(parentOff ? 0.45 : 1)
        .dynamicTypeSize(...DS.TypeCap.controls)
    }

    private func subtitle(_ s: LayerStatus?) -> String {
        if spec.id == .flights, model.layers.isOn(.flights) {
            let f = model.flights
            if let n = f.notice { return L(n.key) }
            if f.nearbyFailed { return L("layers.status.offline") }
            if f.nearbyUpdatedAt == nil { return L("layers.status.loading") }
        }
        if let s, s.failed { return L("layers.status.offline") }
        if let s, s.isLoading, s.updatedAt == nil { return L("layers.status.loading") }
        return L(spec.subtitleKey)
    }

    private var count: Int? {
        let d = model.data
        switch spec.id {
        case .maritime: return d.shipCountFresh
        case .sdk_naval: return d.naval.count
        case .satellites: return d.satelliteCount
        case .earthquakes: return d.quakes.count
        case .global_incidents: return d.incidents.count
        case .live_news: return d.channels.count
        case .cctv: return d.cameras.count
        case .flights: return model.flights.nearby.count
        default: return nil
        }
    }
}
