import SwiftUI
import UIKit
import QuartzCore
import AVFoundation
import UniformTypeIdentifiers
import Combine
import CryptoKit

@main struct MagicTilesApp: App {
    @AppStorage(InterfaceLanguage.storageKey) private var interfaceLanguage = InterfaceLanguage.system
    @Environment(\.scenePhase) private var scenePhase
    @State private var systemLocale = InterfaceLanguage.system.locale

    var body: some Scene {
        WindowGroup {
            ContentView()
#if !SPECTRUM_VISUAL_CAPTURE
                .task { @MainActor in TelegramMusicSession.shared.restore() }
#endif
                .environment(\.locale, interfaceLanguage == .system ? systemLocale : interfaceLanguage.locale)
                .onChange(of: scenePhase) { phase in
                    if phase == .active { systemLocale = InterfaceLanguage.system.locale }
                }
        }
    }
}
