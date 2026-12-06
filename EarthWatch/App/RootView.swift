// OiOi Earth Watch · root layout. iPhone: map + quick chips + glass drawer + floating card.
// iPad / wide landscape: map + leading glass sidebar (split), chips over the map, card floats beside it.
// Copyright (c) 2026 Lixin Yin. MIT License.

import SwiftUI
import UIKit
import EarthWatchCore

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var topHeight: CGFloat = 0
    @State private var drawerHeight: CGFloat = 0

    var body: some View {
        @Bindable var model = model
        GeometryReader { geo in
            let wide = hSize == .regular && geo.size.width > 700
            ZStack(alignment: .top) {
                MapContainer()
                    .ignoresSafeArea()
                    .accessibilityLabel(L("a11y.map"))
                    .accessibilityHint(L("a11y.map.hint"))

                if !model.mapReady { MapLaunchPlaceholder().transition(.opacity).zIndex(30) }

                if wide {
                    HStack(alignment: .top, spacing: 12) {
                        SidebarView()
                            .frame(width: 380)
                            .padding(.leading, 12)
                        VStack(alignment: .leading, spacing: 10) {
                            QuickLayerChips()
                            MapNoticeBanner().frame(maxWidth: 460)
                            Spacer()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        MapControls()
                            .padding(.trailing, 16)
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 12)
                } else {
                    VStack(spacing: 0) {
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 10) {
                                VStack(alignment: .leading, spacing: 10) {
                                    TopBar()
                                    QuickLayerChips()
                                }
                                .reportHeight(OverlayTopKey.self)
                                MapNoticeBanner()
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            MapControls()
                        }
                        .padding(.horizontal, DS.Spacing.page)
                        .padding(.top, 4)
                        Spacer()
                    }
                    DrawerView()
                }

                if let sel = model.selection {
                    VStack(spacing: 8) {
                        if model.selectionOccluded { OccludedPill() }
                        DetailCard(selection: sel)
                            .id(sel.id)
                    }
                    .frame(maxWidth: wide ? 420 : .infinity)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: wide ? .bottomTrailing : .bottom)
                    .padding(wide ? 16 : 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(10)
                }

                if model.showOnboarding {
                    OnboardingView()
                        .transition(.opacity)
                        .zIndex(40)
                }
            }
            .animation(DS.Motion.card, value: model.selection)
            .animation(DS.Motion.gentle, value: model.selectionOccluded)
            .onPreferenceChange(OverlayTopKey.self) { h in
                topHeight = h
                updateInsets(wide: wide, safe: geo.safeAreaInsets)
            }
            .onPreferenceChange(DrawerHeightKey.self) { h in
                drawerHeight = h
                updateInsets(wide: wide, safe: geo.safeAreaInsets)
            }
            .onChange(of: wide) { _, w in updateInsets(wide: w, safe: geo.safeAreaInsets) }
            // In-app language switch: the sidebar moves to the other side in RTL.
            .onChange(of: AppLanguage.shared.code) { _, _ in updateInsets(wide: wide, safe: geo.safeAreaInsets) }
            .onAppear { updateInsets(wide: wide, safe: geo.safeAreaInsets) }
        }
        .sheet(isPresented: $model.showLayers) { LayersPanel().presentationDetents([.large]).presentationBackground(.clear) }
        .sheet(isPresented: $model.showSearch) { SearchView().presentationDetents([.large]) }
        .sheet(isPresented: $model.showSaved) { SavedView().presentationDetents([.medium, .large]) }
        .sheet(isPresented: $model.showSettings) { SettingsView().presentationDetents([.large]) }
        .onChange(of: model.location.state) { _, s in
            if s == .denied { model.show(.locationDenied); model.location.clearError() }
            if s == .failed { model.show(.locationFailed); model.location.clearError() }
        }
        .task {
            // Never leave the launch placeholder up if the style is slow (offline cold start).
            try? await Task.sleep(for: .seconds(8))
            if !model.mapReady { withAnimation(DS.Motion.gentle) { model.mapReady = true } }
        }
        // Settings › Language (AppLanguage) applies at once: locale for dates/digits, RTL for ar/he.
        .environment(\.locale, AppLanguage.shared.locale)
        .environment(\.layoutDirection, AppLanguage.shared.isRTL ? .rightToLeft : .leftToRight)
    }

    /// The map centres the globe in the space the panels leave free (map coordinates ignore the safe area).
    private func updateInsets(wide: Bool, safe: EdgeInsets) {
        let insets: UIEdgeInsets
        if wide {
            // Sidebar on the leading side (mirrored in RTL), chips across the top.
            let rtl = AppLanguage.shared.isRTL
            let side: CGFloat = 12 + 380 + 12
            insets = UIEdgeInsets(top: safe.top + 50, left: rtl ? 0 : side, bottom: safe.bottom, right: rtl ? side : 64)
        } else {
            insets = UIEdgeInsets(top: safe.top + 4 + topHeight, left: 0, bottom: safe.bottom + drawerHeight, right: 0)
        }
        if model.mapInsets != insets { model.mapInsets = insets }
    }
}

