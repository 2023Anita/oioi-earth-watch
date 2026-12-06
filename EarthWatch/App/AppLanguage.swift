// OiOi Earth Watch · in-app language (Settings › Language): follow the system or pick one of the 16 languages.
// Copyright (c) 2026 Lixin Yin. MIT License.
//
// Switching is immediate, no relaunch:
//  • L()/LF() read strings from the chosen language's .lproj bundle (compiled from Localizable.xcstrings);
//  • RootView sets \.locale and \.layoutDirection from `locale` / `isRTL` (ar, he mirror the UI, the map does not);
//  • Fmt (digits, dates, units) formats with `locale`.
// Because `AppLanguage` is @Observable, every view body that called L()/Fmt re-renders when `code` changes.
// The choice is also written to AppleLanguages so system-provided text (share sheet, alerts, permission
// prompts) and the next cold launch agree; "Follow system" removes that override again.

import Foundation
import Observation
import SwiftUI
import UIKit
import EarthWatchCore

/// Read from any thread (L() is called from views and services); written only from the UI (main thread).
@Observable
final class AppLanguage: @unchecked Sendable {
    static let shared = AppLanguage()

    static let storeKey = "ew.language"

    /// Native names, shown as they are in every language (the list a user must be able to read).
    static let nativeNames: [String: String] = [
        "en": "English", "zh-Hans": "简体中文", "zh-Hant": "繁體中文", "ja": "日本語", "ko": "한국어",
        "de": "Deutsch", "es": "Español", "fr": "Français", "it": "Italiano", "pt-BR": "Português (Brasil)",
        "ru": "Русский", "tr": "Türkçe", "id": "Bahasa Indonesia", "el": "Ελληνικά", "ar": "العربية", "he": "עברית",
    ]

    /// Picker order: English first, then as in AppLanguages.all.
    static let pickerOrder: [String] = ["en"] + AppLanguages.all.filter { $0 != "en" }

    /// nil = follow the system.
    private(set) var selection: String?
    /// The language in effect (one of AppLanguages.all).
    private(set) var code: String
    private(set) var locale: Locale
    private(set) var bundle: Bundle

    var isRTL: Bool { AppLanguages.isRTL(code) }

    private init() {
        let d = UserDefaults.standard
        var stored = d.string(forKey: Self.storeKey).flatMap { AppLanguages.all.contains($0) ? $0 : nil }
        // Screenshot runs choose the language with -AppleLanguages; a choice left by an earlier run must not win,
        // unless the run asks for it (-ewKeepLanguage YES, used to check a cold relaunch after switching).
        if d.bool(forKey: "ewScreenshot") && !d.bool(forKey: "ewKeepLanguage") { stored = nil }
        selection = stored
        let c = stored ?? Self.systemCode()
        code = c
        locale = Self.makeLocale(c, explicit: stored != nil)
        bundle = Self.bundle(for: c)
    }

    /// Pick a language (nil = follow the system). Takes effect at once.
    func select(_ newValue: String?) {
        let d = UserDefaults.standard
        if let v = newValue, AppLanguages.all.contains(v) {
            d.set(v, forKey: Self.storeKey)
            d.set([v], forKey: "AppleLanguages")
            selection = v
        } else {
            d.removeObject(forKey: Self.storeKey)
            d.removeObject(forKey: "AppleLanguages")
            selection = nil
        }
        let c = selection ?? Self.systemCode()
        guard c != code || locale.identifier != Self.makeLocale(c, explicit: selection != nil).identifier else { return }
        let rtl = AppLanguages.isRTL(c)
        // UIKit first, so the views SwiftUI re-renders below already have the new direction: a UIKit view left
        // with the old forced direction under a SwiftUI subtree with the new one draws its text mirrored.
        if Thread.isMainThread { Self.applyUIKitDirectionNow(rtl: rtl) }
        bundle = Self.bundle(for: c)
        locale = Self.makeLocale(c, explicit: selection != nil)
        code = c   // last: observers re-render with bundle and locale already in place
        Self.applyUIKitDirection(rtl: rtl)   // again after the re-render (views created or reused by it)
    }

