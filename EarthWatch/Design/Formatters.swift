// OiOi Earth Watch · locale-aware formatting (digits, dates, units follow the user's region;
// Arabic and Hebrew get their native digit/date conventions automatically from Locale).
// Copyright (c) 2026 Lixin Yin. MIT License.

import Foundation
import EarthWatchCore

enum Fmt {
    /// The in-app language's locale (Settings › Language); reading it makes calling views re-render on a switch.
    static var loc: Locale { AppLanguage.shared.locale }

    static func int(_ n: Int) -> String { n.formatted(.number.locale(loc)) }

    static func decimal(_ v: Double, digits: Int = 1) -> String {
        v.formatted(.number.precision(.fractionLength(digits)).locale(loc))
    }

    /// "3 min ago" / "منذ ٣ دقائق" / "לפני 3 דקות"
    static func ago(_ date: Date, now: Date = Date()) -> String {
        if now.timeIntervalSince(date) < 45 { return L("time.justNow") }
        return date.formatted(Date.RelativeFormatStyle(presentation: .numeric, unitsStyle: .abbreviated, locale: loc))
    }

    static func time(_ date: Date) -> String { date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: loc)) }

    static func dateTime(_ date: Date) -> String { date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: loc)) }

    /// UTC clock for the top bar ("00:40 UTC"), digits localised.
    static func utcClock(_ date: Date) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened, locale: loc)
        style.timeZone = TimeZone(identifier: "UTC")!
        return date.formatted(style) + " UTC"
    }

    static func knots(_ kn: Double) -> String {
        Measurement(value: kn, unit: UnitSpeed.knots).formatted(.measurement(width: .abbreviated, numberFormatStyle: .number.precision(.fractionLength(1))).locale(loc))
    }

    static func meters(_ m: Double) -> String {
        Measurement(value: m, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0...1))).locale(loc))
    }

    /// Distances and altitudes follow the region's measurement system (km or mi).
    static func kilometers(_ km: Double) -> String {
        Measurement(value: km, unit: UnitLength.kilometers).formatted(.measurement(width: .abbreviated, usage: .road, numberFormatStyle: .number.precision(.fractionLength(0))).locale(loc))
    }

    /// Aircraft altitude: feet worldwide (aviation convention), digits localised.
    static func feet(_ ft: Double) -> String {
        Measurement(value: ft.rounded(), unit: UnitLength.feet).formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0))).locale(loc))
    }

    static func degrees(_ d: Double) -> String { Int(d.rounded()).formatted(.number.locale(loc)) + "°" }

    static func coordinate(_ p: GeoPoint) -> String {
        let lat = (abs(p.lat)).formatted(.number.precision(.fractionLength(3)).locale(loc)) + "° " + (p.lat >= 0 ? L("geo.n") : L("geo.s"))
        let lon = (abs(p.lon)).formatted(.number.precision(.fractionLength(3)).locale(loc)) + "° " + (p.lon >= 0 ? L("geo.e") : L("geo.w"))
        return "\(lat), \(lon)"
    }

    static func magnitude(_ m: Double?) -> String {
        guard let m else { return "M–" }
        return "M" + m.formatted(.number.precision(.fractionLength(1)).locale(loc))
    }

    static func countryName(_ code: String?) -> String? {
        guard let code, code.count == 2 else { return code }
        return loc.localizedString(forRegionCode: code)
    }
}
