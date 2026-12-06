// OiOi Earth Watch · home: top bar, map controls, glass drawer (iPhone) / sidebar (iPad).
// Layout follows ios-design/v1/screens/01-globe-home.png.
// Copyright (c) 2026 Lixin Yin. MIT License.

import SwiftUI
import EarthWatchCore

struct TopBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            HStack(spacing: 10) {
                Image("BrandMark")
                    .resizable().frame(width: 36, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("app.name")).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 6) {
                        Circle().fill(anyStale ? DS.Colors.gold : DS.Colors.live).frame(width: 7, height: 7)
                            .shadow(color: (anyStale ? DS.Colors.gold : DS.Colors.live).opacity(0.8), radius: 4)
                        Text(anyStale ? L("status.cached") : L("status.live")).font(.system(size: 11, weight: .medium))
                        Text("·").foregroundStyle(DS.Colors.text3)
                        Text(Fmt.utcClock(ctx.date)).font(.system(size: 11, weight: .medium)).monospacedDigit()
                    }
                    .foregroundStyle(DS.Colors.text2)
                    .lineLimit(1)
                }
            }
            .padding(.leading, 7).padding(.trailing, 16)
            .frame(height: 48)
            .glass(24)
            .dynamicTypeSize(...DS.TypeCap.controls)
            .accessibilityElement(children: .combine)
        }
    }

    private var anyStale: Bool { model.data.status.values.contains { $0.isStale } }
}

struct MapControls: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 10) {
            VStack(spacing: 0) {
                if AppConfig.current.globeEnabled {
                    Button {
                        model.userSetProjection(model.projection == .globe ? .flat : .globe)
                    } label: {
                        Text(model.projection == .globe ? L("map.mode.3d") : L("map.mode.2d"))
                            .font(.system(size: 13, weight: .bold)).frame(width: 48, height: 46)
                            .contentTransition(.opacity)
                    }
                    .accessibilityLabel(model.projection == .globe ? L("a11y.switchTo2D") : L("a11y.switchTo3D"))
                    divider
                }
                control("square.3.layers.3d", label: L("layers.title")) { model.showLayers = true }
            }
            .controlStack()

            VStack(spacing: 0) {
                Button { model.showAircraftNearby() } label: {
                    Image(systemName: "airplane").font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(model.layers.isOn(.flights) ? Color(hex: "#FFCF6E") : .white.opacity(0.92))
                        .frame(width: 48, height: 46)
                }
                .accessibilityLabel(L("map.aircraft"))
                .accessibilityHint(L("map.aircraft.hint"))
                divider
                Button { model.locateMe() } label: {
                    Group {
                        if model.location.state == .locating || model.location.state == .asking {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: model.location.showsPuck ? "location.fill" : "location")
                                .font(.system(size: 17, weight: .medium))
                        }
                    }
                    .frame(width: 48, height: 46)
                }
                .accessibilityLabel(L("map.myLocation"))
                divider
                control("location.north.line", label: L("a11y.compass")) {
                    model.cameraRequest = CameraRequest(center: model.mapCenter, zoom: model.zoom, resetNorth: true)
                }
            }
            .controlStack()
        }
        .dynamicTypeSize(...DS.TypeCap.controls)
    }

    private var divider: some View { Divider().frame(width: 24).overlay(Color.white.opacity(0.18)) }

    private func control(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 18, weight: .medium)).frame(width: 48, height: 46)
        }
        .accessibilityLabel(label)
    }
}

private extension View {
    func controlStack() -> some View {
        self.foregroundStyle(.white.opacity(0.92))
            .padding(.vertical, 4)
            .frame(width: 48)
            .glass(24, interactive: true)
    }
}

/// Quick layer switches floating over the map: earthquakes, aircraft, satellites, ships, cameras, more.
struct QuickLayerChips: View {
    @Environment(AppModel.self) private var model
    static let ids: [LayerID] = [.earthquakes, .flights, .satellites, .maritime, .cctv]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Self.ids, id: \.self) { id in
                    QuickChip(spec: LayerCatalog.spec(id))
                }
                Button { model.showLayers = true } label: {
                    Image(systemName: "ellipsis").font(.system(size: 14, weight: .bold))
                        .frame(width: 36, height: 32)
                        .glass(16, interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("home.chip.more"))
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 2)
        }
        .dynamicTypeSize(...DS.TypeCap.controls)
    }
}

struct QuickChip: View {
    @Environment(AppModel.self) private var model
    let spec: LayerSpec