    /// UIKit views (navigation bars, back chevrons, switches, list cells kept by an open sheet) follow
    /// UIView.appearance at creation and are updated here when the language changes; SwiftUI content follows
    /// \.layoutDirection (AppLanguageEnvironment). The map (MapLibre) keeps its own left-to-right direction.
    static func applyUIKitDirection(rtl: Bool) {
        DispatchQueue.main.async { applyUIKitDirectionNow(rtl: rtl) }
    }

    static func applyUIKitDirectionNow(rtl: Bool) {
        let attr: UISemanticContentAttribute = rtl ? .forceRightToLeft : .forceLeftToRight
        UIView.appearance().semanticContentAttribute = attr
        UINavigationBar.appearance().semanticContentAttribute = attr
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for w in scene.windows {
                update(w, attr)
                w.setNeedsLayout()
            }
        }
    }

    private static func update(_ v: UIView, _ attr: UISemanticContentAttribute) {
        if NSStringFromClass(type(of: v)).hasPrefix("MLN") { return }   // MapLibre map and its ornaments
        if v.semanticContentAttribute != attr {
            v.semanticContentAttribute = attr
            v.setNeedsLayout()
        }
        for sub in v.subviews { update(sub, attr) }
    }

    func string(_ key: String) -> String {
        let s = bundle.localizedString(forKey: key, value: "\u{1}", table: "Localizable")
        if s != "\u{1}" { return s }
        // Missing in that language (should not happen: tools/build_strings.py --check) → English → key.
        return Self.bundle(for: "en").localizedString(forKey: key, value: key, table: "Localizable")
    }

    /// The name of `code` in the language currently shown (secondary line in the picker).
    func localizedName(_ code: String) -> String {
        locale.localizedString(forIdentifier: code) ?? code
    }

    // MARK: helpers

    /// Best match of the user's preferred languages (with any per-app override removed) among ours.
    static func systemCode() -> String {
        let prefs = UserDefaults.standard.stringArray(forKey: "AppleLanguages") ?? Locale.preferredLanguages
        return Bundle.preferredLocalizations(from: AppLanguages.all, forPreferences: prefs).first
            .flatMap { AppLanguages.all.contains($0) ? $0 : nil } ?? "en"
    }

    private static var bundles: [String: Bundle] = [:]

    static func bundle(for code: String) -> Bundle {
        if let b = bundles[code] { return b }
        let candidates = [code, code.replacingOccurrences(of: "-", with: "_"), code.lowercased()]
        for c in candidates {
            if let p = Bundle.main.path(forResource: c, ofType: "lproj"), let b = Bundle(path: p) {
                bundles[code] = b
                return b
            }
        }
        return Bundle.main
    }

    /// The chosen language with the user's region (so units and calendars stay theirs). When following the
    /// system and the system locale already speaks this language, keep it as is (e.g. ar_SA digits).
    static func makeLocale(_ code: String, explicit: Bool) -> Locale {
        let current = Locale.current
        if !explicit, let lang = current.language.languageCode?.identifier, code.hasPrefix(lang) { return current }
        if code.contains("-"), let last = code.split(separator: "-").last, last.count == 2 {
            return Locale(identifier: code.replacingOccurrences(of: "-", with: "_"))   // pt-BR
        }
        if let region = current.region?.identifier { return Locale(identifier: "\(code)_\(region)") }
        return Locale(identifier: code)
    }
}

/// Locale + layout direction of the in-app language. Applied at the root and again on every sheet, because a
/// sheet is hosted in its own UIKit controller and does not pick up a direction change made after launch.
struct AppLanguageEnvironment: ViewModifier {
    func body(content: Content) -> some View {
        let lang = AppLanguage.shared
        content
            .environment(\.locale, lang.locale)
            .environment(\.layoutDirection, lang.isRTL ? .rightToLeft : .leftToRight)
    }
}

extension View {
    func appLanguage() -> some View { modifier(AppLanguageEnvironment()) }
}
