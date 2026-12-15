import SwiftUI
import AVFoundation

/// The music mode does not select a gameplay chart, modify records, or
/// start the analysis engine. It consumes the existing local catalogue.
@MainActor struct OfflinePlayerView: View {
    @ObservedObject var game: Game
    @StateObject private var player = OfflinePlayback()
    var close: () -> Void
    @AppStorage("MT.theme") private var theme = "Classic"
    @AppStorage("MT.customThemeRevision") private var themeRevision = 0
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("MT.offlinePlayer.vinylStyle") private var vinylStyle = true
    @AppStorage("MT.offlinePlayer.vinylMotion") private var vinylMotion = true
    @State private var library = false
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
    @State private var nextTrigger = 0
    @State private var prevTrigger = 0
    @State private var shuffleTrigger = 0
    @State private var repeatTrigger = 0

    private var accent: Color {
        _ = themeRevision
        return SpectrumStyle.accent(theme == "Adaptive" ? (player.adaptiveAccent ?? ThemeStyle.fallbackAdaptive.accent) : ThemeStyle.accent(theme))
    }
    private var motion: Animation? { reduced ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.30) }
    var body: some View {
        GeometryReader { geo in
            ZStack {
                VStack(spacing: 0) {
                    vinylNavigation
                    let width = min(geo.size.width, 540)
                    let stageHeight = min(316, max(210, width - 80))
                    if geo.size.height >= stageHeight + 375 {
                        playerSurface(width: width, stageHeight: stageHeight)
                        ScrollView(showsIndicators: false) {
                            lyricsCard.padding(.horizontal, 16).padding(.bottom, 16)
                        }.frame(maxWidth: 540).frame(maxWidth: .infinity)
                    } else {
                        ScrollView(showsIndicators: false) {
                            playerSurface(width: width, stageHeight: stageHeight)
                            lyricsCard.padding(.horizontal, 16).padding(.bottom, 16).frame(maxWidth: 540)
                        }
                    }
                }.zIndex(0)
                 .allowsHitTesting(!library && !queue && !lyrics && !settings)
                 .accessibilityHidden(library || queue || lyrics || settings)
                if library {
                    OfflinePlayerLibrary(game: game, player: player, accent: accent, addOnly: addOnly, vinyl: vinylStyle && vinylMotion, vinylStyle: vinylStyle, close: hideLibrary)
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
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }.padding(.horizontal, 16).frame(maxWidth: 540)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(playerBackground)
                        .transition(reduced ? .identity : .opacity.combined(with: .offset(y: 12))).zIndex(20)
                }
                if queue {
                    Color.black.opacity(0.55).ignoresSafeArea().onTapGesture { hideQueue() }.zIndex(30)
                    VStack {
                        Spacer(minLength: 0)
                        OfflineQueuePanel(player: player, accent: accent, vinyl: vinylStyle && vinylMotion, vinylStyle: vinylStyle, close: hideQueue, add: { withAnimation(motion) { queue = false; addOnly = true; library = true } })
                            .frame(height: min(geo.size.height, max(320, geo.size.height * 0.70)))
                    }.transition(reduced ? .identity : .move(edge: .bottom)).zIndex(31)
                }
                if settings {
                    Color.black.opacity(0.55).ignoresSafeArea().onTapGesture { hideSettings() }.zIndex(40)
                    VStack {
                        Spacer(minLength: 0)
                        OfflinePlayerSettings(theme: $theme, vinylStyle: $vinylStyle, vinylMotion: $vinylMotion,
                            accent: accent, sleepMinutes: player.sleepMinutes, setSleep: player.setSleep, close: hideSettings)
                            .frame(height: min(geo.size.height, max(320, geo.size.height * 0.76)))
                    }.transition(reduced ? .identity : .move(edge: .bottom)).zIndex(41)
                }
            }
        }.background(playerBackground.ignoresSafeArea()).foregroundStyle(OfflinePlayerPalette.text)
            .preferredColorScheme(.dark)
            .onAppear { player.attach(game) }
            .onDisappear { player.stop() }
            .onChange(of: game.library.map(\.id)) { _ in player.reconcile() }
            .onChange(of: scenePhase) { phase in player.setForeground(phase == .active) }
            .onChange(of: wave) { _ in react(.wave) }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { event in
                if (event.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue { player.pause() }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { event in
                if (event.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { player.pause() }
            }
            .alert(L10n.text("Offline playback failed"), isPresented: Binding(get: { player.error != nil }, set: { _ in })) {
                Button(L10n.text("Close")) { player.clearError() }
            } message: { Text(L10n.text(player.error ?? "Offline playback failed")) }
    }

    private var playerBackground: Color { vinylStyle ? OfflinePlayerPalette.background : SpectrumStyle.base }

    private func playerSurface(width: CGFloat, stageHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            trackIndicator.padding(.horizontal, 16)
            covers(width: width, height: stageHeight)
            metadata.padding(.horizontal, 16)
            seek.padding(.horizontal, 16)
            transport(width: width - 32).frame(height: 66).padding(.horizontal, 16)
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
        }.frame(width: width).frame(maxWidth: .infinity)
    }

    private var divider: some View { Rectangle().fill(.white.opacity(0.13)).frame(width: 1, height: 56) }

    @ViewBuilder private var lyricsCard: some View {
        if let track = player.track {
            OfflinePlayerLyrics(raw: track.displayLyrics, accent: accent, clock: player.clock, full: false, vinyl: vinylStyle,
                seek: player.seek, expand: { withAnimation(motion) { lyrics = true } })
        }
    }

    private var settingsMenu: some View {
        Button { withAnimation(reduced ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.36)) { settings = true } } label: {
            OfflineGlyph("ellipsis", size: 27).frame(width: 48, height: 56)
                .contentShape(Rectangle())
        }.buttonStyle(OfflineArtworkPressStyle()).accessibilityLabel(L10n.text("Settings"))
    }

    private var vinylNavigation: some View {
        HStack {
            Button { player.stop(); close() } label: {
                OfflineGlyph("chevron.left", size: 21).frame(width: 44, height: 44)
            }.buttonStyle(.plain).accessibilityLabel(L10n.text("Offline back to game"))
            Spacer()
        }.padding(.horizontal, 12)
    }

    private var trackIndicator: some View {
        let ids = player.queue.order
        let current = player.archiveRecording == nil ? player.queue.current.flatMap { ids.firstIndex(of: $0) } : nil
        let destinationID = coverDrag < 0 ? player.queue.nextPreview : player.queue.previousPreview
        let destination = destinationID.flatMap { ids.firstIndex(of: $0) } ?? current ?? 0
        let fraction = min(1, abs(coverDrag) / max(1, coverPageWidth))
        let index = CGFloat(current ?? 0) + CGFloat(destination - (current ?? 0)) * fraction
        return HStack(spacing: 9) {
            OfflineTrackStrip(count: ids.count, index: current == nil ? nil : index, accent: accent)
                .animation(coverDrag == 0 ? motion : nil, value: current)
                .frame(height: 4)
            Text("\(current.map { $0 + 1 } ?? 0)/\(ids.count)")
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
            }.padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
             .contentShape(Rectangle())
        }.buttonStyle(OfflineArtworkPressStyle())
    }

    private var metadata: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                OfflineMarqueeTitle(text: player.track?.displayTitle ?? L10n.text("Offline empty library"),
                    vinyl: vinylStyle, running: !reduced && scenePhase == .active && !library && !queue && !lyrics && !settings)
                    .frame(height: 39)
                Text(player.track.map { L10n.artist($0) } ?? "")
                    .font(.system(size: 15)).foregroundStyle(OfflinePlayerPalette.muted).lineLimit(1)
                    .frame(height: 21, alignment: .leading)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if let archive = player.archiveRecording {
                Menu {
                    Button(L10n.text("Archive return to local")) { player.returnToLocal() }
                    Link(L10n.text("Online open source"), destination: archive.release.page)
                    if let license = archive.license { Link(L10n.text("Archive license"), destination: license) }
                } label: { OfflineGlyph("ellipsis", size: 23).frame(width: 44, height: 44) }
                    .accessibilityLabel(L10n.text("Archive source options"))
            } else if let track = player.track {
                OfflineHeart(liked: track.favorite == true, accent: accent) {
                    react(track.favorite == true ? .unlike : .like)
                    game.toggleFavorite(track)
                }.id(track.id)
            } else { Color.clear.frame(width: 44, height: 44) }
        }.frame(height: 76)
            .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.13)).frame(height: 1) }
    }
    private func covers(width: CGFloat, height: CGFloat? = nil) -> some View {
        let size = max(1, min(275, min(width * 0.70, (height ?? 316) - 20)))
        let step = width * 1.04
        let currentID = player.archiveSong?.id ?? player.queue.current
        let ids = player.archiveSong.map { [$0.id] } ??
            OfflineQueue.unique([player.queue.previousPreview, player.queue.current, player.queue.nextPreview].compactMap { $0 })
        return ZStack {
            ForEach(ids, id: \.self) { id in
                if let track = (player.archiveSong?.id == id ? player.archiveSong : player.track(id)) {
                    let both = id == player.queue.previousPreview && id == player.queue.nextPreview
                    let slot: CGFloat = id == currentID ? 0 : (both ? (coverDrag == 0 ? CGFloat(lastDirection) : (coverDrag < 0 ? 1 : -1)) : (id == player.queue.previousPreview ? -1 : 1))
                    let distance = abs(slot + coverDrag / max(1, step))
                    Group {
                        if vinylStyle {
                            OfflineVinylArtwork(track: track, size: size, accent: accent,
                                opened: vinylMotion && player.artworkPlaying, spinning: slot == 0 && player.artworkPlaying && vinylMotion && scenePhase == .active && !library && !queue && !lyrics && !settings,
                                event: slot == 0 ? coverEvent : OfflineCoverEvent(), remoteArtwork: player.archiveRecording?.release.artwork)
                        } else {
                            Group {
                                if let cover = player.archiveRecording?.release.artwork { ArchiveRemoteArtwork(url: cover, size: size) }
                                else { SongArtwork(track: track, size: size, cornerRadius: 0, compactScrolling: true, offlineIcon: true) }
                            }
                                .overlay { SpectrumCoverBorder(accent: accent, paused: true).opacity(max(0, 1 - distance * 1.25)) }
                        }
                    }
                        .scaleEffect(vinylStyle ? 1 : 1 - min(1.6, distance) * 0.095)
                        .opacity(vinylStyle ? 1 : max(0, 1 - distance * 0.43))
                        .offset(x: slot * step + coverDrag)
                        .zIndex(Double(2 - distance)).transition(.identity)
                }
            }
        }.frame(width: width, height: height ?? (size + 22))
            .background { RadialGradient(colors: [accent.opacity(0.10), playerBackground], center: .center, startRadius: 0, endRadius: width * 0.72)
                .animation(reduced ? nil : .easeInOut(duration: 0.50), value: accent) }
            .onAppear { coverPageWidth = step }
            .onChange(of: step) { coverPageWidth = $0 }
            .onChange(of: coverGestureActive) { active in if !active && coverDrag != 0 { coverDrag = 0 } }
            .animation(motion, value: currentID)
            .animation(coverDrag == 0 ? motion : nil, value: coverDrag)
            .clipped().contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 12)
                .updating($coverGestureActive) { _, active, _ in active = true }
                .onChanged { v in if player.archiveRecording == nil && abs(v.translation.width) > abs(v.translation.height) { coverDrag = min(step, max(-step, v.translation.width)) } }
                .onEnded { v in
                    if player.archiveRecording == nil, abs(v.translation.width) > abs(v.translation.height),
                       abs(v.translation.width) > 45 || (abs(v.translation.width) > 18 && abs(v.predictedEndTranslation.width) > 85) {
                        skip(v.translation.width < 0 ? 1 : -1)
                    }
                    coverDrag = 0
                })
    }
    private var seek: some View {
        OfflinePlayerSeek(clock: player.clock, duration: player.duration, samples: player.samples, accent: accent, seek: { time in player.seek(time); react(.seek) }, expanded: $wave, codec: player.track.map { URL(fileURLWithPath: $0.filename).pathExtension.uppercased() })
    }
    private func transport(width: CGFloat) -> some View {
        let compact = width < 312
        let outer: CGFloat = compact ? 44 : 48
        let skipWidth: CGFloat = compact ? 44 : 54
        return HStack(spacing: compact ? 0 : 4) {
            Button { player.toggleShuffle(); shuffleTrigger += 1; react(.shuffle) } label: {
                OfflineArrowIcon(shuffle: true, trigger: shuffleTrigger, accent: accent, active: player.queue.shuffle)
                    .foregroundStyle(player.queue.shuffle ? accent : .secondary).frame(width: outer, height: 52)
            }.accessibilityLabel(L10n.text("Offline shuffle")).disabled(player.archiveRecording != nil)
            Button { skip(-1) } label: {
                OfflineSkipIcon(forward: false, trigger: prevTrigger).frame(width: skipWidth, height: 52).background { if !vinylStyle { SpectrumSlant(left: 0.09, right: 0.09).fill(SpectrumStyle.surface) } }
            }.accessibilityLabel(L10n.text("Previous"))
            Spacer(minLength: 0)
            Button { player.toggle(); react(player.artworkPlaying ? .play : .pause) } label: {
                ZStack {
                    if vinylStyle { Rectangle().fill(accent) } else { SpectrumSlant(left: 0.15, right: 0.15).fill(accent) }
                    OfflineGlyph(player.artworkPlaying ? "pause.fill" : "play.fill", size: 29).foregroundStyle(SpectrumStyle.ink(accent))
                        .id(player.artworkPlaying).transition(.scale(scale: 0.85).combined(with: .opacity))
                }.frame(width: 82, height: 54)
                    .animation(reduced ? nil : .spring(response: 0.27, dampingFraction: 0.73), value: player.artworkPlaying)
                    .animation(reduced ? nil : .easeInOut(duration: 0.45), value: accent)
            }.disabled(player.track == nil).accessibilityLabel(L10n.text(player.artworkPlaying ? "Pause" : "Play"))
            Spacer(minLength: 0)
            Button { skip(1) } label: {
                OfflineSkipIcon(forward: true, trigger: nextTrigger).frame(width: skipWidth, height: 52).background { if !vinylStyle { SpectrumSlant(left: 0.09, right: 0.09).fill(SpectrumStyle.surface) } }
            }.accessibilityLabel(L10n.text("Next"))
            Button { player.cycleRepeat(); repeatTrigger += 1; react(.repeatMode) } label: {
                OfflineArrowIcon(shuffle: false, trigger: repeatTrigger, accent: accent, active: player.queue.repeatMode != .off)
                    .foregroundStyle(player.queue.repeatMode == .off ? .secondary : accent)
                    .overlay(alignment: .bottomTrailing) { if player.queue.repeatMode == .one { Text("1").font(.caption2.bold()).foregroundStyle(accent) } }
                    .frame(width: outer, height: 52)
            }.accessibilityLabel(L10n.text("Offline repeat")).disabled(player.archiveRecording != nil)
        }.buttonStyle(OfflineArtworkPressStyle()).frame(maxWidth: .infinity)
    }
    private func skip(_ direction: Int) { coverEvent = OfflineCoverEvent(); lastDirection = direction; player.skip(direction); if direction > 0 { nextTrigger += 1 } else { prevTrigger += 1 } }
    private func showLibrary(_ add: Bool) { addOnly = add; withAnimation(reduced ? nil : .easeOut(duration: 0.38)) { library = true } }
    private func hideLibrary() { withAnimation(reduced ? nil : .easeInOut(duration: 0.24)) { library = false; if addOnly { queue = true; addOnly = false } } }
    private func hideLyrics() { withAnimation(reduced ? nil : .easeInOut(duration: 0.24)) { lyrics = false } }
    private func hideSettings() { withAnimation(reduced ? nil : .easeInOut(duration: 0.24)) { settings = false }; react(.theme) }
    private func react(_ kind: OfflineCoverEvent.Kind) { coverEvent = OfflineCoverEvent(kind: kind, serial: coverEvent.serial + 1) }
    private func hideQueue() { withAnimation(reduced ? nil : .easeInOut(duration: 0.24)) { queue = false } }
}
