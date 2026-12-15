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
    @State private var coverDrag: CGFloat = 0
    @State private var nextTrigger = 0
    @State private var prevTrigger = 0
    @State private var shuffleTrigger = 0
    @State private var repeatTrigger = 0

    private var accent: Color {
        _ = themeRevision
        return SpectrumStyle.accent(theme == "Adaptive" ? (player.adaptiveAccent ?? ThemeStyle.fallbackAdaptive.accent) : ThemeStyle.accent(theme))
    }
    private var motion: Animation? { reduced ? nil : .timingCurve(0.16, 0.83, 0.25, 1, duration: 0.26) }
    var body: some View {
        GeometryReader { geo in
            ZStack {
                VStack(spacing: 0) {
                    if vinylStyle {
                        vinylNavigation
                        if geo.size.height >= 570 {
                            vinylPlayer(width: min(geo.size.width, 500), height: geo.size.height)
                            ScrollView(showsIndicators: false) {
                                lyricsCard.padding(.horizontal, 16).padding(.bottom, 16)
                            }.frame(maxWidth: 560).frame(maxWidth: .infinity)
                        } else {
                            ScrollView(showsIndicators: false) {
                                vinylPlayer(width: min(geo.size.width, 500), height: 680)
                                lyricsCard.padding(.horizontal, 16).padding(.bottom, 16)
                            }
                        }
                    } else {
                        header
                        ScrollView(showsIndicators: false) {
                            VStack(spacing: 12) {
                                covers(width: min(geo.size.width, 500))
                                playerControls
                                lyricsCard.padding(.horizontal, 16).padding(.bottom, 16)
                            }.frame(maxWidth: 560).frame(maxWidth: .infinity)
                        }
                    }
                }.zIndex(0)
                 .allowsHitTesting(!library && !queue && !lyrics && !settings)
                 .accessibilityHidden(library || queue || lyrics || settings)
                if library {
                    OfflinePlayerLibrary(game: game, player: player, accent: accent, addOnly: addOnly, vinyl: vinylStyle && vinylMotion, vinylStyle: vinylStyle, close: hideLibrary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(playerBackground)
                        .transition(reduced ? .identity : .move(edge: .trailing))
                        .zIndex(10)
                }
                if lyrics, let track = player.track {
                    VStack(spacing: 0) {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(track.displayTitle).font(.headline).lineLimit(2)
                                Text(L10n.artist(track)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button { withAnimation(motion) { lyrics = false } } label: {
                                OfflineGlyph("chevron.down", size: 22).frame(width: 44, height: 44)
                            }.buttonStyle(.plain).accessibilityLabel(L10n.text("Close"))
                        }.padding(.horizontal, 16)
                        OfflinePlayerLyrics(raw: track.displayLyrics, accent: accent, clock: player.clock, full: true, vinyl: vinylStyle, seek: player.seek, expand: {})
                            .frame(maxHeight: .infinity)
                        VStack { seek; transport }.padding(.horizontal, 16)
                    }.background(playerBackground).transition(reduced ? .identity : .opacity.combined(with: .offset(y: 12))).zIndex(20)
                }
                if queue {
                    Color.black.opacity(0.55).ignoresSafeArea().onTapGesture { hideQueue() }.zIndex(30)
                    VStack {
                        Spacer(minLength: 0)
                        OfflineQueuePanel(player: player, accent: accent, vinyl: vinylStyle && vinylMotion, vinylStyle: vinylStyle, close: hideQueue, add: { withAnimation(motion) { queue = false; addOnly = true; library = true } })
                            .frame(height: min(geo.size.height, max(320, geo.size.height * 0.70)))
                    }.transition(.move(edge: .bottom)).zIndex(31)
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
        }.background(playerBackground.ignoresSafeArea()).foregroundStyle(.white)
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

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Button { player.stop(); close() } label: {
                    HStack(spacing: 6) { OfflineGlyph("chevron.left", size: 16); Text(L10n.text("Offline back to game")).font(.subheadline.bold()) }.frame(minHeight: 44)
                }.buttonStyle(.plain)
                Spacer()
            }
            Text(L10n.text("Offline music")).font(.system(size: 36, weight: .heavy)).italic()
        }.padding(.horizontal, 16).padding(.bottom, 4)
    }
    private var playerBackground: Color { vinylStyle ? OfflinePlayerPalette.background : SpectrumStyle.base }

    private func vinylPlayer(width: CGFloat, height: CGFloat) -> some View {
        VStack(spacing: 8) {
            trackIndicator(stageWidth: width).padding(.horizontal, 16)
            covers(width: width, height: min(width * 0.82, max(168, height - 365)))
            playerControls
        }.frame(maxWidth: 560).frame(maxWidth: .infinity)
    }

    private var playerControls: some View {
        VStack(alignment: .leading, spacing: vinylStyle ? 8 : 10) {
            metadata
            if vinylStyle { Rectangle().fill(.white.opacity(0.14)).frame(height: 1) }
            seek
            transport
            HStack(spacing: vinylStyle ? 0 : 8) {
                artworkAction("Library", icon: "music.note.list", track: player.track) { showLibrary(false) }
                if vinylStyle { Rectangle().fill(.white.opacity(0.14)).frame(width: 1, height: 52) }
                artworkAction("Offline queue", icon: "list.bullet", track: player.track(player.queue.nextPreview)) {
                    react(.queue)
                    withAnimation(motion) { queue = true }
                }
                if vinylStyle { Rectangle().fill(.white.opacity(0.14)).frame(width: 1, height: 52) }
                settingsMenu
            }.overlay(alignment: .top) { if vinylStyle { Rectangle().fill(.white.opacity(0.14)).frame(height: 1) } }
             .overlay(alignment: .bottom) { if vinylStyle { Rectangle().fill(.white.opacity(0.14)).frame(height: 1) } }
        }.padding(.horizontal, 16).padding(.bottom, 8)
    }

    @ViewBuilder private var lyricsCard: some View {
        if let track = player.track {
            OfflinePlayerLyrics(raw: track.displayLyrics, accent: accent, clock: player.clock, full: false, vinyl: vinylStyle,
                seek: player.seek, expand: { withAnimation(motion) { lyrics = true } })
        }
    }

    private var settingsMenu: some View {
        Button { withAnimation(motion) { settings = true } } label: {
            OfflineGlyph("ellipsis", size: 27).frame(width: 48, height: 52)
                .background(vinylStyle ? Color.clear : SpectrumStyle.surface)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(L10n.text("Settings"))
    }

    private var vinylNavigation: some View {
        HStack {
            Button { player.stop(); close() } label: {
                OfflineGlyph("chevron.left", size: 21).frame(width: 44, height: 44)
            }.buttonStyle(.plain).accessibilityLabel(L10n.text("Offline back to game"))
            Spacer()
        }.padding(.horizontal, 12)
    }

    private func trackIndicator(stageWidth: CGFloat) -> some View {
        let ids = player.queue.order
        let count = ids.count
        let index = player.queue.current.flatMap { ids.firstIndex(of: $0) }
        let nextID = coverDrag < 0 ? player.queue.nextPreview : player.queue.previousPreview
        let destination = nextID.flatMap { ids.firstIndex(of: $0) } ?? index ?? 0
        return HStack(spacing: 8) {
            GeometryReader { geo in
                let step = geo.size.width / CGFloat(max(1, count))
                let gap = min(4, step * 0.25)
                let segment = max(0, step - gap)
                let fraction = min(1, abs(coverDrag) / max(1, stageWidth * 1.04))
                let position = CGFloat(index ?? 0) + CGFloat(destination - (index ?? 0)) * fraction
                ZStack(alignment: .leading) {
                    Canvas { context, size in
                        var path = Path()
                        for i in 0..<count {
                            path.addRect(CGRect(x: CGFloat(i) * step, y: 0, width: segment, height: size.height))
                        }
                        context.fill(path, with: .color(.white.opacity(0.16)))
                    }
                    if index != nil {
                        Rectangle().fill(accent).frame(width: segment)
                            .offset(x: step * position)
                            .animation(coverDrag == 0 ? motion : nil, value: index)
                    }
                }
            }.frame(height: 4)
            Text("\(index.map { $0 + 1 } ?? 0)/\(count)")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary).fixedSize()
        }.accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(index.map { $0 + 1 } ?? 0) / \(count)"))
    }

    private func artworkAction(_ title: String, icon: String, track: SavedTrack?, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 7) {
                if vinylStyle { OfflineChangingArtwork(track: track, size: 37) }
                else { OfflineGlyph(icon, size: 20) }
                Text(L10n.text(title)).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }.frame(maxWidth: .infinity, minHeight: 52).background(vinylStyle ? Color.clear : SpectrumStyle.surface).contentShape(Rectangle())
        }.buttonStyle(OfflineArtworkPressStyle())
    }

    private var metadata: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                OfflineMarqueeTitle(title: player.track?.displayTitle ?? L10n.text("Offline empty library"), italic: !vinylStyle, reduced: reduced || scenePhase != .active || library || queue || lyrics || settings)
                    .frame(height: 39)
                    .accessibilityLabel(Text(player.track?.displayTitle ?? L10n.text("Offline empty library")))
                Text(player.track.map { L10n.artist($0) } ?? " ").font(.subheadline).foregroundStyle(.secondary).lineLimit(1).frame(height: 20, alignment: .leading)
            }.frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
            if let track = player.track {
                OfflineHeart(liked: track.favorite == true, accent: accent) {
                    react(track.favorite == true ? .unlike : .like)
                    game.toggleFavorite(track)
                }.id(track.id)
            }
        }.frame(height: 76)
    }
    private func covers(width: CGFloat, height: CGFloat? = nil) -> some View {
        let size = max(1, min(330, min(width * (vinylStyle ? 0.70 : 0.73), (height ?? 400) - 24)))
        let step = width * (vinylStyle ? 1.04 : 0.78)
        let ids = OfflineQueue.unique([player.queue.previousPreview, player.queue.current, player.queue.nextPreview].compactMap { $0 })
        return ZStack {
            ForEach(ids, id: \.self) { id in
                if let track = player.track(id) {
                    let both = id == player.queue.previousPreview && id == player.queue.nextPreview
                    let slot: CGFloat = id == player.queue.current ? 0 : (both ? (coverDrag == 0 ? CGFloat(lastDirection) : (coverDrag < 0 ? 1 : -1)) : (id == player.queue.previousPreview ? -1 : 1))
                    let distance = abs(slot + coverDrag / max(1, step))
                    Group {
                        if vinylStyle {
                            OfflineVinylArtwork(track: track, size: size, accent: accent,
                                opened: vinylMotion && player.artworkPlaying, spinning: slot == 0 && player.artworkPlaying && vinylMotion && scenePhase == .active && !library && !queue && !lyrics && !settings,
                                event: slot == 0 ? coverEvent : OfflineCoverEvent())
                        } else {
                            SongArtwork(track: track, size: size, cornerRadius: 0, compactScrolling: true, offlineIcon: true)
                                .overlay { SpectrumCoverBorder(accent: accent, paused: true).opacity(max(0, 1 - distance * 1.25)) }
                        }
                    }
                        .scaleEffect(vinylStyle ? 1 : 1 - min(1.6, distance) * 0.095)
                        .opacity(vinylStyle ? (slot == 0 || abs(coverDrag) > 0 ? 1 : 0) : max(0, 1 - distance * 0.43))
                        .offset(x: slot * step + coverDrag)
                        .zIndex(Double(2 - distance)).transition(.identity)
                }
            }
        }.frame(width: width, height: height ?? (size + 22))
            .background { if vinylStyle { RadialGradient(colors: [accent.opacity(0.10), OfflinePlayerPalette.background], center: .center, startRadius: 0, endRadius: size).animation(reduced ? nil : .easeInOut(duration: 0.5), value: accent) } }
            .animation(motion, value: player.queue.current)
            .animation(coverDrag == 0 ? motion : nil, value: coverDrag)
            .clipped().contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 12)
                .onChanged { v in if abs(v.translation.width) > abs(v.translation.height) { coverDrag = min(step, max(-step, v.translation.width)) } }
                .onEnded { v in
                    if abs(v.translation.width) > 45 && abs(v.translation.width) > abs(v.translation.height) {
                        skip(v.translation.width < 0 ? 1 : -1)
                    }
                    coverDrag = 0
                })
    }
    private var seek: some View {
        OfflinePlayerSeek(clock: player.clock, duration: player.duration, samples: player.samples, accent: accent, seek: { time in player.seek(time); react(.seek) }, expanded: $wave, codec: vinylStyle ? player.track.map { URL(fileURLWithPath: $0.filename).pathExtension.uppercased() } : nil)
    }
    private var transport: some View {
        HStack(spacing: 4) {
            Button { player.toggleShuffle(); shuffleTrigger += 1; react(.shuffle) } label: {
                OfflineArrowIcon(shuffle: true, trigger: shuffleTrigger, accent: accent, active: player.queue.shuffle)
                    .foregroundStyle(player.queue.shuffle ? accent : .white.opacity(0.65)).frame(width: 48, height: 52).contentShape(Rectangle())
            }.accessibilityLabel(L10n.text("Offline shuffle"))
            Button { skip(-1) } label: {
                OfflineSkipIcon(forward: false, trigger: prevTrigger).frame(width: 54, height: 52).contentShape(Rectangle()).background { if !vinylStyle { SpectrumSlant(left: 0.09, right: 0.09).fill(SpectrumStyle.surface) } }
            }.accessibilityLabel(L10n.text("Previous"))
            Spacer(minLength: 0)
            Button { player.toggle(); react(player.artworkPlaying ? .play : .pause) } label: {
                ZStack {
                    if vinylStyle { Rectangle().fill(accent) } else { SpectrumSlant(left: 0.15, right: 0.15).fill(accent) }
                    OfflineGlyph(player.artworkPlaying ? "pause.fill" : "play.fill", size: 32).foregroundStyle(SpectrumStyle.ink(accent))
                        .id(player.artworkPlaying).transition(.scale(scale: 0.85).combined(with: .opacity))
                }.frame(width: 82, height: vinylStyle ? 54 : 62)
                    .animation(reduced ? nil : .spring(response: 0.27, dampingFraction: 0.73), value: player.artworkPlaying)
                    .animation(reduced ? nil : .easeInOut(duration: 0.45), value: accent)
            }.disabled(player.track == nil).accessibilityLabel(L10n.text(player.artworkPlaying ? "Pause" : "Play"))
            Spacer(minLength: 0)
            Button { skip(1) } label: {
                OfflineSkipIcon(forward: true, trigger: nextTrigger).frame(width: 54, height: 52).contentShape(Rectangle()).background { if !vinylStyle { SpectrumSlant(left: 0.09, right: 0.09).fill(SpectrumStyle.surface) } }
            }.accessibilityLabel(L10n.text("Next"))
            Button { player.cycleRepeat(); repeatTrigger += 1; react(.repeatMode) } label: {
                OfflineArrowIcon(shuffle: false, trigger: repeatTrigger, accent: accent, active: player.queue.repeatMode != .off)
                    .foregroundStyle(player.queue.repeatMode == .off ? .white.opacity(0.65) : accent)
                    .overlay(alignment: .bottomTrailing) { if player.queue.repeatMode == .one { Text("1").font(.caption2.bold()).foregroundStyle(accent) } }
                    .frame(width: 48, height: 52).contentShape(Rectangle())
            }.accessibilityLabel(L10n.text("Offline repeat"))
        }.buttonStyle(OfflineArtworkPressStyle()).frame(maxWidth: .infinity)
    }
    private func skip(_ direction: Int) { coverEvent = OfflineCoverEvent(); lastDirection = direction; player.skip(direction); if direction > 0 { nextTrigger += 1 } else { prevTrigger += 1 } }
    private func showLibrary(_ add: Bool) { addOnly = add; withAnimation(reduced ? nil : .easeOut(duration: 0.38)) { library = true } }
    private func hideLibrary() { withAnimation(reduced ? nil : .easeInOut(duration: 0.24)) { library = false; if addOnly { queue = true; addOnly = false } } }
    private func hideSettings() { withAnimation(motion) { settings = false }; react(.theme) }
    private func react(_ kind: OfflineCoverEvent.Kind) { coverEvent = OfflineCoverEvent(kind: kind, serial: coverEvent.serial + 1) }
    private func hideQueue() { withAnimation(reduced ? nil : .easeInOut(duration: 0.24)) { queue = false } }
}
