import SwiftUI
import UIKit
import AVFoundation
import MediaPlayer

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
                if scenario == "weekly" {
                    WeeklyVisualFixture()
                } else if scenario == "artist-album-empty" {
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
            .task { if scenario != "weekly", scenario != "artist-album-empty", !ready && !failed { await prepare() } }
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
        guard player.queue.shuffleMode == .off else { return failure("initial shuffle") }
        player.cycleShuffle()
        guard player.queue.shuffleMode == .regular, player.queue.upcoming == [next.id],
              !player.isWavePick(next.id) else { return failure("regular shuffle") }
        player.cycleShuffle()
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
        player.cycleShuffle()
        guard player.queue.shuffleMode == .off, player.track?.id == wave.id, player.isWavePick(wave.id),
              player.playing, player.queue.upcoming.isEmpty else { return failure("shuffle off") }
        return "passed overlap=\(overlap) seek=passed wave=passed shuffleCycle=passed"
    }

    /// Exercise the Photos transfer's processing and library commit path with
    /// generated media. This launch never opens Photos or edits the QA songs.
    @available(iOS 26.0, *)
    private func exerciseMotionCover() async throws -> String {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let clip = folder.appendingPathComponent("portrait.mp4")
        try await MotionArtworkVideoTests.writeMovie(clip, width: 192, height: 256)
        guard let wav = Bundle.main.url(forResource: "fixture-0", withExtension: "wav") else { return "failed WAV" }
        let video = AVURLAsset(url: clip), sound = AVURLAsset(url: wav)
        let input = AVMutableComposition()
        let range = CMTimeRange(start: .zero, duration: try await video.load(.duration))
        for (type, asset) in [(AVMediaType.video, video), (AVMediaType.audio, sound)] {
            guard let from = try await asset.loadTracks(withMediaType: type).first,
                  let to = input.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { return "failed input tracks" }
            try to.insertTimeRange(range, of: from, at: .zero)
        }
        guard let exporter = AVAssetExportSession(asset: input, presetName: AVAssetExportPresetPassthrough)
        else { return "failed input session" }
        let source = folder.appendingPathComponent("with-audio.mov")
        try await exporter.export(to: source, as: .mov)
        let original = AVURLAsset(url: source)
        guard try await original.loadTracks(withMediaType: .audio).count == 1 else { return "failed source audio" }

        let selection = try await SelectedMotionCover.prepare(source)
        defer { withExtendedLifetime(selection) {} }
        guard let jpeg = UIImage(data: selection.preview), MotionArtworkRatio(size: jpeg.size) == .portrait
        else { return "failed preview" }
        let track = SavedTrack(id: UUID(), title: "Test", filename: "fixture.wav",
                               fingerprint: UUID().uuidString, duration: 15)
        let library = SongLibrary(tracks: [track], playlists: [], saveTracks: { _ in }, savePlaylists: { _ in })
        let audio = folder.appendingPathComponent(track.filename)
        try files.copyItem(at: wav, to: audio)
        defer { try? SongLibrary.removeFiles(library.tracks[0], audio: audio) }
        guard let embedded = SongLibrary.coverURL(track), let custom = SongLibrary.customCoverURL(track)
        else { return "failed cover paths" }
        try selection.preview.write(to: embedded)
        guard await exerciseWaveHandoff(cover: embedded) else { return "failed Now Playing handoff" }
        func save(_ data: Data?, motion: URL? = nil, restore: Bool = false) -> Bool {
            library.updateSongInfo(track.id, title: track.title, artist: "QA", cover: data,
                                   restoreCover: restore, motion: motion).isEmpty
        }
        guard save(selection.preview, motion: selection.url),
              let first = SongLibrary.customMotionCoverURL(library.tracks[0]),
              SongLibrary.displayCoverURL(library.tracks[0]) == custom,
              try Data(contentsOf: custom) == selection.preview else { return "failed save" }
        let restored = try JSONDecoder().decode(SavedTrack.self, from: JSONEncoder().encode(library.tracks[0]))
        guard SongLibrary.customMotionCoverURL(restored) == first,
              !save(selection.preview, motion: folder.appendingPathComponent("missing.mov")),
              SongLibrary.customMotionCoverURL(library.tracks[0]) == first else { return "failed rollback" }
        guard save(selection.preview), !files.fileExists(atPath: first.path),
              SongLibrary.customMotionCoverURL(library.tracks[0]) == nil else { return "failed static replacement" }
        guard save(selection.preview, motion: selection.url),
              let second = SongLibrary.customMotionCoverURL(library.tracks[0]), second != first,
              save(nil, restore: true), !files.fileExists(atPath: second.path),
              !files.fileExists(atPath: custom.path), SongLibrary.displayCoverURL(library.tracks[0]) == embedded
        else { return "failed embedded restore" }
        guard save(selection.preview, motion: selection.url),
              let saved = SongLibrary.customMotionCoverURL(library.tracks[0]) else { return "failed final save" }
        try files.removeItem(at: selection.url)
        let pinned = try await MotionArtworkClip(file: saved, id: saved.lastPathComponent)
        guard pinned.ratio == .portrait else { return "failed saved movie" }
        try SongLibrary.removeFiles(library.tracks[0], audio: audio)
        guard [saved, custom, embedded, audio].allSatisfy({ !files.fileExists(atPath: $0.path) }),
              withExtendedLifetime(pinned, { files.fileExists(atPath: pinned.url.path) })
        else { return "failed delete" }
        return "passed preview=passed silent=passed save=passed restore=passed delete=passed"
    }

    private func exerciseWaveHandoff(cover: URL) async -> Bool {
        let session = OfflineNowPlaying()
        let player = OfflinePlayback()
        session.activate(player: player)
        defer { session.deactivate() }
        let song = WaveCandidate(id: "qa-wave", title: "Test", artist: "Test", artwork: cover,
                                 album: "Album", backend: .telegramQuery, canSave: false)
        session.updateWave(track: song, duration: 60, time: 0, playing: true)
        for _ in 0..<100 {
            if session.info[MPMediaItemPropertyArtwork] != nil { break }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        guard let installed = session.info[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork else { return false }
        session.updateWave(track: song, duration: 60, time: 12, playing: true)
        guard (session.info[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork) === installed,
              session.info[MPMediaItemPropertyAlbumTitle] as? String == "Album",
              session.info[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double == 12,
              session.info[MPNowPlayingInfoPropertyPlaybackRate] as? Double == 1 else { return false }
        let next = WaveCandidate(id: "next", title: "Next", artist: "Test", backend: .telegramQuery, canSave: false)
        session.updateWave(track: next, duration: 0, time: 7, playing: false)
        return session.info[MPMediaItemPropertyArtwork] == nil &&
            session.info[MPMediaItemPropertyAlbumTitle] == nil &&
            session.info[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double == 7 &&
            session.info[MPNowPlayingInfoPropertyPlaybackRate] as? Double == 0
    }

    private func prepare() async {
        if scenario == "settings-hold-liquid" {
            // The game and all three music docks share the same touch clock.
            precondition(ModeHoldControl.indicatorProgress(after: 0.30) == 0)
            precondition(abs(ModeHoldControl.indicatorProgress(after: 0.475) - 0.5) < 0.001)
            precondition(ModeHoldControl.indicatorProgress(after: 0.649) < 1)
            precondition(ModeHoldControl.indicatorProgress(after: 0.65) == 1)
        }
        if scenario == "motion-cover" {
            let result: String
            if #available(iOS 26.0, *) {
                do { result = try await exerciseMotionCover() }
                catch { result = "failed \(error)" }
            } else { result = "requires iOS 26" }
            let marker = URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Documents/spectrum-visual-state.txt")
            try? "mode=\(scenario) \(result)\n".write(to: marker, atomically: true, encoding: .utf8)
            return
        }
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
        if scenario == "library-liquid" || scenario == "library-classic" || TelegramLayoutFixture.enabled { tab = 0 }
        ready = true
    }
}

/// Run the recorded completion transition in the production Online page. Geometry
/// is observed without publishing back into SwiftUI or triggering extra layouts.
@MainActor enum TelegramLayoutFixture {
    static let mode = ProcessInfo.processInfo.environment["SPECTRUM_QA_CASE"] ?? ""
    static let enabled = mode.hasPrefix("online-")
    static var mini = CGRect.zero
    static var viewport = CGRect.zero
    private static var origin: CGFloat?
    private static var drift: CGFloat = 0
    static var back = CGRect.zero {
        didSet {
            if let origin { drift = max(drift, abs(back.minY - origin)) }
        }
    }

    static func prepare(game: Game, imports: PlayerArtistImports) {
        guard let link = SpotifyCollectionLink.parse("spotify:album:0000000000000000000000") else { return }
        let rows = (1...10).map { index in
            TelegramCollectionRow(id: index, title: index == 10 ? "Through the rain and the city lights" : "Night train \(index)",
                                  artist: "Spectrum QA", cover: nil, state: index == 10 ? .downloading(0) : .saved)
        }
        let offer = TelegramCollectionOffer(source: .spotify(link), bot: 1, requestID: 1, cardID: 2,
            card: .init(kind: .album, title: "Night Drive", artist: "Spectrum QA", count: rows.count, coverFileID: nil),
            choice: .init(chatID: 1, messageID: 2, label: "Get all", data: "fixture"))
        let cover = game.library.first.flatMap { Game.displayCoverURL($0) }.flatMap { try? Data(contentsOf: $0) }
        TelegramMusicSession.shared.loadCollectionFixture(offer, cover: cover)
        imports.loadCollectionFixture(rows, owner: game.accountOwner, status: "Downloading audio", active: true)
    }

    static func exercise(reader: ScrollViewProxy, imports: PlayerArtistImports, skin: MusicAppearance) async {
        let file = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents/online-visual-state.txt")
        func write(_ result: String) {
            let detail = "mode=\(mode) skin=\(skin.rawValue) \(result) drift=\(drift) back=\(back) viewport=\(viewport) mini=\(mini)\n"
            try? detail.write(to: file, atomically: true, encoding: .utf8)
        }
        // Wait for the navigation push and for SwiftUI to measure the lazy rows.
        try? await Task.sleep(nanoseconds: 900_000_000)
        for _ in 0..<12 {
            guard !Task.isCancelled else { return }
            reader.scrollTo("telegram-back", anchor: .bottom)
            try? await Task.sleep(nanoseconds: 140_000_000)
            if !mini.isEmpty && !viewport.isEmpty && !back.isEmpty && abs(back.maxY - viewport.maxY) < 1 { break }
        }
        guard !mini.isEmpty, !viewport.isEmpty, back.height >= 43, abs(back.maxY - viewport.maxY) < 1,
              var last = imports.collectionRows.last else { write("failed to scroll"); return }
        origin = back.minY
        drift = 0
        defer { origin = nil }
        let owner = imports.collectionOwner
        for step in 1...8 {
            let running = step < 8
            last.state = running ? .downloading(Double(step) / 8) : .saved
            var rows = imports.collectionRows
            rows[rows.count - 1] = last
            let status = running ? "Downloading audio · \(last.title)" : "Saved to music library"
            imports.loadCollectionFixture(rows, owner: owner, status: status, active: running)
            try? await Task.sleep(nanoseconds: running ? 100_000_000 : 500_000_000)
            guard !Task.isCancelled else { return }
            guard !mini.isEmpty, back.minY >= viewport.minY, back.maxY <= viewport.maxY + 1,
                  viewport.maxY <= mini.minY + 1, drift < 1 else {
                write("overlap or layout shift step=\(step)")
                return
            }
        }
        write("stable=passed")
    }
}
