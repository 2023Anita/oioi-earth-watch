// OiOi Earth Watch · first-launch guide: three short pages over the live globe, skippable.
// Copyright (c) 2026 Lixin Yin. MIT License.

import SwiftUI
import EarthWatchCore

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var page = 0

    private struct Page: Identifiable {
        let id: Int
        let symbol: String
        let tint: String
        let titleKey: String
        let bodyKey: String
    }

    private let pages: [Page] = [
        Page(id: 0, symbol: "globe.asia.australia.fill", tint: "#5FE3F0", titleKey: "onboarding.1.title", bodyKey: "onboarding.1.body"),
        Page(id: 1, symbol: "airplane", tint: "#FFCF6E", titleKey: "onboarding.2.title", bodyKey: "onboarding.2.body"),
        Page(id: 2, symbol: "lock.shield.fill", tint: "#39E58C", titleKey: "onboarding.3.title", bodyKey: "onboarding.3.body"),
    ]

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color.black.opacity(0.55), Color.black.opacity(0.35), Color.black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .onTapGesture {}   // swallow taps meant for the map behind
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Button(L("onboarding.skip")) { model.finishOnboarding() }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(DS.Colors.text2)
                        .padding(.horizontal, 16).frame(height: 36)
                        .glass(18, interactive: true)
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                Spacer()
                VStack(spacing: 18) {
                    TabView(selection: $page) {
                        ForEach(pages) { p in
                            pageView(p).tag(p.id)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .frame(height: 300)
                    HStack(spacing: 7) {
                        ForEach(pages) { p in
                            Capsule().fill(p.id == page ? DS.Colors.cyan : Color.white.opacity(0.25))
                                .frame(width: p.id == page ? 22 : 7, height: 7)
                        }
                    }
                    .animation(DS.Motion.snappy, value: page)
                    .accessibilityHidden(true)
                    Button {
                        if page < pages.count - 1 { withAnimation(DS.Motion.snappy) { page += 1 } } else { model.finishOnboarding() }
                    } label: {
                        Text(L(page < pages.count - 1 ? "onboarding.next" : "onboarding.start"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
                .padding(.horizontal, 22).padding(.top, 26).padding(.bottom, 22)
                .glass(DS.Radius.sheet)
                .frame(maxWidth: 520)
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .dynamicTypeSize(...DS.TypeCap.body)
    }

    private func pageView(_ p: Page) -> some View {
        VStack(spacing: 16) {
            Image(systemName: p.symbol)
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(Color(hex: p.tint))
                .frame(width: 84, height: 84)
                .background(Circle().fill(Color(hex: p.tint).opacity(0.14)))
                .accessibilityHidden(true)
            Text(L(p.titleKey)).font(.system(size: 24, weight: .bold)).multilineTextAlignment(.center)
            ScrollView {
                Text(L(p.bodyKey)).font(.system(size: 15.5)).foregroundStyle(DS.Colors.text2)
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(.horizontal, 6)
        .accessibilityElement(children: .combine)
    }
}
