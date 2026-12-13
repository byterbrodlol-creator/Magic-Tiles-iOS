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
    @State private var library = false
    @State private var addOnly = false
    @State private var queue = false
    @State private var lyrics = false
    @State private var wave = false
    @Namespace private var artworkTransition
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
                    header
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 12) {
                            VStack(spacing: 0) {
                                covers(width: geo.size.width)
                                OfflineCarouselIndicator(count: player.queue.order.count,
                                    index: player.queue.order.firstIndex(where: { $0 == player.queue.current }) ?? 0,
                                    drag: coverDrag / max(1, geo.size.width * 0.78), accent: accent)
                                    .padding(.vertical, 10)
                                    .animation(motion, value: player.queue.current)
                            }
                            VStack(alignment: .leading, spacing: 10) {
                                metadata
                                seek
                                transport
                                HStack(spacing: 8) {
                                    action("Library", icon: "music.note.list") { showLibrary(false) }
                                    action("Offline queue", icon: "list.bullet") {
                                        withAnimation(reduced ? nil : .easeOut(duration: 0.29)) { queue = true }
                                    }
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
                    OfflinePlayerLibrary(game: game, player: player, accent: accent, artworkNamespace: artworkTransition, addOnly: addOnly, close: hideLibrary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(SpectrumStyle.base)
                        .transition(reduced ? .identity : .opacity)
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
                        OfflineQueuePanel(player: player, accent: accent, close: hideQueue, add: { withAnimation(motion) { queue = false }; showLibrary(true) })
                            .frame(height: geo.size.height * 0.68)
                            .gesture(DragGesture(minimumDistance: 25).onEnded { v in if v.translation.height > 70 && abs(v.translation.width) < 30 { hideQueue() } }, including: .gesture)
                    }.transition(.move(edge: .bottom)).zIndex(31)
                }
            }
        }.background(SpectrumStyle.base.ignoresSafeArea()).foregroundStyle(.white)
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
                Menu {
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
            Text(L10n.text("Offline music")).font(.system(size: 36, weight: .heavy)).italic()
        }.padding(.horizontal, 16).padding(.bottom, 4)
    }
    private var metadata: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(player.track?.displayTitle ?? L10n.text("Offline empty library")).font(.system(size: 29, weight: .heavy)).italic().lineLimit(2)
                if let track = player.track {
                    Text(L10n.artist(track) + (track.offlineFormat.isEmpty ? "" : " · " + track.offlineFormat))
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let track = player.track {
                OfflineHeart(liked: track.favorite == true, accent: accent) { game.toggleFavorite(track) }.id(track.id)
            }
        }.frame(minHeight: 64)
    }
    private func covers(width: CGFloat) -> some View {
        let size = max(1, min(330, width * 0.73))
        let step = width * 0.78
        let ids = OfflineQueue.unique([player.queue.previousPreview, player.queue.current, player.queue.nextPreview].compactMap { $0 })
        return ZStack {
            LinearGradient(colors: [SpectrumStyle.mix(SpectrumStyle.base, accent, 0.18),
                                    SpectrumStyle.mix(SpectrumStyle.base, accent, 0.05)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            OfflineCoverPlane().fill(.white.opacity(0.025))
            OfflineFLACBackdrop(visible: player.track?.offlineFormat == "FLAC", accent: accent).zIndex(1)
            ForEach(ids, id: \.self) { id in
                if let track = player.track(id) {
                    let slot: CGFloat = id == player.queue.current ? 0 : (id == player.queue.previousPreview ? -1 : 1)
                    let distance = abs(slot + coverDrag / max(1, step))
                    Group {
                        if id == player.queue.current && library && !reduced {
                            Color.clear.frame(width: size, height: size)
                        } else if id == player.queue.current && !reduced {
                            SongArtwork(track: track, size: size, cornerRadius: 0)
                                .overlay { SpectrumCoverBorder(accent: accent, paused: true).opacity(max(0, 1 - distance * 1.25)) }
                                .matchedGeometryEffect(id: track.id, in: artworkTransition)
                                .transition(.identity)
                        } else {
                            SongArtwork(track: track, size: size, cornerRadius: 0)
                                .overlay { SpectrumCoverBorder(accent: accent, paused: true).opacity(max(0, 1 - distance * 1.25)) }
                        }
                    }
                        .scaleEffect(1 - min(1.6, distance) * 0.095)
                        .opacity(max(0, 1 - distance * 0.43))
                        .offset(x: slot * step + coverDrag)
                        .zIndex(distance < 0.55 ? 3 : 0.5)
                }
            }
        }.frame(width: width, height: size + 44)
            .overlay(alignment: .top) { Rectangle().fill(accent.opacity(0.18)).frame(height: 1) }
            .overlay(alignment: .bottom) { Rectangle().fill(accent.opacity(0.18)).frame(height: 1) }
            .clipped().contentShape(Rectangle())
            .animation(motion, value: player.queue.current)
            .animation(motion, value: accent)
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
        OfflinePlayerSeek(clock: player.clock, duration: player.duration, samples: player.samples, accent: accent, seek: player.seek, expanded: $wave)
    }
    private var transport: some View {
        HStack(spacing: 4) {
            Button { withAnimation(motion) { player.toggleShuffle() }; shuffleTrigger += 1 } label: {
                OfflineArrowIcon(shuffle: true, trigger: shuffleTrigger, accent: accent, active: player.queue.shuffle)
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
                OfflineArrowIcon(shuffle: false, trigger: repeatTrigger, accent: accent, active: player.queue.repeatMode != .off)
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
    private func hideLibrary() {
        let returningToQueue = addOnly
        withAnimation(reduced ? nil : .easeInOut(duration: 0.24)) { library = false; addOnly = false; queue = returningToQueue }
    }
    private func hideQueue() { withAnimation(reduced ? nil : .easeInOut(duration: 0.24)) { queue = false } }
}
