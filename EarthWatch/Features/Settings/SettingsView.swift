// OiOi Earth Watch · settings + about (MIT attribution to simplifaisoul/osiris, data sources, licences).
// Copyright (c) 2026 Lixin Yin. MIT License.

import SwiftUI
import UIKit
import EarthWatchCore

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    /// Screenshot runs can open straight on the language list (-ewOpen language).
    @State private var path: [SettingsRoute] = LaunchOptions.current.open == "language" ? [.language] : []
    var body: some View {
        NavigationStack(path: $path) {
            SettingsList()
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("common.close")) { dismiss() } } }
        }
    }
}

enum SettingsRoute: Hashable { case language }

struct SettingsList: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var cacheCleared = false
    private var lang: AppLanguage { AppLanguage.shared }

    var body: some View {
        @Bindable var model = model
        List {
            Section(L("settings.map")) {
                if AppConfig.current.globeEnabled {
                    Picker(L("settings.projection"), selection: Binding(get: { model.projection }, set: { model.userSetProjection($0) })) {
                        Text(L("settings.projection.globe")).tag(Projection.globe)
                        Text(L("settings.projection.flat")).tag(Projection.flat)
                    }
                }
                Toggle(L("layer.cctv_previews.title"), isOn: Binding(get: { model.layers.isOn(.cctv_previews) }, set: { model.layers.set(.cctv_previews, $0) }))
                Text(L("settings.smoothness.footer")).font(.system(size: 12.5)).foregroundStyle(DS.Colors.text3)
            }
            Section(L("settings.language")) {
                NavigationLink(value: SettingsRoute.language) {
                    HStack {
                        Text(L("settings.language.app"))
                        Spacer()
                        Text(lang.selection.flatMap { AppLanguage.nativeNames[$0] } ?? L("settings.language.system"))
                            .foregroundStyle(DS.Colors.text3)
                    }
                }
            }
            Section(L("settings.data")) {
                Button(cacheCleared ? L("settings.cache.cleared") : L("settings.cache.clear")) {
                    Task { await SnapshotCache.shared.clear(); cacheCleared = true; Haptics.success() }
                }
                .disabled(cacheCleared)
                Button(L("settings.refresh")) { model.data.refreshAll(); Haptics.toggle() }
            }
            Section {
                Button(L("settings.showGuide")) {
                    model.showSettings = false
                    model.showSaved = false
                    model.showOnboarding = true
                }
                NavigationLink(L("about.title")) { AboutView() }
                Link(L("settings.privacy"), destination: URL(string: "https://2023anita.github.io/oioi-earth-watch/privacy.html")!)
                Link(L("settings.support"), destination: URL(string: "https://2023anita.github.io/oioi-earth-watch/support.html")!)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color(hex: "#070B12").ignoresSafeArea())
        .navigationTitle(L("settings.title"))
        // Declared here (not in SettingsView) so it also works when Saved pushes this list.
        .navigationDestination(for: SettingsRoute.self) { route in
            switch route {
            case .language: LanguagePickerView()
            }
        }
    }
}

/// Settings › Language: follow the system, or one of the 16 languages (native names). Applies at once.
struct LanguagePickerView: View {
    @Environment(\.openURL) private var openURL
    private var lang: AppLanguage { AppLanguage.shared }

    var body: some View {
        List {
            Section {
                row(code: nil, title: L("settings.language.system"),
                    subtitle: AppLanguage.nativeNames[AppLanguage.systemCode()] ?? "")
            }
            Section {
                ForEach(AppLanguage.pickerOrder, id: \.self) { code in
                    row(code: code, title: AppLanguage.nativeNames[code] ?? code,
                        subtitle: code == lang.code ? nil : lang.localizedName(code))
                }
            } footer: {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("settings.language.footer"))
                    Button(L("settings.language.open")) {
                        if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) }
                    }
                    .font(.system(size: 13, weight: .semibold))
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color(hex: "#070B12").ignoresSafeArea())
        .navigationTitle(L("settings.language"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(code: String?, title: String, subtitle: String?) -> some View {
        let selected = lang.selection == code
        return Button {
            guard !selected else { return }
            Haptics.select()
            withAnimation(DS.Motion.gentle) { lang.select(code) }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 16)).foregroundStyle(DS.Colors.text)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.system(size: 12.5)).foregroundStyle(DS.Colors.text3)
                    }
                }
                Spacer(minLength: 8)
                if selected {
                    Image(systemName: "checkmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(DS.Colors.cyan)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct AboutView: View {
    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    Image("BrandMark").resizable().frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("app.name")).font(.system(size: 18, weight: .bold))
                        Text(LF("about.version", version)).font(.system(size: 13)).foregroundStyle(DS.Colors.text3)
                    }
                }
                Text(L("about.blurb")).font(.system(size: 14)).foregroundStyle(DS.Colors.text2)
            }
            Section(L("about.openSource")) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("about.upstream")).font(.system(size: 14))
                    Text("simplifaisoul/osiris — MIT License\nCopyright (c) 2026 simplifaisoul")
                        .font(.system(size: 12, design: .monospaced)).foregroundStyle(DS.Colors.text3)
                }
                Link("github.com/simplifaisoul/osiris", destination: URL(string: "https://github.com/simplifaisoul/osiris")!)
                Text(L("about.appLicense")).font(.system(size: 12.5)).foregroundStyle(DS.Colors.text3)
            }
            Section(L("about.dataSources")) {
                ForEach(Self.sources, id: \.0) { s in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.0).font(.system(size: 14, weight: .medium))
                        Text(s.1).font(.system(size: 12)).foregroundStyle(DS.Colors.text3)
                    }
                }
            }
            Section { Text(L("about.disclaimer")).font(.system(size: 12.5)).foregroundStyle(DS.Colors.text3) }
        }
        .scrollContentBackground(.hidden)
        .background(Color(hex: "#070B12").ignoresSafeArea())
        .navigationTitle(L("about.title"))
    }

    /// Attribution list — keep in sync with docs/data-sources.md.
    static var sources: [(String, String)] {
        let list: [(String, String)] = [
            ("USGS Earthquake Hazards Program", "earthquake.usgs.gov · public domain (U.S. Government)"),
            ("CelesTrak", "celestrak.org · orbital elements (GP/TLE), positions computed on device"),
            ("SatNOGS DB", "db.satnogs.org · fallback orbital elements when CelesTrak is unreachable · CC BY-SA 4.0"),
            ("Where the ISS at?", "wheretheiss.at · ISS orbital elements (fallback)"),
            ("Fintraffic Digitraffic", "meri.digitraffic.fi · AIS open data (Baltic Sea), CC BY 4.0"),
            ("GDELT Project", "gdeltproject.org · event records; links to original publishers"),
            ("adsb.lol", "api.adsb.lol · live aircraft positions (ADS-B) and routes, read directly by the app · © adsb.lol contributors, ODbL 1.0 (opendatacommons.org/licenses/odbl/1-0/)"),
            ("Traffic cameras", "Government / transport agencies only: TfL, LTA Singapore, HK Transport Department, Fintraffic, NZTA, Caltrans, DriveBC"),
            ("NASA EOSDIS GIBS", "VIIRS Black Marble night lights · NASA open data"),
            ("OpenFreeMap · OpenMapTiles · OpenStreetMap", "© OpenStreetMap contributors (ODbL) · © OpenMapTiles"),
            ("MapLibre Native", "BSD 2-Clause"),
        ]
        return list
    }
}
