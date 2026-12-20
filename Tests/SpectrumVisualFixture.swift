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
                } else if ready && scenario.hasPrefix("telegram-") {
                    telegramCards
                } else if ready {
                    SpectrumModeHost(
                        musicMode: $music, gameTab: $gameTab, musicTab: $tab,
                        accent: surfaceAccent ?? .cyan,
                        canSwitch: true, showDock: true,
                        gameScene: { Color.black },
                        musicScene: {
                            OfflinePlayerView(game: game, close: {}, embeddedTab: $tab,
                                              reportAccent: { surfaceAccent = $0 })
                                .tint(scenario == "apple-gestures" ? Color.orange : nil)
                        }
                    )
                    .task {
                        guard scenario == "library" || scenario == "library-playlist" ||
                              scenario == "settings" || scenario.hasPrefix("settings-") ||
                              scenario.hasPrefix("wave-") else { return }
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

    // Both phases use production components and the three numbered covers
    // prepared below. No Telegram login, network request or live timer.
    private var telegramCards: some View {
        let appearance = UserDefaults.standard.string(forKey: MusicAppearance.key) ?? ""
        let skin = MusicAppearance(rawValue: appearance) ?? .spectrum
        let accent = Color(red: 0.835, green: 0.98, blue: 0.275)
        let tracks = Array(game.library.sorted { $0.title < $1.title }.prefix(3))
        let covers = tracks.compactMap { track in
            Game.displayCoverURL(track).flatMap { try? Data(contentsOf: $0) }
        }
        let titles = ["Late train", "City lights", "Through the rain", "At dawn"]
        let states: [TelegramCollectionRow.State] = [.saved, .failed, .downloading(0.625), .waiting]
        let rows = titles.indices.map { i in
            TelegramCollectionRow(id: i, title: titles[i], artist: "Spectrum QA",
                                  cover: i < covers.count ? covers[i] : nil, state: states[i])
        }
        let sleeve = SpectrumPlaylistArtwork(tracks: tracks, size: TelegramCollectionView.artSize(for: skin),
                                            palette: ThemeStyle.palette("Classic"))
        return ScrollView {
            VStack(spacing: 12) {
                TelegramCollectionView(title: "Night Drive", subtitle: "Spotify → Telegram", kind: .album,
                    count: 6, cover: covers.first, sleeve: nil, accent: accent, started: false, running: false,
                    rows: [], status: "", onGetAll: {}, retry: { _ in }, openLibrary: {}, cancel: {})
                TelegramCollectionView(title: "After Hours", subtitle: "Spotify → Telegram", kind: .playlist,
                    count: rows.count, cover: nil, sleeve: AnyView(sleeve), accent: accent,
                    started: true, running: true, rows: rows, status: "Downloading audio",
                    onGetAll: {}, retry: { _ in }, openLibrary: {}, cancel: {})
            }.padding(.horizontal, 16).padding(.vertical, 8)
        }
        .environment(\.musicAppearance, skin)
        .preferredColorScheme(.dark)
        .background((skin.apple ? Color.black : SpectrumStyle.base).ignoresSafeArea())
        .onAppear {
            let marker = URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Documents/spectrum-visual-state.txt")
            let state = "mode=\(scenario) skin=\(skin.rawValue) rows=\(rows.count) covers=\(covers.count)\n"
            try? state.write(to: marker, atomically: true, encoding: .utf8)
        }
    }

    // The recorded Apple transition needs several explicit cue changes in a
    // four-second window, including a wrapped line and non-Latin text.
    private static let motionLyrics = """
    [00:00.00]<00:00.00>Late <00:00.38>train
    [00:01.00]<00:01.00>City <00:01.42>lights
    [00:02.00]<00:02.00>Снова <00:02.46>ночь
    [00:03.00]<00:03.00>И <00:03.22>фонари <00:03.66>мелькают
    [00:04.20]<00:04.20>В <00:04.42>окне <00:04.81>вагона
    [00:05.30]<00:05.30>Тихий <00:05.76>свет
    [00:06.40]<00:06.40>Step <00:06.72>by <00:07.04>step
    [00:07.50]<00:07.50>We <00:07.75>head <00:08.15>home
    [00:08.60]<00:08.60>Through <00:09.10>the <00:09.37>rain
    [00:10.00]<00:10.00>Just <00:10.40>one <00:10.78>stop
    [00:11.40]<00:11.40>And <00:11.78>we <00:12.10>arrive
    [00:13.00]<00:13.00>At <00:13.68>dawn
    """

    // Hold the real button's highlighted state long enough for the recorder
    // to capture it. Separate UI tests tap the image to verify its action.
    static func previewCoverPress() async {
        func cover(in view: UIView) -> UIButton? {
            if let button = view as? UIButton, button.accessibilityIdentifier == "apple-player-artwork" {
                return button
            }
            for child in view.subviews {
                if let button = cover(in: child) { return button }
            }
            return nil
        }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
        let button = windows.compactMap { cover(in: $0) }.first
        button?.isHighlighted = true
        try? await Task.sleep(nanoseconds: 300_000_000)
        button?.isHighlighted = false
    }

    /// Exercise the shipping queue, ranker and AVAudioPlayer handoff in an
    /// isolated launch. The other captures retain the three 15-second clips.
    private func exerciseSmartPlayback() async -> String {
        let originals = game.library
        let source = Array(originals.prefix(2))
        guard source.count == 2, let folder = try? SongLibrary.trackFolder(),
              let sample = Bundle.main.url(forResource: "fixture-3", withExtension: "wav") else {
            return "failed setup"
        }
        let wave = SavedTrack(id: UUID(), title: "Wave candidate", filename: UUID().uuidString + ".wav",
                              fingerprint: "smart-fixture", duration: 32, userArtist: "Spectrum QA")
        let file = folder.appendingPathComponent(wave.filename)
        do { try FileManager.default.copyItem(at: sample, to: file) }
        catch { return "failed staging \(error)" }
        game.songLibrary.tracks = source + [wave]
        let defaults = UserDefaults.standard
        let permission = defaults.object(forKey: WaveTelegram.automaticEnabledKey)
        defaults.set(false, forKey: WaveTelegram.automaticEnabledKey)
        let player = OfflinePlayback()
        let settings = player.crossfade
        let first = source[0], next = source[1]
        let previousCue = player.crossfadeOverride(for: first)
        defer {
            player.stop()
            player.setSmartShuffle(false)
            player.setCrossfadeOverride(previousCue, for: first)
            player.setCrossfade(settings)
            defaults.set(permission, forKey: WaveTelegram.automaticEnabledKey)
            CloudPlaybackHistory.shared.restore(CloudPlaybackState())
            game.songLibrary.tracks = originals
            try? FileManager.default.removeItem(at: file)
        }
        // Wait on state, not an exact simulator scheduling interval. Eight
        // seconds is well before normal completion or an automatic end fade.
        @MainActor func waitFor(_ predicate: () -> Bool) async -> Bool {
            let deadline = ProcessInfo.processInfo.systemUptime + 8
            while !predicate() {
                guard !Task.isCancelled, player.error == nil,
                      ProcessInfo.processInfo.systemUptime < deadline else { return false }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            return true
        }
        @MainActor func failure(_ stage: String) -> String {
            "failed \(stage) playing=\(player.playing) time=\(player.clock.time) history=\(player.queue.history.count) error=\(player.error ?? "none")"
        }
        player.attach(game)
        player.select(first.id, source: source.map(\.id), autoplay: false)
        player.setSmartShuffle(true)
        guard await waitFor({ !player.loading && player.isWavePick(wave.id) }),
              player.smartShuffle, player.queue.upcoming == [next.id, wave.id] else { return failure("ranking") }
        player.resume()
        player.setCrossfadeOverride(TrackCrossfade(mode: .manual, start: 1, end: 2.5, curve: .sCurve), for: first)
        player.setCrossfade(CrossfadeSettings(enabled: true, duration: 2, curve: .equalPower,
                                              point: .end, beatSync: false, silenceDB: -80))
        guard await waitFor({ player.track?.id == next.id && player.playing }),
              player.queue.history == [first.id], player.queue.upcoming == [wave.id] else {
            return failure("handoff")
        }
        let overlap = player.clock.time
        guard overlap > 0.25 else { return failure("incoming restarted") }
        player.pause()
        player.seek(4)
        guard !player.playing, abs(player.clock.time - 4) < 0.1 else { return failure("paused seek") }
        player.resume()
        guard await waitFor({ player.playing && player.clock.time > 4.3 }),
              player.queue.history == [first.id], player.track?.id == next.id else { return failure("resume") }
        player.skip(1)
        guard await waitFor({ player.playing && player.clock.time > 0.1 }),
              player.track?.id == wave.id, player.isWavePick(wave.id),
              player.queue.history == source.map(\.id), player.queue.upcoming.isEmpty else { return failure("Wave") }
        return "passed overlap=\(overlap) seek=passed wave=passed"
    }

    private func prepare() async {
        // Each screenshot starts with repeat off and shuffle off. App launches now
        // persist these values, so explicitly reset only the simulator fixture.
        CloudPlaybackHistory.shared.restore(CloudPlaybackState())
        if scenario == "apple-gestures" {
            UserDefaults.standard.removeObject(forKey: MusicAppearance.miniProgressKey)
        }
        UserDefaults.standard.set(scenario != "spectrum" && scenario != "optical-border", forKey: "MT.offlinePlayer.vinylStyle")
        UserDefaults.standard.set(true, forKey: "MT.offlinePlayer.vinylMotion")
        UserDefaults.standard.set("Adaptive", forKey: "MT.theme")
        let recordingLyrics = scenario == "library-liquid"
        UserDefaults.standard.set(recordingLyrics || scenario == "apple-gestures" || scenario.hasPrefix("lyrics-"), forKey: "offline.wordMode")
        let lyrics = recordingLyrics ? Self.motionLyrics : """
        [00:00.00]<00:00.00>Test <00:01.00>lyrics
        [00:03:00]Second sample line
        [00:06.00]Третья строка
        """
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
                let id = try await game.importExternalAudio(file, title: titles[i], artist: "Spectrum QA",
                    archive: credit, fallbackCover: cover.jpegData(compressionQuality: 0.85),
                    synchronizedLyrics: lyrics)
                // Import can reuse a saved track by fingerprint across launches.
                if game.songLibrary.track(id: id)?.displayLyrics != lyrics {
                    game.songLibrary.setStudioLyrics(id, lyrics: lyrics)
                }
            } catch {
                failed = true
                return
            }
        }
        if scenario == "smart-playback" {
            let result = await exerciseSmartPlayback()
            let marker = URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Documents/spectrum-visual-state.txt")
            try? "mode=\(scenario) \(result)\n".write(to: marker, atomically: true, encoding: .utf8)
            return
        }
        if scenario == "apple-library-end", let audio = game.library.first {
            // A long in-memory queue using the imported audio. The last row
            // must be playable without pulling the scroll view past its end.
            UserDefaults.standard.set("Queue", forKey: "player.library.sort")
            let originals = Array(game.library.prefix(3))
            game.songLibrary.tracks = originals + ((originals.count + 1)...24).map { index in
                var item = SavedTrack(id: UUID(), title: "Library track \(index)",
                                      filename: audio.filename, fingerprint: "test-\(index)",
                                      duration: audio.duration)
                item.userArtist = "Spectrum QA"
                return item
            }
            tab = 0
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
        // Start on Library before mounting the player so the recording has no
        // artificial full-screen-to-mini transition at launch.
        if scenario == "library-liquid" || scenario == "library-classic" { tab = 0 }
        ready = true
    }
}
