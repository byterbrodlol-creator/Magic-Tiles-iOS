import SwiftUI
import AVFoundation

/// The music mode does not select a gameplay chart, modify records, or
/// start the analysis engine. It consumes the existing local catalogue.
@MainActor struct OfflinePlayerView: View {
    @ObservedObject var game: Game
    @StateObject private var player = OfflinePlayback()
    var close: () -> Void
    var embeddedTab: Binding<Int>? = nil
    var gameplayAudioActive = false
    var reportAccent: ((Color) -> Void)? = nil
    var weeklyProfile: AccountProfile?
    var openWeeklyProfile: (CGRect) -> Void = { _ in }
    @State private var weeklyTravel: CGFloat = 0
    @State private var artistName: String?
    @State private var artistPath: [String] = []
    @StateObject private var artistImports = PlayerArtistImports()
    @State private var telegram = false
    @State private var cloudSettings = false
    @State private var visibleCaption = OfflineTrackCaption(title: "", artist: "")
    @State private var captionDirection = 1
    @AppStorage(MusicAppearance.key) private var appearance = MusicAppearance.spectrum
    private var skin: MusicAppearance { appearance.effective }
    @State private var appleWave = false
    @State private var compactDock = false
    @State private var standaloneTab = 1
    @State private var playerOrigin = 0
    private var musicTab: Binding<Int> { embeddedTab ?? $standaloneTab }
    private var compactBar: Bool {
        compactDock && skin.glass && (activeTab == 0 || (appleExpanded && playerOrigin == 0)) && !appleWave
    }
    private var chromeHeight: CGFloat {
        (skin.glass ? 72 : 52) + (player.track == nil || appleWave ? 0 : 64)
    }
    private var activeTab: Int { skin.apple ? musicTab.wrappedValue : (embeddedTab?.wrappedValue ?? 1) }
    private var libraryVisible: Bool { library || activeTab == 0 }
    private var appleExpanded: Bool { skin.apple && activeTab == 1 && player.track != nil }
    private var settingsVisible: Bool { settings || activeTab == 2 || (appleExpanded && playerOrigin == 2) }
    @AppStorage("MT.volume") private var playbackVolume = 1.0
    @AppStorage("MT.theme") private var theme = "Classic"
    @AppStorage("MT.customThemeRevision") private var themeRevision = 0
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("MT.offlinePlayer.vinylStyle") private var vinylStyle = true
    @AppStorage("MT.offlinePlayer.vinylMotion") private var vinylMotion = true
    @AppStorage("MT.offlinePlayer.lockScreenFavorite") private var lockScreenFavorite = true
    @AppStorage("MT.offlinePlayer.lockScreenImmersive") private var lockScreenImmersive = true
    @AppStorage("MT.offlinePlayer.lockScreenMotion") private var lockScreenMotion = false
    @State private var library = false
    @State private var waveDockAccent: Color?
    private var visibleDockAccent: Color { (libraryVisible && !settingsVisible ? waveDockAccent : nil) ?? accent }
    @State private var addOnly = false
    @State private var queue = false
    @State private var lyrics = false
    @State private var settings = false
    @State private var lastDirection = 1
    @State private var coverEvent = OfflineCoverEvent()
    @State private var wave = true
    @GestureState private var coverGestureActive = false
    @State private var coverDrag: CGFloat = 0
    @State private var coverPageWidth: CGFloat = 1
    @State private var coverSettlement: Task<Void, Never>?
    @State private var pendingCoverDirection: Int?
    @State private var nextTrigger = 0
    @State private var prevTrigger = 0
    @State private var shuffleTrigger = 0
    @State private var repeatTrigger = 0

