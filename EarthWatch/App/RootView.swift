// OiOi Earth Watch · root layout. iPhone: map + glass drawer + floating card.
// iPad / wide landscape: map + leading glass sidebar (split), card floats beside it.
// Copyright (c) 2026 Lixin Yin. MIT License.

import SwiftUI
import EarthWatchCore

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var hSize

    var body: some View {
        @Bindable var model = model
        GeometryReader { geo in
            let wide = hSize == .regular && geo.size.width > 700
            ZStack(alignment: .top) {
                MapContainer()
                    .ignoresSafeArea()
                    .accessibilityLabel(L("a11y.map"))
                    .accessibilityHint(L("a11y.map.hint"))

                if wide {
                    HStack(alignment: .top, spacing: 12) {
                        SidebarView()
                            .frame(width: 380)
                            .padding(.leading, 12)
                        Spacer(minLength: 0)
                        VStack(spacing: 12) {
                            MapControls()
                            Spacer()
                        }
                        .padding(.trailing, 16)
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 12)
                } else {
                    VStack(spacing: 0) {
                        HStack(alignment: .top) {
                            TopBar()
                            Spacer(minLength: 8)
                            MapControls()
                        }
                        .padding(.horizontal, DS.Spacing.page)
                        .padding(.top, 4)
                        Spacer()
                    }
                    DrawerView()
                }

                if let sel = model.selection {
                    DetailCard(selection: sel)
                        .frame(maxWidth: wide ? 420 : .infinity)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: wide ? .bottomTrailing : .bottom)
                        .padding(wide ? 16 : 8)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .id(sel.id)
                        .zIndex(10)
                }
            }
            .animation(DS.Motion.card, value: model.selection)
        }
        .sheet(isPresented: $model.showLayers) { LayersPanel().presentationDetents([.large]).presentationBackground(.clear) }
        .sheet(isPresented: $model.showSearch) { SearchView().presentationDetents([.large]) }
        .sheet(isPresented: $model.showSaved) { SavedView().presentationDetents([.medium, .large]) }
        .sheet(isPresented: $model.showSettings) { SettingsView().presentationDetents([.large]) }
        .environment(\.layoutDirection, AppLanguages.isRTL(Bundle.main.preferredLocalizations.first ?? "en") ? .rightToLeft : .leftToRight)
    }
}
