// OiOi Earth Watch · detail card for the selected object (spring in, swipe down to dismiss, haptics).
// Vessel layout follows ios-design/v1/screens/02-vessel-detail.png.
// Copyright (c) 2026 Lixin Yin. MIT License.

import SwiftUI
import EarthWatchCore

struct DetailCard: View {
    @Environment(AppModel.self) private var model
    let selection: Selection
    @GestureState private var drag: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Capsule().fill(Color.white.opacity(0.32)).frame(width: 38, height: 5).frame(maxWidth: .infinity).padding(.top, 8).padding(.bottom, 10)
                .accessibilityHidden(true)
            content
        }
        .padding(.horizontal, DS.Spacing.page)
        .padding(.bottom, 16)
        .glass(DS.Radius.sheet)
        .offset(y: max(0, drag))
        .gesture(DragGesture(minimumDistance: 6)
            .updating($drag) { v, s, _ in s = v.translation.height }
            .onEnded { v in if v.predictedEndTranslation.height > 120 { close() } })
        .accessibilityAction(.escape) { close() }
        .dynamicTypeSize(...DS.TypeCap.body)
    }

    @ViewBuilder private var content: some View {
        let d = model.data
        switch selection {
        case .vessel(let m):
            if let v = d.ships[m] ?? d.naval[m] { VesselDetail(vessel: v, close: close) } else { MissingDetail(close: close) }
        case .satellite(let n):
            if let e = d.satellites?.entry(norad: n) { SatelliteDetail(entry: e, close: close) } else { MissingDetail(close: close) }
        case .quake(let id):
            if let q = d.quakes.first(where: { $0.id == id }) { QuakeDetail(quake: q, close: close) } else { MissingDetail(close: close) }
        case .incident(let id):
            if let e = d.incidents.first(where: { $0.id == id }) { IncidentDetail(incident: e, close: close) } else { MissingDetail(close: close) }
        case .channel(let id):
            if let c = d.channels.first(where: { $0.id == id }) { ChannelDetail(channel: c, close: close) } else { MissingDetail(close: close) }
        case .camera(let id):
            if let c = d.cameras.first(where: { $0.id == id }) { CameraDetail(camera: c, close: close) } else { MissingDetail(close: close) }
        case .aircraft(let hex):
            if let a = model.flights.aircraft(hex) { AircraftDetail(aircraft: a, close: close) } else { MissingDetail(close: close) }
        }
    }

    private func close() {
        withAnimation(DS.Motion.card) {
            model.selection = nil
            model.followSelection = false
        }
    }
}

// MARK: - building blocks

struct CardHeader: View {
    let symbol: String
    let tint: Color
    let title: String
    let subtitle: String?
    let close: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 22, weight: .semibold)).foregroundStyle(Color(hex: "#EAF3FF"))
                .frame(width: 48, height: 48)
                .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(tint.opacity(0.22)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 20, weight: .bold)).lineLimit(2).minimumScaleFactor(0.8)
                if let subtitle { Text(subtitle).font(.system(size: 13.5)).foregroundStyle(DS.Colors.text2).lineLimit(1) }
            }
            Spacer(minLength: 0)
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.white.opacity(0.8))
                    .frame(width: 32, height: 32).background(Circle().fill(Color.white.opacity(0.1)))
            }
            .accessibilityLabel(L("common.close"))
        }
        .accessibilityElement(children: .contain)
    }
}

struct Pill: View {
    let text: String
    var symbol: String? = nil
    var live = false
    var body: some View {
        HStack(spacing: 6) {
            if live { Circle().fill(DS.Colors.live).frame(width: 6, height: 6) }
            if let symbol { Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(DS.Colors.text2) }
            Text(text).font(.system(size: 12.5, weight: .medium)).monospacedDigit().lineLimit(1)
        }
        .padding(.horizontal, 10).frame(height: 28)
        .background(Capsule().fill(live ? DS.Colors.live.opacity(0.14) : Color.white.opacity(0.08)))
    }
}