    private var accent: Color {
        if skin.apple { return MusicAppearance.tint }
        _ = themeRevision
        return SpectrumStyle.accent(theme == "Adaptive" ? (player.adaptiveAccent ?? ThemeStyle.fallbackAdaptive.accent) : ThemeStyle.accent(theme))
    }
    private var motion: Animation? { reduced ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.30) }
    var body: some View {
        GeometryReader { geo in
            ZStack {
                if skin.apple {
                    // System menus inherit the host game's tint unless the
                    // music scene sets its own. Tab selection is independent.
                    appleScene.tint(.white)
                } else {
                ScrollView(showsIndicators: false) {
                    let width = min(geo.size.width, 540)
                    VStack(spacing: 0) {
                        if embeddedTab == nil { vinylNavigation } else { Color.clear.frame(height: 12) }
                        playerSurface(width: width, stageHeight: coverSize(for: width) + 24)
                        lyricsCard.padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 20)
                    }
                    .frame(width: width)
                    .frame(maxWidth: .infinity)
                }.zIndex(0)
                 .offset(x: !reduced && artistName != nil ? -geo.size.width * 0.22 : 0)
                 .allowsHitTesting(!libraryVisible && !queue && !lyrics && !settingsVisible && artistName == nil)
                 .accessibilityHidden(libraryVisible || queue || lyrics || settingsVisible || artistName != nil)
                }
                if let name = artistName {
                    NavigationStack(path: $artistPath) {
                        artistScreen(name)
                            .navigationDestination(for: String.self) { related in artistScreen(related) }
                    }
                    .tint(skin.apple ? .white : accent)
                    .transition(reduced ? .opacity : .move(edge: .trailing))
                    .zIndex(9)
                }
                if libraryVisible && !skin.apple {
                    OfflinePlayerLibrary(game: game, player: player, imports: artistImports, accent: accent, addOnly: addOnly, vinyl: vinylStyle && vinylMotion, vinylStyle: vinylStyle, close: hideLibrary,
                                         waveAccentChanged: { waveDockAccent = $0 }, openTelegramSetup: { telegram = true })
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(playerBackground)
                        .transition(reduced ? .identity : .opacity.combined(with: .offset(x: 12)))
                        .zIndex(10)
                }
                if lyrics, let track = player.track {
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            Button(action: hideLyrics) {
                                OfflineGlyph("chevron.left", size: 22).frame(width: 44, height: 44).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel(L10n.text("Offline back to player"))
                            Text(L10n.text("Lyrics")).font(.system(size: 26, weight: .bold))
                            Spacer()
                        }
                        OfflinePanelMini(track: track, player: player, accent: accent, vinyl: vinylStyle && vinylMotion,
                            vinylStyle: vinylStyle, artworkAction: hideLyrics)
                        OfflinePlayerLyrics(raw: track.displayLyrics, accent: accent, clock: player.clock,
                            full: true, vinyl: vinylStyle, seek: player.seek, expand: {})
                            .id(track.id)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }.padding(.horizontal, 16).frame(maxWidth: 540)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(playerBackground)
                        .transition(reduced ? .identity : .opacity.combined(with: .offset(y: 12))).zIndex(20)
                }
                if queue {
                    Color.black.opacity(0.55).onTapGesture { hideQueue() }.zIndex(30)
                    VStack {
                        Spacer(minLength: 0)
                        OfflineQueuePanel(player: player, accent: accent, vinyl: vinylStyle && vinylMotion, vinylStyle: vinylStyle, close: hideQueue, add: { withAnimation(motion) { queue = false; addOnly = true; library = true } })
                            .frame(height: min(geo.size.height, max(320, geo.size.height * 0.70)))
                    }.transition(reduced ? .identity : .move(edge: .bottom)).zIndex(31)
                }
                if settingsVisible {
                    OfflinePlayerSettings(player: player, theme: $theme, vinylStyle: $vinylStyle, vinylMotion: $vinylMotion,
                        accent: accent, sleepMinutes: player.sleepMinutes, setSleep: player.setSleep, close: hideSettings,
                        embedded: embeddedTab != nil || skin.apple, dockInset: skin.apple ? chromeHeight : 0, openTelegram: { telegram = true }, openCloud: { cloudSettings = true },
                        weeklyProfile: weeklyProfile, openWeeklyProfile: openWeeklyProfile, stageHeight: geo.size.height)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(!appleExpanded && artistName == nil)
                        .accessibilityHidden(appleExpanded || artistName != nil)
                        .transition(reduced ? .identity : .opacity.combined(with: .offset(x: 12))).zIndex(skin.apple ? 4 : 41)
                }
            }
        }.background((skin.apple ? Color.black : playerBackground).ignoresSafeArea()).foregroundStyle(OfflinePlayerPalette.text)
            .preferredColorScheme(.dark)
            .onPreferenceChange(WeeklyTravel.self) { weeklyTravel = $0 }
            .onAppear { player.attach(game); reportAccent?(visibleDockAccent) }
            .onChange(of: playbackVolume) { player.setVolume($0) }
            .onChange(of: visibleDockAccent) { color in
                withAnimation(reduced ? nil : SpectrumStyle.motion(SpectrumStyle.open)) { reportAccent?(color) }
            }
            .onChange(of: gameplayAudioActive) { active in if active { player.remotePause() } }
            .onChange(of: activeTab) { tab in
                if !skin.glass || tab == 2 { compactDock = false }
                artistName = nil; artistPath = []
                cancelCoverSettlement()
                queue = false; lyrics = false; library = false; addOnly = false; settings = false
            }
            .fullScreenCover(isPresented: $cloudSettings) {
                NavigationStack {
                    CloudPageView(title:"CLOUD",accent:skin.apple ? .white : accent) {
                        CloudSettings(game:game,accent:skin.apple ? .white : accent)
                    }.toolbar {
                        if skin.apple || !SpectrumStyle.enabled {
                            ToolbarItem(placement:.cancellationAction) {
                                Button(L10n.text("Back")) { cloudSettings = false }
                            }
                        }
                    }
                }
            }
            .fullScreenCover(isPresented: $telegram) {
                TelegramMusicView(game: game, player: player, imports: artistImports, accent: accent, onPlay: {
                    telegram = false
                    hideSettings()
                })
            }
