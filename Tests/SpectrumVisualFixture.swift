import SwiftUI
import UIKit

/// Standalone simulator target, not bundled in the standard IPA. Uses the
/// production view, local audio importer, analysis, and transport.
@main @MainActor struct SpectrumVisualFixture: App {
    @StateObject private var game = Game()
    @State private var tab = 1
    @State private var gameTab = 1
    @State private var music = true
    @State private var ready = false
    @State private var failed = false
    @State private var surfaceAccent: Color?
    private let scenario = ProcessInfo.processInfo.environment["SPECTRUM_QA_CASE"] ?? "vinyl"

    var body: some Scene {
        WindowGroup {
            Group {
                if scenario == "artist-album-empty" {
                    ArtistAlbumVisualFixture(game: game)
                } else if ready {
                    SpectrumModeHost(
                        musicMode: $music, gameTab: $gameTab, musicTab: $tab,
                        accent: surfaceAccent ?? .cyan,
                        canSwitch: true, showDock: true,
                        gameScene: { Color.black },
                        musicScene: {
                            OfflinePlayerView(game: game, close: {}, embeddedTab: $tab,
                                              reportAccent: { surfaceAccent = $0 })
                        }
                    )
                    .task {
                        guard scenario.hasPrefix("library") || (scenario == "settings" || scenario.hasPrefix("settings-")) || scenario.hasPrefix("wave-") else { return }
                        try? await Task.sleep(nanoseconds: 300_000_000)
                        if !Task.isCancelled { tab = scenario.hasPrefix("settings") ? 2 : 0 }
                    }
                } else {
                    Text(failed ? "Fixture audio import failed" : "Loading fixture")
                }
            }
            .task { if scenario != "artist-album-empty", !ready && !failed { await prepare() } }
        }
    }

    private func prepare() async {
        // Each screenshot starts with repeat off and shuffle off. App launches now
        // persist these values, so explicitly reset only the simulator fixture.
        CloudPlaybackHistory.shared.restore(CloudPlaybackState())
        UserDefaults.standard.set(scenario != "spectrum" && scenario != "optical-border", forKey: "MT.offlinePlayer.vinylStyle")
        UserDefaults.standard.set(true, forKey: "MT.offlinePlayer.vinylMotion")
        UserDefaults.standard.set("Adaptive", forKey: "MT.theme")
        UserDefaults.standard.set(scenario.hasPrefix("lyrics-"), forKey: "offline.wordMode")
        guard let creditURL = URL(string: "https://example.invalid/synthetic-fixture") else { failed = true; return }
        let credit = ArchiveSourceCredit(details: creditURL, license: creditURL, album: "Synthetic Audio QA")
        let titles = [
            "012 / A very long bilingual title · Длинное название с мягкой прокруткой",
            "Second cover – violet",
            "Third cover – cyan"
        ]
        let colors: [UIColor] = [.systemPink, .systemPurple, .systemTeal]
        for i in titles.indices.reversed() {
            do {
                let file = Bundle.main.bundleURL.appendingPathComponent("fixture-\(i).wav")
                let cover = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 300)).image { context in
                    colors[i].setFill()
                    context.fill(CGRect(x: 0, y: 0, width: 300, height: 300))
                    UIColor.black.withAlphaComponent(0.40).setFill()
                    context.cgContext.fillEllipse(in: CGRect(x: 42, y: 42, width: 216, height: 216))
                    let label = "0\(i + 1)" as NSString
                    label.draw(at: CGPoint(x: 74, y: 99),
                               withAttributes: [.font: UIFont.monospacedSystemFont(ofSize: 92, weight: .heavy),
                                                .foregroundColor: UIColor.white])
                }
                _ = try await game.importExternalAudio(file, title: titles[i], artist: "Spectrum QA",
                    archive: credit, fallbackCover: cover.jpegData(compressionQuality: 0.85),
                    synchronizedLyrics: "[00:00.00]<00:00.00>Test <00:01.00>lyrics\n[00:03:00]Second sample line\n[00:06.00]Третья строка")
            } catch {
                failed = true
                return
            }
        }
        if scenario.hasPrefix("wave-") {
            let rect = CGRect(x: 0, y: 0, width: 400, height: 400)
            let cover = UIGraphicsImageRenderer(size: rect.size).image { context in
                UIColor(white: 0.87, alpha: 1).setFill()
                context.fill(rect)
                let cg = context.cgContext
                cg.translateBy(x: 203, y: 206)
                for i in 0..<18 {
                    cg.saveGState()
                    cg.rotate(by: CGFloat(i) * .pi / 9)
                    UIColor(white: CGFloat(i % 4) * 0.12 + 0.08, alpha: 0.88).setFill()
                    cg.fillEllipse(in: CGRect(x: -20, y: -127, width: 40, height: 122))
                    cg.restoreGState()
                }
                UIColor(white: 0.02, alpha: 1).setFill()
                cg.fillEllipse(in: CGRect(x: -58, y: -58, width: 116, height: 116))
            }
            let url = URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Documents/wave-reference-cover.jpg")
            try? cover.jpegData(compressionQuality: 0.9)?.write(to: url, options: .atomic)
        }
        if scenario == "library-playlist", !game.playlists.contains(where: { $0.name == "Fixture album" }) {
            _ = game.createPlaylist("Fixture album")
        }
        ready = true
    }
}