struct StatGrid: View {
    let cells: [(String, String)]   // (label key, value)
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, c in
                VStack(alignment: .leading, spacing: 4) {
                    Text(L(c.0)).font(.system(size: 11, weight: .semibold)).foregroundStyle(DS.Colors.text3).textCase(.uppercase).lineLimit(1)
                    Text(c.1).font(.system(size: 17, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading).tileBackground(14)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

struct CardActions: View {
    @Environment(AppModel.self) private var model
    let favorite: Favorite?
    let shareText: String
    var follow: (() -> Void)? = nil
    var primary: (key: String, symbol: String, action: () -> Void)? = nil

    var body: some View {
        // Three equal buttons when every label fits on one line; otherwise Save and Share shrink to icons
        // (labels stay for VoiceOver) so the primary label (e.g. "Follow") is never truncated.
        ViewThatFits(in: .horizontal) {
            row(compact: false)
            row(compact: true)
        }
        .padding(.top, 14)
    }

    @ViewBuilder
    private func row(compact: Bool) -> some View {
        HStack(spacing: 8) {
            if let follow {
                Button { follow(); Haptics.select() } label: { Label(L(model.followSelection ? "card.following" : "card.follow"), systemImage: "scope") }
                    .buttonStyle(PrimaryButtonStyle())
                    .layoutPriority(1)
            } else if let primary {
                Button(action: primary.action) { Label(L(primary.key), systemImage: primary.symbol) }
                    .buttonStyle(PrimaryButtonStyle())
                    .layoutPriority(1)
            }
            if let favorite {
                let saved = model.library.isFavorite(kind: favorite.kind, refId: favorite.refId)
                Button {
                    model.library.toggleFavorite(favorite)
                    Haptics.success()
                } label: { actionLabel(L(saved ? "card.saved" : "card.save"), saved ? "star.fill" : "star", compact: compact) }
                    .buttonStyle(SecondaryButtonStyle(compact: compact))
                    .accessibilityLabel(L(saved ? "card.saved" : "card.save"))
            }
            ShareLink(item: shareText) { actionLabel(L("card.share"), "square.and.arrow.up", compact: compact) }
                .buttonStyle(SecondaryButtonStyle(compact: compact))
                .accessibilityLabel(L("card.share"))
        }
    }

    @ViewBuilder
    private func actionLabel(_ title: String, _ symbol: String, compact: Bool) -> some View {
        if compact {
            Image(systemName: symbol).frame(width: 22)
        } else {
            Label(title, systemImage: symbol)
        }
    }
}

struct CardFoot: View {
    let lines: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(lines, id: \.self) { Text($0) }
        }
        .font(.system(size: 11.5)).foregroundStyle(DS.Colors.text3).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        .padding(.top, 12)
    }
}

struct MissingDetail: View {
    let close: () -> Void
    var body: some View {
        CardHeader(symbol: "questionmark", tint: .gray, title: L("card.gone.title"), subtitle: L("card.gone.subtitle"), close: close)
            .padding(.bottom, 8)
    }
}

// MARK: - vessel

struct VesselDetail: View {
    @Environment(AppModel.self) private var model
    let vessel: Vessel
    let close: () -> Void