    var body: some View {
        let on = model.layers.isOn(spec.id)
        Button { model.toggle(spec.id) } label: {
            HStack(spacing: 5) {
                Image(systemName: spec.symbol).font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(on ? Color(hex: spec.color) : DS.Colors.text3)
                Text(L("chip.\(spec.id.rawValue)")).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    .foregroundStyle(on ? DS.Colors.text : DS.Colors.text2)
            }
            .padding(.leading, 9).padding(.trailing, 11).frame(height: 32)
            .background(Capsule().fill(on ? Color(hex: spec.color).opacity(0.18) : Color.clear))
            .overlay(Capsule().strokeBorder(on ? Color(hex: spec.color).opacity(0.55) : Color.white.opacity(0.08), lineWidth: 1))
            .glass(16, interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L(spec.titleKey))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityHint(on ? L("a11y.layer.on") : L("a11y.layer.off"))
        .animation(DS.Motion.snappy, value: on)
    }
}

/// The "Right now" content shared by the iPhone drawer and the iPad sidebar.
struct RightNowContent: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let d = model.data
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("home.rightNow")).font(.system(size: 15, weight: .semibold))
                Spacer()
                Text(Date().formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(Fmt.loc)))
                    .font(.system(size: 12.5, weight: .medium)).foregroundStyle(DS.Colors.text3)
            }
            .padding(.horizontal, 4).padding(.top, 16).padding(.bottom, 10)

            HStack(spacing: 8) {
                StatTile(symbol: "waveform.path.ecg", color: Color(hex: "#FF9A5C"), value: d.quakes.count, titleKey: "home.tile.quakes", subtitleKey: "home.tile.quakes.sub",
                         loading: d.quakes.isEmpty && d.status[.earthquakes]?.failed != true)
                    .onTapGesture { model.layers.set(.earthquakes, true) }
                StatTile(symbol: "ferry.fill", color: Color(hex: "#5FEBDD"), value: d.shipCountFresh, titleKey: "home.tile.vessels", subtitleKey: "home.tile.vessels.sub",
                         loading: d.ships.isEmpty && d.status[.maritime]?.failed != true && model.layers.isOn(.maritime))
                    .onTapGesture { model.perform(.shipsBalticOnly) }
                StatTile(symbol: "dot.radiowaves.left.and.right", color: Color(hex: "#BDB3FF"), value: d.satelliteCount, titleKey: "home.tile.satellites", subtitleKey: "home.tile.satellites.sub",
                         loading: d.satellites == nil && d.status[.satellites]?.failed != true)
                    .onTapGesture { model.showISS() }
                    .accessibilityHint(L("sat.iss.find"))
            }
            .padding(.bottom, 2)

            if let q = d.strongestQuake {
                Button {
                    model.fly(to: q.point, zoom: 4.5)
                    model.selection = .quake(q.id)
                } label: { QuakeRow(quake: q) }
                .buttonStyle(.plain)
                .padding(.top, 12)
            }
        }
    }
}

struct StatTile: View {
    let symbol: String
    let color: Color
    let value: Int
    let titleKey: String
    let subtitleKey: String
    var loading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(color)
                .frame(width: 28, height: 28).background(RoundedRectangle(cornerRadius: 9).fill(color.opacity(0.14)))
                .padding(.bottom, 10)
            Group {
                if loading {
                    RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.10)).frame(width: 54, height: 22)
                        .shimmering().padding(.vertical, 3)
                        .accessibilityLabel(L("layers.status.loading"))
                } else {
                    Text(Fmt.int(value)).font(.system(size: 23, weight: .semibold)).monospacedDigit()
                        .contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.6)
                }
            }
            Text(L(titleKey)).font(.system(size: 12.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8).padding(.top, 6)
            Text(L(subtitleKey)).font(.system(size: 11)).foregroundStyle(DS.Colors.text3).lineLimit(1).minimumScaleFactor(0.8).padding(.top, 3)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tileBackground()
        .animation(DS.Motion.gentle, value: value)
        .accessibilityElement(children: .combine)
    }
}

struct LayerChip: View {
    @Environment(AppModel.self) private var model
    let spec: LayerSpec