#if SPECTRUM_VISUAL_CAPTURE
            .task { await driveVisualFixture() }
#else
            .task(id: automaticLyricsKey) { [key = automaticLyricsKey] in
                guard let key, !Task.isCancelled else { return }
                await game.fetchAutomaticPlayerLyrics(for: key)
            }
#endif
            .onDisappear { cancelCoverSettlement(); player.stop() }
            .onReceive(NotificationCenter.default.publisher(for:CloudPlaybackHistory.restored)) { _ in player.restoreQueue() }
            .onChange(of: game.library.map(\.id)) { _ in player.reconcile() }
            .onChange(of: game.accountOwner) { _ in player.profileChanged() }
            .onChange(of: player.track?.customCoverVersion) { _ in player.refreshLockScreen() }
            .onChange(of: [lockScreenFavorite, lockScreenImmersive, lockScreenMotion, player.track?.favorite == true]) { _ in player.refreshLockScreen() }
            .onChange(of: scenePhase) { phase in player.setForeground(phase == .active) }
            .onChange(of: wave) { _ in react(.wave) }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { event in
                if (event.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue { player.remotePause() }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { event in
                if (event.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { player.remotePause() }
            }
            .alert(L10n.text("Offline playback failed"), isPresented: Binding(get: { player.error != nil }, set: { _ in })) {
                Button(L10n.text("Close")) { player.clearError() }
            } message: { Text(L10n.text(player.error ?? "Offline playback failed")) }
            .environment(\.musicAppearance, skin)
    }

    @ViewBuilder private var appleScene: some View {
        let expanded = appleExpanded
        OfflinePlayerLibrary(game: game, player: player, imports: artistImports, accent: accent,
            close: hideLibrary, waveAccentChanged: { appleWave = $0 != nil }, openTelegramSetup: { telegram = true },
            inactive: expanded || settingsVisible, dockInset: chromeHeight, minimizeDock: { compact in
                guard compactDock != compact else { return }
                withAnimation(reduced ? nil : .spring(response: 0.32, dampingFraction: 0.9)) { compactDock = compact }
            })
            .opacity(settingsVisible ? 0 : 1)
            .allowsHitTesting(!expanded && !settingsVisible && artistName == nil)
            .accessibilityHidden(expanded || settingsVisible || artistName != nil)
        MusicPlayerChrome(game: game, player: player, imports: artistImports,
            tab: musicTab, previousTab: $playerOrigin, waveActive: appleWave, compact: compactBar,
            restoreBar: { compactDock = false }, artist: { name in
                withAnimation(reduced ? nil : .spring(response: 0.41, dampingFraction: 0.93)) { artistName = name }
            }, exit: close, telegram: { telegram = true })
            .offset(y: weeklyTravel * (chromeHeight + 40))
            .allowsHitTesting(artistName == nil && weeklyTravel == 0)
            .accessibilityHidden(artistName != nil || weeklyTravel > 0)
            .zIndex(5)
    }

#if SPECTRUM_VISUAL_CAPTURE
    /// Verify the actual hit target in the simulator window before dispatching
    /// the control event. Calling the playback methods alone misses overlays.
    private func exerciseMiniTransport() async -> Bool {
        guard let original = player.track?.id else { return false }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
        func find(_ view: UIView, _ id: String) -> UIButton? {
            if let button = view as? UIButton, button.accessibilityIdentifier == id { return button }
            for child in view.subviews {
                if let button = find(child, id) { return button }
            }
            return nil
        }
        func tap(_ id: String) -> Bool {
            for window in windows where !window.isHidden {
                guard let button = find(window, id) else { continue }
                let center = CGPoint(x: button.bounds.midX, y: button.bounds.midY)
                guard let target = window.hitTest(button.convert(center, to: window), with: nil),
                      target === button || target.isDescendant(of: button) else { continue }
                button.sendActions(for: .touchUpInside)
                return true
            }
            return false
        }
        try? await Task.sleep(nanoseconds: 600_000_000)
        guard tap("music.mini.toggle"), player.artworkPlaying else { return false }
        try? await Task.sleep(nanoseconds: 750_000_000)
        guard tap("music.mini.toggle"), !player.artworkPlaying else { return false }
        try? await Task.sleep(nanoseconds: 600_000_000)
        guard tap("music.mini.next"), let next = player.track?.id, next != original else { return false }
        try? await Task.sleep(nanoseconds: 600_000_000)
        // Reset the fixture queue as well as the current item so the recording
        // still has a visible upcoming song after the next transport action.
        player.select(original, source: player.queue.order, autoplay: false)
        for _ in 0..<100 {
            if !player.loading && !player.seekPeaks.isEmpty { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return activeTab == 0
    }

    private func driveVisualFixture() async {
        let scenario = ProcessInfo.processInfo.environment["SPECTRUM_QA_CASE"]
        try? await Task.sleep(nanoseconds: 750_000_000)
        guard !Task.isCancelled else { return }
        if scenario == "queue" {
            queue = true
        } else if scenario == "rail" {
            wave = false
        } else if let scenario, ["prism-all", "prism-one", "crosslight", "optical-border"].contains(scenario) {
            player.resume()
            if scenario != "crosslight" {
                repeatTrigger += 1; player.cycleRepeat()
                if scenario != "prism-all" {
                    repeatTrigger += 1; player.cycleRepeat()
                }
            }
            if scenario == "crosslight" || scenario == "optical-border" {
                shuffleTrigger += 1; player.cycleShuffle()
            }
        } else if scenario == "motion" {
            player.resume()
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            shuffleTrigger += 1; player.cycleShuffle()
            repeatTrigger += 1; player.cycleRepeat()
            withAnimation(motion) { coverDrag = -0.12 * coverPageWidth }
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(motion) { coverDrag = 0 }
            withAnimation(motion) { wave = false }
            try? await Task.sleep(nanoseconds: 420_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(motion) { skip(1); wave = true }
            repeatTrigger += 1; player.cycleRepeat()
        }
        for _ in 0..<100 {
            if Task.isCancelled { return }
            if coverSettlement == nil && player.duration > 0 && !player.seekPeaks.isEmpty { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        var lyricsState = ""
        if scenario == "library-classic" || scenario == "library-liquid" {
            let passed = await exerciseMiniTransport()
            lyricsState = passed ? " miniTransport=passed" : " miniTransport=failed"
            if passed && scenario == "library-liquid" {
                NotificationCenter.default.post(name: Notification.Name("QA.MusicTransition"), object: nil)
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
        if scenario == "artist-liquid" { artistName = player.track?.artist }
        if scenario == "lyrics-words" || scenario == "lyrics-lines" {
            guard let track = player.track, player.duration > 5 else { return }
            player.remotePause()
            player.seek(scenario == "lyrics-words" ? 1.25 : 3.60)
            lyrics = true
            let lines = TimedLyrics.parse(track.displayLyrics)
            let index = TimedLyrics.index(at: player.clock.time, in: lines)
            guard let index else { return }
            let words = lines[index].words.count
            lyricsState = " lyrics=\(lyrics) lyricLine=\(index) explicitWords=\(words)"
        }
        let state = "mode=\(scenario ?? "none") wave=\(wave) queue=\(queue) peaks=\(player.seekPeaks.count) duration=\(player.duration) repeat=\(player.queue.repeatMode.rawValue) shuffle=\(player.queue.shuffle)\(lyricsState)\n"
        let destination = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents/spectrum-visual-state.txt")
        try? state.write(to: destination, atomically: true, encoding: .utf8)
    }
#endif

    private var playerBackground: Color { vinylStyle ? OfflinePlayerPalette.background : SpectrumStyle.base }

    private func playerSurface(width: CGFloat, stageHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            trackIndicator.padding(.horizontal, 16)
            covers(width: width, height: stageHeight)
            metadata.padding(.horizontal, 16)
            seek.padding(.horizontal, 16)
            transport(width: width - 32).frame(height: 66).padding(.horizontal, 16)
            if embeddedTab != nil {
                queueShortcut
            } else {
            HStack(spacing: 0) {
                artworkAction("Library", track: player.track) { showLibrary(false) }
                divider
                artworkAction("Offline queue", track: player.track(player.queue.nextPreview), count: player.queue.upcoming.count) {
                    react(.queue)
                    withAnimation(reduced ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.36)) { queue = true }
                }
                divider
                settingsMenu
            }
            .frame(height: 58)
            .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.13)).frame(height: 1) }
            .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.13)).frame(height: 1) }
            .padding(.horizontal, 16)
            }
        }.frame(width: width).frame(maxWidth: .infinity)
    }

    private var queueShortcut: some View {
        Button {
            react(.queue)
            withAnimation(reduced ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.36)) { queue = true }
        } label: {
            HStack(spacing: 10) {
                OfflineChangingArtwork(track: player.track(player.queue.nextPreview), size: 35)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.text("Offline queue")).font(.system(size: 14, weight: .bold))
                    Text(L10n.text("Next track")).font(.system(size: 11)).foregroundStyle(OfflinePlayerPalette.muted)
                }
                Spacer(minLength: 0)
                Text(String(player.queue.upcoming.count)).font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(OfflinePlayerPalette.muted)
                OfflineGlyph("chevron.left", size: 18).rotationEffect(.degrees(180))
            }.padding(.horizontal, 2).frame(minHeight: 54).contentShape(Rectangle())
        }.buttonStyle(OfflineArtworkPressStyle())
            .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.13)).frame(height: 1) }
            .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.13)).frame(height: 1) }
            .padding(.horizontal, 16).padding(.top, 4)
    }

    private var divider: some View { Rectangle().fill(.white.opacity(0.13)).frame(width: 1, height: 56) }

    @ViewBuilder private var lyricsCard: some View {
        if let track = player.track {
            OfflinePlayerLyrics(raw: track.displayLyrics, accent: accent, clock: player.clock, full: false, vinyl: vinylStyle,
                seek: player.seek, expand: { withAnimation(motion) { lyrics = true } })
                .id(track.id)
        }
    }

    private var automaticLyricsKey: PlayerLyricsLookupKey? {
        // Only the current saved recording, never the whole library or a transient preview.
        guard !gameplayAudioActive, player.archiveSong == nil,
              let track = player.track else { return nil }
        return PlayerLyricsLookupKey(track)
    }

    private var settingsMenu: some View {
        Button { withAnimation(reduced ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.36)) { settings = true } } label: {
            OfflineGlyph("ellipsis", size: 27).frame(width: 48, height: 58)
                .contentShape(Rectangle())
        }.buttonStyle(OfflineArtworkPressStyle()).frame(width: 48).layoutPriority(1).accessibilityLabel(L10n.text("Settings"))
    }

    private var vinylNavigation: some View {
        HStack {
            Button { close() } label: {
                OfflineGlyph("chevron.left", size: 21).frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(L10n.text("Offline back to game"))
            Spacer()
        }.padding(.horizontal, 16)
    }

    private var trackIndicator: some View {
        // The rail follows the live playback sequence rather than unrelated
        // catalogue indices (which jump when a queue is shuffled or reordered).
        let count = player.queue.progressCount
        let current = player.archiveRecording == nil ? player.queue.progressIndex : nil
        let destination = player.queue.progressDestination(coverDrag < 0 ? 1 : -1)
        let fraction = min(1, abs(coverDrag) / max(1, coverPageWidth))
        return HStack(spacing: 9) {
            OfflineTrackStrip(count: count,
                weights: OfflineTrackWeights(current: current, destination: destination, fraction: Double(fraction)),
                accent: accent)
                .animation(motion, value: current)
                .animation(reduced ? nil : OfflineAccentMotion.transition, value: accent)
                .frame(height: 4)
            Text("\(current.map { $0 + 1 } ?? 0)/\(count)")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(OfflinePlayerPalette.muted)
                .fixedSize()
        }.frame(height: 20).accessibilityElement(children: .combine)
    }

    private func artworkAction(_ title: String, track: SavedTrack?, count: Int? = nil, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 7) {
                OfflineChangingArtwork(track: track, size: 37)
                Text(L10n.text(title)).font(.system(size: 12, weight: .bold)).lineLimit(1).minimumScaleFactor(0.65)
                Spacer(minLength: 0)
                if let count {
                    Text(count, format: .number).font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(OfflinePlayerPalette.muted).lineLimit(1)
                }
            }.padding(.horizontal, 8).frame(minWidth: 0, maxWidth: .infinity, minHeight: 58, alignment: .leading)
             .contentShape(Rectangle())
        }.buttonStyle(OfflineArtworkPressStyle())
    }

    private var metadata: some View {
        HStack(spacing: 8) {
            ZStack(alignment: .leading) {
                caption(visibleCaption)
                    .id(visibleCaption)
                    .transition(captionTransition)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 83)
            .clipped()
            .onAppear { visibleCaption = trackCaption }
            .onChange(of: trackCaption) { next in
                captionDirection = lastDirection
                withAnimation(reduced ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.29)) {
                    visibleCaption = next
                }
            }
            if let archive = player.archiveRecording {
                Menu {
                    Button(L10n.text("Archive return to local")) { player.returnToLocal() }
                    Link(L10n.text("Online open source"), destination: archive.release.page)
                    if let license = archive.license { Link(L10n.text("Archive license"), destination: license) }
                } label: { OfflineGlyph("ellipsis", size: 23).frame(width: 44, height: 44) }
                    .accessibilityLabel(L10n.text("Archive source options"))
            } else if let track = player.track {
                if player.isWavePick(track.id) { WavePickBadge() }
                OfflineHeart(liked: track.favorite == true, accent: accent) {
                    react(track.favorite == true ? .unlike : .like)
                    player.toggleFavorite(track)
                }.id(track.id)
            } else { Color.clear.frame(width: 44, height: 44) }
        }.frame(height: 87)
            .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.13)).frame(height: 1) }
    }
    private struct OfflineTrackCaption: Hashable {
        let title: String
        let artist: String
    }

    private var trackCaption: OfflineTrackCaption {
        OfflineTrackCaption(title: player.track?.displayTitle ?? L10n.text("Offline empty library"),
            artist: player.cloudStatus ?? player.track.map { L10n.artist($0) } ?? "")
    }

    private var captionTransition: AnyTransition {
        guard !reduced else { return .identity }
        let step = CGFloat(captionDirection) * 16
        return .asymmetric(insertion: .offset(x: step).combined(with: .opacity),
                           removal: .offset(x: -step).combined(with: .opacity))
    }

    private func dismissArtist() {
        withAnimation(reduced ? nil : .timingCurve(0.16, 0.76, 0.25, 1, duration: 0.28)) { artistName = nil }
    }

    private func artistScreen(_ name: String) -> some View {
        PlayerArtistScreen(name: name, game: game, player: player, imports: artistImports,
            fallback: accent, vinyl: !skin.apple && vinylStyle && vinylMotion, vinylStyle: !skin.apple && vinylStyle,
            gameplayAudioActive: gameplayAudioActive, back: {
                if artistPath.isEmpty { dismissArtist() } else { artistPath.removeLast() }
            }, returnToSong: dismissArtist)
    }

    private func caption(_ info: OfflineTrackCaption) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            OfflineMarqueeTitle(text: info.title, vinyl: vinylStyle,
                running: !reduced && scenePhase == .active && !libraryVisible && !queue && !lyrics && !settingsVisible && artistName == nil)
                .frame(height: 39)
            if player.cloudStatus == nil, let track = player.track,
               !info.artist.isEmpty, track.artist != "Unknown artist" {
                Button {
                    artistPath = []
                    withAnimation(reduced ? nil : .timingCurve(0.16, 0.76, 0.25, 1, duration: 0.395)) { artistName = track.artist }
                } label: {
                    HStack(spacing: 5) {
                        Text(info.artist).lineLimit(1)
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }.font(.system(size:15, weight:.semibold)).foregroundStyle(accent)
                        .frame(maxWidth:.infinity, minHeight:44, alignment:.leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
            } else {
                Text(info.artist).font(.system(size:15)).foregroundStyle(OfflinePlayerPalette.muted)
                    .lineLimit(1).frame(height:44,alignment:.leading)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func coverSize(for width: CGFloat) -> CGFloat {
        max(1, min(vinylStyle ? 250 : 260, width * (vinylStyle ? 0.62 : 0.66)))
    }

    private func covers(width: CGFloat, height: CGFloat? = nil) -> some View {
        let size = coverSize(for: width)
        let step = width * (vinylStyle ? 1.04 : 0.77)
        let currentID = player.archiveSong?.id ?? player.queue.current
        let ids = player.archiveSong.map { [$0.id] } ??
            OfflineQueue.unique([player.queue.previousPreview, player.queue.current, player.queue.nextPreview].compactMap { $0 })
        return ZStack {
            ForEach(ids, id: \.self) { id in
                if let track = (player.archiveSong?.id == id ? player.archiveSong : player.track(id)) {
                    let both = id == player.queue.previousPreview && id == player.queue.nextPreview
                    let slot: CGFloat = id == currentID ? 0 : (both ? (coverDrag == 0 ? CGFloat(-lastDirection) : (coverDrag < 0 ? 1 : -1)) : (id == player.queue.previousPreview ? -1 : 1))
                    let distance = abs(slot + coverDrag / max(1, step))
                    Group {
                        if vinylStyle {
                            OfflineVinylArtwork(track: track, size: size, accent: accent,
                                opened: vinylMotion && player.artworkPlaying, spinning: slot == 0 && player.artworkPlaying && vinylMotion && scenePhase == .active && !libraryVisible && !queue && !lyrics && !settingsVisible && artistName == nil,
                                repeatMode: slot == 0 ? player.queue.repeatMode : .off,
                                shuffle: slot == 0 && player.queue.shuffle,
                                opticalVisible: slot == 0 && scenePhase == .active && !libraryVisible && !queue && !lyrics && !settingsVisible && artistName == nil,
                                event: slot == 0 ? coverEvent : OfflineCoverEvent(), remoteArtwork: player.archiveRecording?.release.artwork)
                        } else {
                            Group {
                                if let cover = player.archiveRecording?.release.artwork { ArchiveRemoteArtwork(url: cover, size: size) }
                                else { SongArtwork(track: track, size: size, cornerRadius: 0, compactScrolling: true, offlineIcon: true) }
                            }
                                .overlay {
                                    // Follow the same distance as the sleeve, not its logical slot.
                                    // At commit the incoming cover is already centered and outlined.
                                    let focus = max(0, 1 - distance)
                                    ZStack {
                                        OfflineOpticalCoating(
                                            repeatMode: slot == 0 ? player.queue.repeatMode : .off,
                                            shuffle: slot == 0 && player.queue.shuffle,
                                            reduced: reduced,
                                            visible: slot == 0 && scenePhase == .active && !libraryVisible && !queue && !lyrics && !settingsVisible && artistName == nil,
                                            border: true, accent: accent)
                                    }
                                        .padding(-3)
                                        .scaleEffect(reduced ? 1 : 0.965 + 0.035 * focus)
                                        .opacity(Double(focus * focus))
                                        .allowsHitTesting(false)
                                        .accessibilityHidden(true)
                                }
                        }
                    }
                        .scaleEffect(vinylStyle ? 1 : 1 - min(1, distance) * 0.06)
                        .opacity(vinylStyle ? 1 : max(0, 1 - min(1, distance) * 0.28))
                        .offset(x: slot * step + coverDrag)
                        .zIndex(Double(2 - distance)).transition(.identity)
                }
            }
        }.frame(width: width, height: height ?? (size + 22))
            .background { RadialGradient(colors: [accent.opacity(0.13), playerBackground], center: UnitPoint(x: 0.5, y: 0.32), startRadius: 0, endRadius: width * 0.72)
                .animation(reduced ? nil : .easeInOut(duration: 0.50), value: accent) }
            .onAppear { coverPageWidth = step }
            .onChange(of: step) { coverPageWidth = $0; cancelCoverSettlement() }
            .onChange(of: coverGestureActive) { active in
                if !active && coverDrag != 0 && coverSettlement == nil { withAnimation(motion) { coverDrag = 0 } }
            }
            .animation(motion, value: currentID)
            .clipped().contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 12)
                .updating($coverGestureActive) { _, active, _ in active = true }
                .onChanged { v in
                    guard coverSettlement == nil, player.archiveRecording == nil,
                          abs(v.translation.width) > abs(v.translation.height) else { return }
                    let next = v.translation.width < 0 ? player.queue.nextPreview : player.queue.previousPreview
                    let limit = next == nil ? min(step, 18) : step
                    coverDrag = min(limit, max(-limit, v.translation.width))
                }
                .onEnded { v in
                    guard coverSettlement == nil else { return }
                    let x = abs(v.translation.width)
                    let committed = coverDrag != 0 && player.archiveRecording == nil &&
                        x > abs(v.translation.height) &&
                        (x > 45 || (x > 18 && abs(v.predictedEndTranslation.width) > 85))
                    if committed { skip(v.translation.width < 0 ? 1 : -1) }
                    else { withAnimation(motion) { coverDrag = 0 } }
                })
    }
    private var seek: some View {
        OfflinePlayerSeek(clock: player.clock, duration: player.duration, peaks: player.seekPeaks, accent: accent, seek: { time in player.seek(time); react(.seek) }, expanded: $wave, codec: player.track.map { URL(fileURLWithPath: $0.filename).pathExtension.uppercased() }, vinyl: vinylStyle, expectsSamples: player.track != nil && player.archiveRecording == nil && player.track?.cloud == nil)
    }
    private func transport(width: CGFloat) -> some View {
        let compact = width < 312
        let outer: CGFloat = compact ? 44 : 48
        let skipWidth: CGFloat = compact ? 44 : 54
        return HStack(spacing: compact ? 0 : 4) {
            Button { player.cycleShuffle(); shuffleTrigger += 1; react(.shuffle) } label: {
                OfflineArrowIcon(shuffle: true, trigger: shuffleTrigger, accent: accent,
                                 active: player.queue.shuffle, smart: player.smartShuffle)
                    .frame(width: outer, height: 52).contentShape(Rectangle())
            }.shuffleAccessibility(player.queue.shuffleMode)
                .disabled(player.archiveRecording != nil)
            Button { skip(-1) } label: {
                OfflineSkipIcon(forward: false, trigger: prevTrigger).frame(width: skipWidth, height: 52).contentShape(Rectangle())
            }.accessibilityLabel(L10n.text("Previous"))
            Spacer(minLength: 0)
            Button { player.toggle(); react(player.artworkPlaying ? .play : .pause) } label: {
                ZStack {
                    if vinylStyle { Rectangle().fill(accent) } else { SpectrumSlant(left: 0.15, right: 0.15).fill(accent) }
                    OfflinePlayMorph(playing: player.artworkPlaying, size: 29).foregroundStyle(SpectrumStyle.ink(accent))
                }.frame(width: 82, height: 54)
                    .animation(reduced ? nil : OfflineAccentMotion.transition, value: accent)
            }.disabled(player.track == nil).accessibilityLabel(L10n.text(player.artworkPlaying ? "Pause" : "Play"))
            Spacer(minLength: 0)
            Button { skip(1) } label: {
                OfflineSkipIcon(forward: true, trigger: nextTrigger).frame(width: skipWidth, height: 52).contentShape(Rectangle())
            }.accessibilityLabel(L10n.text("Next"))
            Button { player.cycleRepeat(); repeatTrigger += 1; react(.repeatMode) } label: {
                OfflineArrowIcon(shuffle: false, trigger: repeatTrigger, accent: accent, active: player.queue.repeatMode != .off,
                                 repeatOne: player.queue.repeatMode == .one)
                    .frame(width: outer, height: 52).contentShape(Rectangle())
            }.accessibilityLabel(L10n.text("Offline repeat")).disabled(player.archiveRecording != nil)
        }.buttonStyle(.plain).frame(maxWidth: .infinity)
    }
    private func skip(_ direction: Int) {
        if direction > 0 { nextTrigger += 1 } else { prevTrigger += 1 }
        guard coverSettlement == nil else { pendingCoverDirection = direction; return }
        let source = player.queue.current
        let destination = direction > 0 ? player.queue.nextPreview : player.queue.previousPreview
        guard !reduced, player.archiveRecording == nil, let source,
              let destination, destination != source, coverPageWidth > 1 else {
            withAnimation(motion) { coverDrag = 0; commitSkip(direction) }
            return
        }
        let page = coverPageWidth
        let progress = min(1, abs(coverDrag) / page)
        let seconds = max(0.12, 0.29 * (1 - Double(progress)))
        // Keep the source title and artwork paired until the incoming cover is
        // centered. Then recycle the slots and publish the new track together.
        withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: seconds)) {
            coverDrag = -CGFloat(direction) * page
        }
        coverSettlement = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if player.queue.current == source && player.archiveRecording == nil,
                   (direction > 0 ? player.queue.nextPreview : player.queue.previousPreview) == destination {
                    commitSkip(direction)
                }
                coverDrag = 0
            }
            coverSettlement = nil
            if let pending = pendingCoverDirection {
                pendingCoverDirection = nil
                skip(pending)
            }
        }
    }

    private func commitSkip(_ direction: Int) {
        coverEvent = OfflineCoverEvent()
        lastDirection = direction
        player.skip(direction)
    }

    private func cancelCoverSettlement() {
        coverSettlement?.cancel()
        coverSettlement = nil
        pendingCoverDirection = nil
        coverDrag = 0
    }
    private func showLibrary(_ add: Bool) { addOnly = add; withAnimation(reduced ? nil : .easeOut(duration: 0.38)) { library = true } }
    private func hideLibrary() { withAnimation(reduced ? nil : .easeInOut(duration: 0.24)) { library = false; embeddedTab?.wrappedValue = 1; if addOnly { queue = true; addOnly = false } } }
    private func hideLyrics() { withAnimation(reduced ? nil : .easeInOut(duration: 0.24)) { lyrics = false } }
    private func hideSettings() { withAnimation(reduced ? nil : .easeInOut(duration: 0.24)) { settings = false; if skin.apple { musicTab.wrappedValue = 1 } else { embeddedTab?.wrappedValue = 1 } }; react(.theme) }
    private func react(_ kind: OfflineCoverEvent.Kind) { coverEvent = OfflineCoverEvent(kind: kind, serial: coverEvent.serial + 1) }
    private func hideQueue() { withAnimation(reduced ? nil : .easeInOut(duration: 0.24)) { queue = false } }
}