    var body: some View {
        let v = vessel
        let title = (v.name?.capitalized).flatMap { $0.isEmpty ? nil : $0 } ?? "MMSI \(v.mmsi)"
        let flag = AIS.flagState(mmsi: v.mmsi).flatMap(Fmt.countryName)
        let typeName = L("ship.type.\(v.category.rawValue)")
        VStack(alignment: .leading, spacing: 0) {
            CardHeader(symbol: v.isNavalByAIS ? "shield.lefthalf.filled" : "ferry.fill", tint: Color(hex: "#5FEBDD"),
                       title: title, subtitle: [typeName, flag].compactMap { $0 }.joined(separator: " · "), close: close)
            HStack(spacing: 6) {
                if let k = AIS.navStatusKey(v.nav) { Pill(text: L(k), live: v.nav == 0) }
                if let sog = v.sog { Pill(text: Fmt.knots(sog)) }
                TimelineView(.periodic(from: .now, by: 15)) { _ in Pill(text: LF("card.updated", Fmt.ago(v.time)), symbol: "clock") }
            }
            .padding(.top, 12)
            if let dest = v.dest, !dest.isEmpty {
                RouteView(destination: dest, eta: AIS.decodeETA(v.eta).flatMap { AIS.etaDate($0, now: Date()) }).padding(.top, 12)
            }
            StatGrid(cells: [
                ("card.speed", v.sog.map(Fmt.knots) ?? "–"),
                ("card.course", v.cog.flatMap { $0 < 360 ? Fmt.degrees($0) : nil } ?? "–"),
                ("card.heading", v.hdg.flatMap { $0 < 360 ? Fmt.degrees($0) : nil } ?? "–"),
                ("card.length", v.len.map(Fmt.meters) ?? "–"),
                ("card.beam", v.beam.map(Fmt.meters) ?? "–"),
                ("card.draught", v.draught.map(Fmt.meters) ?? "–"),
            ])
            .padding(.top, 12)
            if v.isNavalByAIS {
                Text(L("naval.disclaimer")).font(.system(size: 12)).foregroundStyle(DS.Colors.text3).padding(.top, 10)
            }
            CardActions(favorite: Favorite(kind: .vessel, refId: String(v.mmsi), title: title, lat: v.lat, lon: v.lon),
                        shareText: "\(title) — \(Fmt.coordinate(v.point)) · OiOi Earth Watch",
                        follow: { model.followSelection.toggle() })
            CardFoot(lines: [
                ["MMSI \(v.mmsi)", v.imo.map { "IMO \($0)" }, v.call].compactMap { $0 }.joined(separator: " · "),
                "\(Fmt.coordinate(v.point)) · \(LF("card.source", model.data.status[.maritime]?.source ?? "AIS"))",
            ])
        }
    }
}

struct RouteView: View {
    let destination: String
    let eta: Date?
    var body: some View {
        let stops = destination.components(separatedBy: "<>").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                ForEach(Array(stops.enumerated()), id: \.offset) { i, s in
                    if i > 0 { Rectangle().fill(DS.Colors.cyan.opacity(0.5)).frame(height: 1.5).frame(maxWidth: .infinity) }
                    VStack(spacing: 3) {
                        Circle().strokeBorder(DS.Colors.cyan, lineWidth: 2).frame(width: 10, height: 10)
                        Text(s).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    }
                }
            }
            HStack {
                Text(L("card.aisDestination"))
                Spacer()
                if let eta { Text(LF("card.eta", Fmt.dateTime(eta))).monospacedDigit() }
            }
            .font(.system(size: 11.5)).foregroundStyle(DS.Colors.text3)
        }
        .padding(12).tileBackground(16)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - aircraft (adsb.lol, ODbL 1.0)

struct AircraftDetail: View {
    @Environment(AppModel.self) private var model
    let aircraft: Aircraft
    let close: () -> Void

