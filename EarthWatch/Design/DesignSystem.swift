// OiOi Earth Watch · design tokens, Liquid Glass (iOS 26) with blur fallback, haptics, localisation helper.
// Copyright (c) 2026 Lixin Yin. MIT License.
//
// Values come from the approved visual draft (ios-design/v1/src/common.css): ink #03060C,
// cyan #5FE3F0, sheet radius 40, tile radius 20, Inter-like system font with tabular numbers.

import SwiftUI
import UIKit
import EarthWatchCore

enum DS {
    enum Colors {
        static let ink = Color(hex: "#03060C")
        static let text = Color(hex: "#F2F6FB")
        static let text2 = Color(hex: "#EBF2FA").opacity(0.66)
        static let text3 = Color(hex: "#EBF2FA").opacity(0.42)
        static let cyan = Color(hex: "#5FE3F0")
        static let teal = Color(hex: "#3FE0D0")
        static let gold = Color(hex: "#E9C46A")
        static let quake = Color(hex: "#FF8A3D")
        static let violet = Color(hex: "#A89BFF")
        static let red = Color(hex: "#FF5A5A")
        static let live = Color(hex: "#39E58C")
        static let onCyan = Color(hex: "#021317")
        static let hairline = Color.white.opacity(0.10)
        static let tileFill = Color.white.opacity(0.055)
    }

    enum Radius {
        static let sheet: CGFloat = 40
        static let card: CGFloat = 28
        static let tile: CGFloat = 20
        static let row: CGFloat = 22
        static let chip: CGFloat = 17
    }

    enum Spacing {
        static let page: CGFloat = 16
        static let gap: CGFloat = 8
    }

    /// Dynamic Type is honoured but capped so controls never wrap (visual-draft rule).
    enum TypeCap {
        static let body: DynamicTypeSize = .accessibility2
        static let controls: DynamicTypeSize = .xxxLarge
        static let mapLabels: DynamicTypeSize = .xxLarge
    }

    /// Springs: every UI motion uses one of these (interruptible by construction in SwiftUI).
    enum Motion {
        static let snappy = Animation.spring(response: 0.32, dampingFraction: 0.86)
        static let card = Animation.spring(response: 0.42, dampingFraction: 0.82)
        static let sheet = Animation.spring(response: 0.5, dampingFraction: 0.88)
        static let gentle = Animation.spring(response: 0.6, dampingFraction: 1.0)
    }
}

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0
        self.init(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255, opacity: 1)
    }
}

extension UIColor {
    convenience init(hex: String, alpha: CGFloat = 1) {
        var s = hex
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0
        self.init(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255, alpha: alpha)
    }
}

// MARK: - Liquid Glass

struct GlassSurface: ViewModifier {
    var cornerRadius: CGFloat
    var tint: Color?
    var interactive: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *) {
            content.glassEffect(glass, in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .background { shape.fill(LinearGradient(colors: [Color(hex: "#1E283A").opacity(0.5), Color(hex: "#0A0E16").opacity(0.82)],
                                                        startPoint: .top, endPoint: .bottom)) }
                .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.05), .white.opacity(0.22)],
                                                           startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.75))
                .shadow(color: .black.opacity(0.55), radius: 20, y: 14)
        }
    }

    @available(iOS 26.0, *)
    private var glass: Glass {
        var g = Glass.regular
        if let tint { g = g.tint(tint.opacity(0.16)) }
        if interactive { g = g.interactive() }
        return g
    }
}

extension View {
    func glass(_ radius: CGFloat = DS.Radius.card, tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(GlassSurface(cornerRadius: radius, tint: tint, interactive: interactive))
    }

    /// Inner tile / row background from the draft.
    func tileBackground(_ radius: CGFloat = DS.Radius.tile, selected: Bool = false) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(selected ? DS.Colors.cyan.opacity(0.13) : DS.Colors.tileFill)
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(selected ? DS.Colors.cyan.opacity(0.35) : Color.white.opacity(0.10), lineWidth: 0.5)))
    }
}

/// Groups glass elements so they morph into each other on iOS 26.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: () -> Content
    var body: some View {
        if #available(iOS 26.0, *) { GlassEffectContainer(spacing: spacing) { content() } } else { content() }
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15.5, weight: .semibold))
            .lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(DS.Colors.onCyan)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .frame(maxWidth: .infinity)
            .background(Capsule().fill(LinearGradient(colors: [Color(hex: "#8FF3FA"), Color(hex: "#45D6E6")], startPoint: .top, endPoint: .bottom)))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(DS.Motion.snappy, value: configuration.isPressed)
            .dynamicTypeSize(...DS.TypeCap.controls)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    /// Icon-only variant (fixed width) used when the labels would not fit on one line.
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(.white)
            .padding(.horizontal, compact ? 0 : 14)
            .frame(minWidth: compact ? 52 : nil, minHeight: 44)
            .frame(maxWidth: compact ? 52 : .infinity)
            .tileBackground(22)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(DS.Motion.snappy, value: configuration.isPressed)
            .dynamicTypeSize(...DS.TypeCap.controls)
    }
}

// MARK: - Haptics

@MainActor
enum Haptics {
    private static let selection = UISelectionFeedbackGenerator()
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let notify = UINotificationFeedbackGenerator()

    /// Selecting an object on the map / a row.
    static func select() { selection.selectionChanged() }
    /// Toggling a layer.
    static func toggle() { light.impactOccurred(intensity: 0.7) }
    /// Camera arrived at its destination after a fly-to.
    static func arrive() { soft.impactOccurred(intensity: 0.55) }
    static func success() { notify.notificationOccurred(.success) }
    static func warning() { notify.notificationOccurred(.warning) }
    static func prepare() { selection.prepare(); light.prepare(); soft.prepare() }
}

// MARK: - Localisation

/// All UI strings go through semantic keys in Resources/Localizable.xcstrings (generated by
/// tools/build_strings.py from tools/strings_table.py, 16 languages).
@inline(__always)
func L(_ key: String) -> String {
    AppLanguage.shared.string(key)   // the in-app language (Settings › Language); observable, so views re-render
}

/// Keyed format string, e.g. LF("layers.subtitle.count", on, total) with "%1$lld of %2$lld on".
func LF(_ key: String, _ args: CVarArg...) -> String {
    String(format: L(key), locale: AppLanguage.shared.locale, arguments: args)
}

/// Loading placeholder sheen (skeletons). Static with Reduce Motion.
struct Shimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = -1

    func body(content: Content) -> some View {
        content
            .overlay {
                if !reduceMotion {
                    GeometryReader { geo in
                        LinearGradient(colors: [.clear, Color.white.opacity(0.22), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: geo.size.width * 0.6)
                            .offset(x: phase * geo.size.width * 1.4)
                    }
                    .mask(content)
                    .allowsHitTesting(false)
                }
            }
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) { phase = 1 }
            }
    }
}

extension View {
    func shimmering() -> some View { modifier(Shimmer()) }
}