/// Height of the top overlay (brand bar + chips) and of the iPhone drawer, measured for the map insets.
struct OverlayTopKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct DrawerHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

extension View {
    func reportHeight<K: PreferenceKey>(_ key: K.Type) -> some View where K.Value == CGFloat {
        background(GeometryReader { g in Color.clear.preference(key: key, value: g.size.height) })
    }
}

/// One notice over the map, most important first: a short toast, else why an enabled layer is empty
/// (with a one-tap fix where there is one), else the aircraft allowance being slowed.
struct MapNoticeBanner: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if let t = model.toast {
                toast(t).id("t-\(String(describing: t))")
            } else if let h = model.layerHint {
                hint(h).id("h-\(String(describing: h))")
            } else if model.flights.notice == .quotaLow {
                bubble(symbol: "tortoise.fill", text: L("flights.notice.quotaLow"), action: nil, close: nil).id("q")
            }
        }
        .transition(.move(edge: .top).combined(with: .opacity))
        .animation(DS.Motion.gentle, value: model.toast)
        .animation(DS.Motion.gentle, value: model.layerHint)
        .dynamicTypeSize(...DS.TypeCap.controls)
    }

    private func toast(_ t: Toast) -> some View {
        switch t {
        case .globeFellBack:
            return bubble(symbol: "globe", text: L("toast.globeFellBack"), action: nil, close: { model.toast = nil })
        case .locationDenied:
            return bubble(symbol: "location.slash", text: L("toast.locationDenied"), action: {
                if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) }
            }, close: { model.toast = nil })
        case .locationFailed:
            return bubble(symbol: "location.slash", text: L("toast.locationFailed"), action: nil, close: { model.toast = nil })
        case .flightNotFound(let name):
            return bubble(symbol: "airplane", text: LF("toast.flightNotFound", name), action: nil, close: { model.toast = nil })
        }
    }

    private func hint(_ h: LayerHint) -> some View {
        let text: String
        if case .offline(let id) = h { text = LF("hint.offline", L(LayerCatalog.spec(id).titleKey)) } else { text = L(h.key) }
        return bubble(symbol: symbol(h), text: text, action: h.actionable ? { model.perform(h) } : nil, close: { model.dismiss(h) })
    }

    private func symbol(_ h: LayerHint) -> String {
        switch h {
        case .shipsBalticOnly: return "ferry.fill"
        case .aircraftZoomIn, .camerasZoomIn: return "plus.magnifyingglass"
        case .aircraftQuotaOut: return "moon.zzz.fill"
        case .aircraftBusy: return "hourglass"
        case .satellitesUnavailable: return "dot.radiowaves.left.and.right"
        case .offline: return "wifi.exclamationmark"
        }
    }

    private func bubble(symbol: String, text: String, action: (() -> Void)?, close: (() -> Void)?) -> some View {
        HStack(spacing: 8) {
            Button { action?() } label: {
                HStack(spacing: 8) {
                    Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(hex: "#FFCF6E"))
                    Text(text).font(.system(size: 12.5, weight: .medium)).lineLimit(2).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if action != nil {
                        Image(systemName: "chevron.forward").font(.system(size: 11, weight: .bold)).foregroundStyle(DS.Colors.cyan)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(action == nil)
            if let close {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(DS.Colors.text3)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("common.close"))
            }
        }
        .padding(.leading, 12).padding(.trailing, close == nil ? 12 : 4).padding(.vertical, 7)
        .glass(18, interactive: action != nil)
        .accessibilityElement(children: .contain)
    }
}

/// The selected object went round the far side of the globe: one tap turns the planet back to it.
struct OccludedPill: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Button { model.turnToSelection() } label: {
            Label(L("map.occluded"), systemImage: "arrow.uturn.backward.circle")
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 14).frame(height: 34)
                .glass(17, interactive: true)
        }
        .buttonStyle(.plain)
        .transition(.opacity.combined(with: .scale(scale: 0.9)))
    }
}

/// Shown until the map style has loaded: a softly breathing planet instead of a blank screen.
struct MapLaunchPlaceholder: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathe = false

    var body: some View {
        ZStack {
            DS.Colors.ink.ignoresSafeArea()
            Circle()
                .fill(RadialGradient(colors: [Color(hex: "#123150"), Color(hex: "#071425"), Color(hex: "#03060C")],
                                     center: .init(x: 0.38, y: 0.35), startRadius: 4, endRadius: 190))
                .frame(width: 300, height: 300)
                .overlay(Circle().strokeBorder(Color(hex: "#5FE3F0").opacity(0.25), lineWidth: 1))
                .shadow(color: Color(hex: "#5FE3F0").opacity(breathe ? 0.35 : 0.12), radius: breathe ? 40 : 18)
                .scaleEffect(breathe ? 1.0 : 0.97)
                .shimmering()
            VStack {
                Spacer()
                ProgressView().tint(.white.opacity(0.7)).padding(.bottom, 120)
            }
        }
        .accessibilityLabel(L("layers.status.loading"))
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { breathe = true }
        }
        .allowsHitTesting(false)
    }
}