    var body: some View {
        let a = aircraft
        let route = model.flights.route(for: a)
        VStack(alignment: .leading, spacing: 0) {
            CardHeader(symbol: "airplane", tint: Color(hex: "#FFCF6E"), title: a.displayName,
                       subtitle: [a.type, a.registration].compactMap { $0 }.joined(separator: " · ").nilIfEmpty ?? L("flights.unknownType"),
                       close: close)
            TimelineView(.periodic(from: .now, by: 5)) { ctx in
                let lost = ctx.date.timeIntervalSince(a.time) > 90
                HStack(spacing: 6) {
                    if lost { Pill(text: L("flights.signalLost"), symbol: "antenna.radiowaves.left.and.right.slash") }
                    else if a.onGround { Pill(text: L("flights.onGround")) }
                    else { Pill(text: L("flights.airborne"), live: true) }
                    if let v = a.verticalFpm, !a.onGround, abs(v) >= 300 {
                        Pill(text: L(v > 0 ? "flights.climbing" : "flights.descending"), symbol: v > 0 ? "arrow.up.right" : "arrow.down.right")
                    }
                    Pill(text: LF("card.updated", Fmt.ago(a.time, now: ctx.date)), symbol: "clock")
                }
            }
            .padding(.top, 12)
            if let route, let o = route.origin, let d = route.destination {
                FlightRouteView(origin: o, destination: d).padding(.top, 12)
            }
            StatGrid(cells: [
                ("flights.altitude", a.onGround ? L("flights.onGround") : (a.altFt.map(Fmt.feet) ?? "–")),
                ("card.speed", a.speedKn.map(Fmt.knots) ?? "–"),
                ("card.heading", a.trackDeg.map(Fmt.degrees) ?? "–"),
            ])
            .padding(.top, 12)
            CardActions(favorite: Favorite(kind: .aircraft, refId: AppModel.favoriteRef(for: a), title: a.displayName, lat: nil, lon: nil),
                        shareText: "\(a.displayName) — \(Fmt.coordinate(a.point)) · OiOi Earth Watch",
                        follow: { model.followSelection.toggle() })
            CardFoot(lines: [
                ["ICAO \(a.hex.uppercased())", a.registration, a.squawk.map { "SQK \($0)" }].compactMap { $0 }.joined(separator: " · "),
                "\(Fmt.coordinate(a.point)) · \(LF("card.source", ADSBAttribution.source))",
            ])
        }
    }
}

struct FlightRouteView: View {
    let origin: FlightRoute.Airport
    let destination: FlightRoute.Airport

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                stop(origin, alignment: .leading)
                Image(systemName: "airplane").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(hex: "#FFCF6E"))
                    .frame(maxWidth: .infinity).padding(.top, 4)
                    .environment(\.layoutDirection, .leftToRight)
                stop(destination, alignment: .trailing)
            }
            Text(L("flights.routeNote")).font(.system(size: 11.5)).foregroundStyle(DS.Colors.text3)
        }
        .padding(12).tileBackground(16)
        .accessibilityElement(children: .combine)
    }

    private func stop(_ ap: FlightRoute.Airport, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(ap.code).font(.system(size: 20, weight: .bold)).monospaced()
            if let name = ap.location ?? ap.name {
                Text(name).font(.system(size: 12)).foregroundStyle(DS.Colors.text2).lineLimit(1)
            }
        }
        .frame(maxWidth: 130, alignment: alignment == .leading ? .leading : .trailing)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

// MARK: - satellite

struct SatelliteDetail: View {
    @Environment(AppModel.self) private var model
    let entry: SatelliteField.Entry
    let close: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let g = try? entry.propagator.geodetic(at: ctx.date)
            let sv = try? entry.propagator.propagate(at: ctx.date)
            let speed = sv.map { sqrt($0.v.x * $0.v.x + $0.v.y * $0.v.y + $0.v.z * $0.v.z) }
            VStack(alignment: .leading, spacing: 0) {
                CardHeader(symbol: "dot.radiowaves.left.and.right", tint: Color(hex: "#BDB3FF"), title: entry.tle.name,
                           subtitle: L("sat.group.\(entry.group.rawValue)"), close: close)
                HStack(spacing: 6) {
                    if entry.tle.noradId == SatelliteField.issNorad { Pill(text: L("sat.iss.crewed"), symbol: "person.2.fill") }
                    Pill(text: L("sat.computed"), live: true)
                    Pill(text: LF("sat.period", Fmt.decimal(entry.tle.periodMinutes, digits: 0)))
                }
                .padding(.top, 12)
                StatGrid(cells: [
                    ("sat.altitude", g.map { Fmt.kilometers($0.altitudeKm) } ?? "–"),
                    ("sat.speed", speed.map { Fmt.decimal($0, digits: 2) + " km/s" } ?? "–"),
                    ("sat.inclination", Fmt.degrees(entry.tle.inclinationDeg)),
                ])
                .padding(.top, 12)
                CardActions(favorite: Favorite(kind: .satellite, refId: String(entry.tle.noradId), title: entry.tle.name, lat: nil, lon: nil),
                            shareText: "\(entry.tle.name) (NORAD \(entry.tle.noradId)) · OiOi Earth Watch",
                            follow: { model.followSelection.toggle() })
                CardFoot(lines: [
                    "NORAD \(entry.tle.noradId) · COSPAR \(entry.tle.intlDesignator)",
                    LF("sat.elementsEpoch", Fmt.dateTime(entry.tle.epochDate)) + " · " + (model.data.status[.satellites]?.source ?? SourceName.celestrak),
                ])
            }
        }
    }
}

