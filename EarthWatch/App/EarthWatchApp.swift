// OiOi Earth Watch · OiOi 地球瞭望 · OiOi 地球ウォッチ
// Copyright (c) 2026 Lixin Yin. MIT License.
// Includes ideas and data-source logic adapted from simplifaisoul/osiris (MIT); see About.
//
// 1.0: no accounts, no push notifications, no server of our own required. Favourites and watched
// regions live on the device (LocalLibrary). Region earthquake alerts are planned for a later version.

import SwiftUI

@main
struct EarthWatchApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .task {
                    Haptics.prepare()
                    await model.start()
                }
                .onChange(of: scenePhase) { _, phase in model.scenePhaseChanged(phase) }
        }
    }
}
