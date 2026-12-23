import UIKit
import SwiftUI
import Foundation

#if SPECTRUM_VISUAL_CAPTURE && targetEnvironment(simulator)
/// Test host only. Production ContentView and every Native file remain unchanged.
@main @MainActor struct PairedScreenFixture: App {
    @AppStorage(InterfaceLanguage.storageKey) private var interfaceLanguage = InterfaceLanguage.system
    @Environment(\.scenePhase) private var scenePhase
    @State private var systemLocale = InterfaceLanguage.system.locale
    let lane: String
    let nonce: String

    init() {
        let e = ProcessInfo.processInfo.environment
        guard let lane=e["PAIRED_LANE"], ["intro","portal"].contains(lane),
              let nonce=e["PAIRED_NONCE"], UUID(uuidString:nonce) != nil,
              Bundle.main.bundleIdentifier == "com.byterbrod.spectrum.visual" else {
            fatalError("Dedicated synthetic simulator launch required")
        }
        self.lane=lane; self.nonce=nonce
        let d=UserDefaults.standard
        let key="magic.visual.parity.nonce"
        if lane == "intro" {
            precondition(d.object(forKey:key) == nil && d.object(forKey:FirstExperienceState.completedKey) == nil)
            d.set(nonce,forKey:key)
        } else {
            precondition(d.string(forKey:key)==nonce)
        }
        d.set("ru",forKey:InterfaceLanguage.storageKey)
        d.set("Spectrum",forKey:SpectrumStyle.key)
        d.set(lane == "intro" ? "Classic" : "Minimal",forKey:"MT.theme")
        d.set(MusicAppearance.spectrum.rawValue,forKey:MusicAppearance.key)
        d.set(lane == "portal",forKey:FirstExperienceState.completedKey)
        d.set(false,forKey:FirstExperienceState.tipsKey)
        d.set(lane == "portal" ? "music" : "game",forKey:"MT.startupMode")
        d.set(true,forKey:WeeklyPreference.compare)
        d.set(true,forKey:WeeklyPreference.motion)
        d.set(false,forKey:WeeklyPreference.hours)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(\.locale,interfaceLanguage == .system ? systemLocale : interfaceLanguage.locale)
                .preferredColorScheme(.dark)
                .onChange(of:scenePhase) { phase in
                    if phase == .active { systemLocale=InterfaceLanguage.system.locale }
                }
                .task { await recordWindow() }
        }
    }

    private func recordWindow() async {
        let d=UserDefaults.standard
        for _ in 0..<90 {
            if let w=UIApplication.shared.connectedScenes.compactMap({$0 as? UIWindowScene})
                .flatMap({$0.windows}).first(where:{$0.isKeyWindow}),
               let s=w.windowScene?.screen, w.safeAreaInsets.top>0, w.safeAreaInsets.bottom>0 {
                do {
                    let date=WeeklyText.monday(Date()) // exact live production week; no fake clock
                    let formatter=ISO8601DateFormatter()
                    formatter.formatOptions=[.withFullDate]
                    formatter.timeZone=TimeZone(secondsFromGMT:0)!
                    let db=SpectrumStatistics.shared
                    let first=try await db.firstWeek()
                    let week=try await db.week(start:date)
                    let u=w.safeAreaInsets
                    let row:[String:Any]=["nonce":nonce,"lane":lane,
                        "lang":d.string(forKey:InterfaceLanguage.storageKey) ?? "",
                        "appLocale":L10n.locale.identifier,"utcOffset":TimeZone.current.secondsFromGMT(),
                        "width":w.bounds.width,"height":w.bounds.height,"scale":s.scale,
                        "top":u.top,"bottom":u.bottom,"left":u.left,"right":u.right,
                        "dark":w.traitCollection.userInterfaceStyle == .dark,
                        "reduced":UIAccessibility.isReduceMotionEnabled,"bold":UIAccessibility.isBoldTextEnabled,
                        "voiceOver":UIAccessibility.isVoiceOverRunning,"contentSize":w.traitCollection.preferredContentSizeCategory.rawValue,
                        "appearance":d.string(forKey:MusicAppearance.key) ?? "",
                        "gameStyle":d.string(forKey:SpectrumStyle.key) ?? "",
                        "utcMonday":formatter.string(from:date),
                        "noEarliestWeek":first == nil,"plays":week.count,"minutes":week.total,"trackCount":week.track.count]
                    let dir=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
                    let url=dir.appendingPathComponent("parity-\(nonce)-\(lane).json")
                    precondition(!FileManager.default.fileExists(atPath:url.path))
                    try JSONSerialization.data(withJSONObject:row,options:[.sortedKeys]).write(to:url,options:.atomic)
                } catch { assertionFailure("Cannot verify fresh native window/history") }
                return
            }
            try? await Task.sleep(nanoseconds:100_000_000)
        }
    }
}
#else
#error("PairedScreenFixture belongs only to a standalone iPhone simulator test")
#endif