// MARK: - earthquake

struct QuakeDetail: View {
    let quake: Earthquake
    let close: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardHeader(symbol: "waveform.path.ecg", tint: Color(hex: QuakeStyle.colorHex(magnitude: quake.mag)),
                       title: "\(Fmt.magnitude(quake.mag)) · \(quake.place ?? L("quake.unknownPlace"))",
                       subtitle: Fmt.dateTime(quake.date), close: close)
            HStack(spacing: 6) {
                Pill(text: Fmt.ago(quake.date), symbol: "clock")
                if quake.tsunami == 1 { Pill(text: L("quake.tsunami"), symbol: "water.waves") }
                if let a = quake.alert { Pill(text: LF("quake.alert", L("quake.alert.\(a)"))) }
            }
            .padding(.top, 12)
            StatGrid(cells: [
                ("quake.magnitude", Fmt.decimal(quake.mag ?? 0)),
                ("quake.depth", quake.depth.map(Fmt.kilometers) ?? "–"),
                ("quake.local", Fmt.time(quake.date)),
            ])
            .padding(.top, 12)
            CardActions(favorite: nil, shareText: "\(Fmt.magnitude(quake.mag)) \(quake.place ?? "") — \(quake.url ?? "")",
                        primary: quake.url.flatMap { u in SourceLink.isSafeExternal(u) ? ("quake.openUSGS", "safari", { if let url = URL(string: u) { openURL(url) } }) : nil })
            CardFoot(lines: [Fmt.coordinate(quake.point), LF("card.source", "USGS Earthquake Hazards Program")])
        }
    }
}

// MARK: - incident (GDELT): location + type + source link only, never the article text

struct IncidentDetail: View {
    let incident: Incident
    let close: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardHeader(symbol: "exclamationmark.triangle.fill", tint: Color(hex: "#FFC857"),
                       title: L(GDELTParser.rootKey(incident.root)), subtitle: incident.name, close: close)
            HStack(spacing: 6) {
                Pill(text: Fmt.ago(incident.date), symbol: "clock")
                Pill(text: LF("incident.articles", incident.articles))
            }
            .padding(.top, 12)
            if let host = incident.sourceHost {
                Button { if let u = URL(string: incident.url) { openURL(u) } } label: {
                    HStack {
                        Image(systemName: "link")
                        Text(host).lineLimit(1)
                        Spacer()
                        Image(systemName: "arrow.up.forward")
                    }
                    .font(.system(size: 14, weight: .medium)).padding(12).tileBackground(14)
                }
                .buttonStyle(.plain)
                .padding(.top, 12)
                .accessibilityLabel(LF("incident.openSource", host))
            }
            Text(L("incident.disclaimer")).font(.system(size: 12)).foregroundStyle(DS.Colors.text3).padding(.top, 10)
            CardFoot(lines: [Fmt.coordinate(incident.point), LF("card.source", "GDELT Project")])
        }
    }
}

// MARK: - live channel: name + source + link (opens the broadcaster's own page)