    var body: some View {
        let on = model.layers.isOn(spec.id)
        Button { model.toggle(spec.id) } label: {
            HStack(spacing: 6) {
                Image(systemName: spec.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(hex: spec.color))
                Text(L(spec.titleKey)).font(.system(size: 13.5, weight: .medium)).lineLimit(1)
            }
            .padding(.leading, 10).padding(.trailing, 12).frame(height: 34)
            .tileBackground(DS.Radius.chip, selected: on)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityHint(on ? L("a11y.layer.on") : L("a11y.layer.off"))
        .dynamicTypeSize(...DS.TypeCap.controls)
    }
}

struct QuakeRow: View {
    let quake: Earthquake
    var body: some View {
        HStack(spacing: 12) {
            Text(Fmt.decimal(quake.mag ?? 0))
                .font(.system(size: 16, weight: .bold)).foregroundStyle(Color(hex: "#1A0703"))
                .frame(width: 46, height: 46)
                .background(RoundedRectangle(cornerRadius: 14).fill(RadialGradient(colors: [Color(hex: "#FF9A7A"), Color(hex: "#FF4D4D")], center: .topLeading, startRadius: 2, endRadius: 50)))
                .shadow(color: Color(hex: "#FF4D4D").opacity(0.35), radius: 9)
            VStack(alignment: .leading, spacing: 3) {
                Text(quake.place ?? L("quake.unknownPlace")).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text("\(L("quake.strongest24h")) · \(Fmt.ago(quake.date))").font(.system(size: 12.5)).foregroundStyle(DS.Colors.text3).lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward").font(.system(size: 13, weight: .semibold)).foregroundStyle(DS.Colors.text3)
        }
        .padding(11)
        .tileBackground()
        .accessibilityElement(children: .combine)
    }
}

/// iPhone bottom drawer with a grabber; drag to collapse / expand (spring, interruptible).
struct DrawerView: View {
    @Environment(AppModel.self) private var model
    @State private var expanded = true
    @GestureState private var drag: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: 0) {
                Capsule().fill(Color.white.opacity(0.32)).frame(width: 38, height: 5).padding(.top, 8).padding(.bottom, 12)
                    .accessibilityLabel(expanded ? L("a11y.drawer.collapse") : L("a11y.drawer.expand"))
                    .accessibilityAddTraits(.isButton)
                    .onTapGesture { withAnimation(DS.Motion.sheet) { expanded.toggle() } }
                SearchRow()
                if expanded { RightNowContent().transition(.opacity.combined(with: .move(edge: .bottom))) }
            }
            .padding(.horizontal, DS.Spacing.page)
            .padding(.bottom, 18)
            .glass(DS.Radius.sheet)
            .reportHeight(DrawerHeightKey.self)
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
            .offset(y: max(-20, drag))
            .gesture(
                DragGesture(minimumDistance: 8)
                    .updating($drag) { v, s, _ in s = v.translation.height * (v.translation.height < 0 ? 0.25 : 1) }
                    .onEnded { v in
                        withAnimation(DS.Motion.sheet) {
                            if v.predictedEndTranslation.height > 80 { expanded = false }
                            if v.predictedEndTranslation.height < -60 { expanded = true }
                        }
                        Haptics.select()
                    }
            )
            .opacity(model.selection == nil ? 1 : 0)
            .allowsHitTesting(model.selection == nil)
        }
        .animation(DS.Motion.sheet, value: expanded)
        .animation(DS.Motion.card, value: model.selection == nil)
    }
}

struct SearchRow: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 10) {
            Button { model.showSearch = true } label: {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass").foregroundStyle(DS.Colors.text3)
                    Text(L("search.placeholder")).foregroundStyle(DS.Colors.text3).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 16))
                .padding(.horizontal, 15).frame(height: 46)
                .background(Capsule().fill(Color.white.opacity(0.075)))
            }
            .buttonStyle(.plain)
            Button { model.showSaved = true } label: {
                Image(systemName: model.library.favorites.isEmpty && model.library.regions.isEmpty ? "star" : "star.fill")
                    .font(.system(size: 19)).foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(LinearGradient(colors: [DS.Colors.cyan.opacity(0.28), DS.Colors.violet.opacity(0.18)], startPoint: .topLeading, endPoint: .bottomTrailing)))
            }
            .accessibilityLabel(L("saved.title"))
        }
        .dynamicTypeSize(...DS.TypeCap.controls)
    }
}

/// iPad sidebar (split layout).
struct SidebarView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TopBar()
            VStack(spacing: 0) {
                SearchRow().padding(.top, 14)
                ScrollView { RightNowContent().padding(.bottom, 16) }
                    .scrollIndicators(.hidden)
            }
            .padding(.horizontal, DS.Spacing.page)
            .glass(DS.Radius.card)
            HStack {
                Button(L("settings.title")) { model.showSettings = true }.buttonStyle(SecondaryButtonStyle())
                Button(L("layers.title")) { model.showLayers = true }.buttonStyle(SecondaryButtonStyle())
            }
        }
    }
}
