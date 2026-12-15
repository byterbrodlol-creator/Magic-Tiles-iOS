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
    @AppStorage("MT.offlinePlayer.vinylStyle") private var vinylStyle = false
    @AppStorage("MT.offlinePlayer.vinylMotion") private var vinylMotion = true
    @State private var library = false
    @State private var addOnly = false
    @State private var queue = false
    @State private var lyrics = false
    @State private var wave = false
    @State private var source = CGRect.zero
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
                    if vinylStyle { vinylNavigation } else { header }
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 12) {
                            if vinylStyle { trackIndicator.padding(.horizontal, 16) }
                            covers(width: min(geo.size.width, 500))
                            VStack(alignment: .leading, spacing: 10) {
                                metadata
                                seek
                                transport
                                HStack(spacing: 8) {
                                    artworkAction("Library", icon: "music.note.list", track: player.track) { showLibrary(false) }
                                        .background { GeometryReader { g in
                                            Color.clear.preference(key: OfflineLibraryAnchor.self, value: g.frame(in: .named("OfflinePlayerSurface")))
                                        }}
                                    artworkAction("Offline queue", icon: "list.bullet", track: player.track(player.queue.nextPreview)) {
                                        withAnimation(reduced ? nil : .easeOut(duration: 0.29)) { queue = true }
                                    }
                                    if vinylStyle { settingsMenu }
                                }
                                if let track = player.track {
                                    OfflinePlayerLyrics(raw: track.displayLyrics, accent: accent, clock: player.clock, full: false, seek: player.seek,
                                        expand: { withAnimation(motion) { lyrics = true } })
                                }
                            }.padding(.horizontal, 16).padding(.bottom, 16)
                        }.frame(maxWidth: 560).frame(maxWidth: .infinity)
                    }
                }.zIndex(0)
                 .allowsHitTesting(!library && !queue && !lyrics)
                 .accessibilityHidden(library || queue || lyrics)
                if library {
                    OfflinePlayerLibrary(game: game, player: player, accent: accent, addOnly: addOnly, vinyl: vinylStyle && vinylMotion, close: hideLibrary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(SpectrumStyle.base)
                        .transition(reduced ? .identity : (vinylStyle ? .opacity.combined(with: .offset(x: 18)) : .modifier(active: OfflinePortalMask(source: source, progress: 0), identity: OfflinePortalMask(source: source, progress: 1))))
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
                                Image(systemName: "chevron.down").frame(width: 44, height: 44)
                            }.buttonStyle(.plain).accessibilityLabel(L10n.text("Close"))
                        }.padding(.horizontal, 16)
                        OfflinePlayerLyrics(raw: track.displayLyrics, accent: accent, clock: player.clock, full: true, seek: player.seek, expand: {})
                            .frame(maxHeight: .infinity)
                        VStack { seek; transport }.padding(.horizontal, 16)
                    }.background(SpectrumStyle.base).transition(.move(edge: .bottom)).zIndex(20)
                }
                if queue {
                    Color.black.opacity(0.55).ignoresSafeArea().onTapGesture { hideQueue() }.zIndex(30)
                    VStack {
                        Spacer(minLength: 0)
                        OfflineQueuePanel(player: player, accent: accent, vinyl: vinylStyle && vinylMotion, close: hideQueue, add: { hideQueue(); showLibrary(true) })
                            .frame(height: geo.size.height * 0.65)
                            .gesture(DragGesture(minimumDistance: 25).onEnded { v in if v.translation.height > 70 && abs(v.translation.width) < 30 { hideQueue() } }, including: .gesture)
                    }.transition(.move(edge: .bottom)).zIndex(31)
                }
            }.coordinateSpace(name: "OfflinePlayerSurface")
             .onPreferenceChange(OfflineLibraryAnchor.self) { if !library && !$0.isEmpty { source = $0 } }
        }.background(SpectrumStyle.base.ignoresSafeArea()).foregroundStyle(.white)
            .animation(reduced ? nil : .easeInOut(duration: 0.50), value: accent)
            .preferredColorScheme(.dark)
            .onAppear { player.attach(game) }
            .onDisappear { player.stop() }
            .onChange(of: game.library.map(\.id)) { _ in player.reconcile() }
            .onChange(of: scenePhase) { phase in player.setForeground(phase == .active) }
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
                    Label(L10n.text("Offline back to game"), systemImage: "chevron.left").font(.subheadline.bold()).frame(minHeight: 44)
                }.buttonStyle(.plain)
                Spacer()
                settingsMenu
            }
            Text(L10n.text("Offline music")).font(.system(size: 36, weight: .heavy)).italic()
        }.padding(.horizontal, 16).padding(.bottom, 4)
    }
    private var settingsMenu: some View {
        Menu {
                    Toggle(L10n.text("Offline vinyl style"), isOn: $vinylStyle)
                    if vinylStyle { Toggle(L10n.text("Offline vinyl animations"), isOn: $vinylMotion) }
                    Menu(L10n.text("Theme")) {
                        ForEach(ThemeStyle.builtInThemes + ThemeStyle.savedThemes.map(\.key), id: \.self) { key in
                            Button { theme = key } label: {
                                Label(key.hasPrefix("Custom:") ? ThemeStyle.title(key) : L10n.text(ThemeStyle.title(key)), systemImage: theme == key ? "checkmark" : "circle")
                            }
                        }
                    }
                    Menu(L10n.text("Offline sleep timer")) {
                        ForEach([0, 5, 15, 30, 60], id: \.self) { minutes in
                            Button(minutes == 0 ? L10n.text("Offline timer off") : L10n.format("Offline minutes %lld", Int64(minutes))) { player.setSleep(minutes) }
                        }
                    }
                } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44).background(SpectrumStyle.surface) }
                    .accessibilityLabel(L10n.text("Settings"))
    }

    private var vinylNavigation: some View {
        HStack {
            Button { player.stop(); close() } label: {
                Image(systemName: "chevron.left").font(.headline).frame(width: 44, height: 44)
            }.buttonStyle(.plain).accessibilityLabel(L10n.text("Offline back to game"))
            Spacer()
        }.padding(.horizontal, 12)
    }

    private var trackIndicator: some View {
        let ids = player.queue.order
        let count = min(12, max(1, ids.count))
        let index = ids.firstIndex(where: { $0 == player.queue.current }) ?? 0
        let nextID = coverDrag < 0 ? player.queue.nextPreview : player.queue.previousPreview
        let nextIndex = ids.firstIndex(where: { $0 == nextID }) ?? index
        let divisor = CGFloat(max(1, ids.count - 1))
        let progress = CGFloat(index) / divisor
        let destination = CGFloat(nextIndex) / divisor
        return GeometryReader { geo in
            let segment = max(1, (geo.size.width - CGFloat(count - 1) * 4) / CGFloat(count))
            let fraction = min(1, abs(coverDrag) / max(1, geo.size.width * 0.78))
            ZStack(alignment: .leading) {
                HStack(spacing: 4) {
                    ForEach(0..<count, id: \.self) { _ in Rectangle().fill(.white.opacity(0.13)) }
                }
                Rectangle().fill(accent)
                    .frame(width: segment)
                    .offset(x: (geo.size.width - segment) * (progress + (destination - progress) * fraction))
                    .animation(coverDrag == 0 ? motion : nil, value: index)
            }
        }.frame(height: 4).accessibilityHidden(true)
    }

    private func artworkAction(_ title: String, icon: String, track: SavedTrack?, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 7) {
                if vinylStyle { OfflineChangingArtwork(track: track, size: 33) }
                else { Image(systemName: icon) }
                Text(L10n.text(title)).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.7)
            }.frame(maxWidth: .infinity, minHeight: 48).background(SpectrumStyle.surface)
        }.buttonStyle(.plain)
    }

    private var metadata: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(player.track?.displayTitle ?? L10n.text("Offline empty library")).font(.system(size: 29, weight: .heavy)).italic().lineLimit(2)
                if let track = player.track { Text(L10n.artist(track)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 8)
            if let track = player.track {
                OfflineHeart(liked: track.favorite == true, accent: accent) { game.toggleFavorite(track) }.id(track.id)
            }
        }.frame(minHeight: 64)
    }
    private func covers(width: CGFloat) -> some View {
        let size = max(1, min(330, width * (vinylStyle ? 0.70 : 0.73)))
        let step = width * 0.78
        let ids = OfflineQueue.unique([player.queue.previousPreview, player.queue.current, player.queue.nextPreview].compactMap { $0 })
        return ZStack {
            ForEach(ids, id: \.self) { id in
                if let track = player.track(id) {
                    let slot: CGFloat = id == player.queue.current ? 0 : (id == player.queue.previousPreview ? -1 : 1)
                    let distance = abs(slot + coverDrag / max(1, step))
                    Group {
                        if vinylStyle {
                            OfflineVinylArtwork(track: track, size: size, accent: accent,
                                opened: vinylMotion && player.artworkPlaying, spinning: slot == 0 && player.artworkPlaying && vinylMotion && scenePhase == .active)
                        } else {
                            SongArtwork(track: track, size: size, cornerRadius: 0)
                                .overlay { SpectrumCoverBorder(accent: accent, paused: true).opacity(max(0, 1 - distance * 1.25)) }
                        }
                    }
                        .scaleEffect(1 - min(1.6, distance) * 0.095)
                        .opacity(max(0, 1 - distance * 0.43))
                        .offset(x: slot * step + coverDrag)
                        .zIndex(Double(2 - distance))
                }
            }
        }.frame(width: width, height: size + (vinylStyle ? 44 : 22))
            .background { if vinylStyle { RadialGradient(colors: [accent.opacity(0.10), SpectrumStyle.base], center: .center, startRadius: 0, endRadius: size) } }
            .clipped().contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 12)
                .onChanged { v in if abs(v.translation.width) > abs(v.translation.height) { coverDrag = min(step, max(-step, v.translation.width)) } }
                .onEnded { v in
                    withAnimation(motion) {
                        if abs(v.translation.width) > 45 && abs(v.translation.width) > abs(v.translation.height) {
                            skip(v.translation.width < 0 ? 1 : -1)
                        }
                        coverDrag = 0
                    }
                })
    }
    private var seek: some View {
        OfflinePlayerSeek(clock: player.clock, duration: player.duration, samples: player.samples, accent: accent, seek: player.seek, expanded: $wave, codec: vinylStyle ? player.track.map { URL(fileURLWithPath: $0.filename).pathExtension.uppercased() } : nil)
    }
    private var transport: some View {
        HStack(spacing: 4) {
            Button { player.toggleShuffle(); shuffleTrigger += 1 } label: {
                OfflineArrowIcon(shuffle: true, trigger: shuffleTrigger, accent: accent)
                    .foregroundStyle(player.queue.shuffle ? accent : .secondary).frame(width: 44, height: 52)
            }.accessibilityLabel(L10n.text("Offline shuffle"))
            Button { withAnimation(motion) { skip(-1) } } label: {
                OfflineSkipIcon(forward: false, trigger: prevTrigger).frame(width: 54, height: 52).background { SpectrumSlant(left: 0.09, right: 0.09).fill(SpectrumStyle.surface) }
            }.accessibilityLabel(L10n.text("Previous"))
            Spacer(minLength: 0)
            Button { player.toggle() } label: {
                ZStack {
                    SpectrumSlant(left: 0.15, right: 0.15).fill(accent)
                    if player.loading { ProgressView().tint(SpectrumStyle.ink(accent)) }
                    else { Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: 30, weight: .bold)).foregroundStyle(SpectrumStyle.ink(accent))
                        .id(player.playing).transition(.scale(scale: 0.8).combined(with: .opacity)) }
                }.frame(width: 82, height: 62)
                    .animation(reduced ? nil : .spring(response: 0.27, dampingFraction: 0.73), value: player.playing)
            }.disabled(player.loading || player.track == nil).accessibilityLabel(L10n.text(player.playing ? "Pause" : "Play"))
            Spacer(minLength: 0)
            Button { withAnimation(motion) { skip(1) } } label: {
                OfflineSkipIcon(forward: true, trigger: nextTrigger).frame(width: 54, height: 52).background { SpectrumSlant(left: 0.09, right: 0.09).fill(SpectrumStyle.surface) }
            }.accessibilityLabel(L10n.text("Next"))
            Button { player.cycleRepeat(); repeatTrigger += 1 } label: {
                OfflineArrowIcon(shuffle: false, trigger: repeatTrigger, accent: accent)
                    .foregroundStyle(player.queue.repeatMode == .off ? .secondary : accent)
                    .overlay(alignment: .bottomTrailing) { if player.queue.repeatMode == .one { Text("1").font(.caption2.bold()).foregroundStyle(accent) } }
                    .frame(width: 44, height: 52)
            }.accessibilityLabel(L10n.text("Offline repeat"))
        }.buttonStyle(.plain).frame(maxWidth: .infinity)
    }
    private func action(_ title: String, icon: String, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(L10n.text(title), systemImage: icon).font(.caption.bold())
                .frame(maxWidth: .infinity, minHeight: 46).background(SpectrumStyle.surface)
        }.buttonStyle(.plain)
    }
    private func skip(_ direction: Int) { player.skip(direction); if direction > 0 { nextTrigger += 1 } else { prevTrigger += 1 } }
    private func showLibrary(_ add: Bool) { addOnly = add; withAnimation(reduced ? nil : .easeOut(duration: 0.38)) { library = true } }
    private func hideLibrary() { withAnimation(reduced ? nil : .easeInOut(duration: 0.24)) { library = false } }
    private func hideQueue() { withAnimation(reduced ? nil : .easeInOut(duration: 0.24)) { queue = false } }
}