struct ChannelDetail: View {
    let channel: LiveChannel
    let close: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardHeader(symbol: "dot.radiowaves.forward", tint: Color(hex: "#FF7A8A"), title: channel.name,
                       subtitle: "\(channel.city) · \(Fmt.countryName(channel.country) ?? channel.country)", close: close)
            Text(L("news.explainer")).font(.system(size: 13)).foregroundStyle(DS.Colors.text2).padding(.top, 12)
            CardActions(favorite: Favorite(kind: .channel, refId: channel.id, title: channel.name, lat: channel.lat, lon: channel.lon),
                        shareText: "\(channel.name) — \(channel.url)",
                        primary: SourceLink.isSafeExternal(channel.url) ? ("news.watchOfficial", "play.rectangle.fill", { if let u = URL(string: channel.url) { openURL(u) } }) : nil)
            CardFoot(lines: [SourceLink.host(channel.url) ?? "", L("news.notAffiliated")])
        }
    }
}

// MARK: - camera (government / transport agencies only)

struct CameraDetail: View {
    @Environment(AppModel.self) private var model
    let camera: TrafficCamera
    let close: () -> Void
    @Environment(\.openURL) private var openURL
    @State private var showImage = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardHeader(symbol: "video.fill", tint: Color(hex: "#B8C4D6"), title: camera.name,
                       subtitle: [camera.city, Fmt.countryName(camera.country)].compactMap { $0 }.joined(separator: " · "), close: close)
            // "Camera previews" sub-layer = load stills automatically; otherwise one tap loads them (saves data).
            if model.layers.isEffective(.cctv_previews) || showImage {
                TimelineView(.periodic(from: .now, by: 60)) { ctx in
                    AsyncImage(url: frameURL(ctx.date)) { phase in
                        switch phase {
                        case .success(let img): img.resizable().aspectRatio(16 / 9, contentMode: .fill)
                        case .failure: placeholder(L("camera.unavailable"))
                        default: placeholder(nil).overlay(ProgressView())
                        }
                    }
                    .frame(maxWidth: .infinity).aspectRatio(16 / 9, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .accessibilityLabel(LF("camera.a11y", camera.name))
                }
                .padding(.top, 12)
            } else if camera.image != nil {
                Button { showImage = true } label: { Label(L("camera.showImage"), systemImage: "photo") }
                    .buttonStyle(SecondaryButtonStyle()).padding(.top, 12)
            }
            CardActions(favorite: Favorite(kind: .camera, refId: camera.id, title: camera.name, lat: camera.lat, lon: camera.lon),
                        shareText: "\(camera.name) · \(camera.page ?? "")",
                        primary: camera.page.flatMap { p in SourceLink.isSafeExternal(p) ? ("camera.openAgency", "safari", { if let u = URL(string: p) { openURL(u) } }) : nil })
            CardFoot(lines: [LF("card.source", camera.sourceName ?? camera.source), L("camera.refresh")])
        }
    }

    /// With a Worker: its HTTPS frame proxy. Without one: the agency's own HTTPS image, only if it is
    /// under that agency's whitelisted prefix. `t` changes once a minute so the still refreshes.
    private func frameURL(_ date: Date) -> URL? {
        guard let image = camera.image else { return nil }
        let base: URL
        if let api = AppConfig.current.apiBase {
            base = api.appendingPathComponent("v1/cameras/\(camera.id)/frame")
        } else {
            guard CameraSources.isAllowedImage(source: camera.source, url: image), let u = URL(string: image) else { return nil }
            base = u
        }
        var c = URLComponents(url: base, resolvingAgainstBaseURL: false)
        let items = (c?.queryItems ?? []) + [URLQueryItem(name: "t", value: String(Int(date.timeIntervalSince1970 / 60)))]
        c?.queryItems = items
        return c?.url
    }

    private func placeholder(_ text: String?) -> some View {
        RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.06))
            .overlay { if let text { Text(text).font(.system(size: 13)).foregroundStyle(DS.Colors.text3) } }
    }
}
