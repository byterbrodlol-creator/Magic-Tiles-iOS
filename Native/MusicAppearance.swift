import SwiftUI
import UIKit


enum MusicAppearance: String, CaseIterable {
    case spectrum = "Spectrum"
    case classic = "Apple Music Classic"
    case liquid = "Apple Music Liquid Glass"
    static let key = "MT.offlinePlayer.appearance"
    static let tint = Color(red: 1, green: 0.19, blue: 0.33)
    var supported: Bool {
        if #available(iOS 26, *) { return true }
        return self != .liquid
    }
    var effective: Self { supported ? self : .classic }
    var apple: Bool { self != .spectrum }
    var glass: Bool { self == .liquid }
}

private struct AppearanceKey: EnvironmentKey {
    static let defaultValue = MusicAppearance.spectrum
}
extension EnvironmentValues {
    var musicAppearance: MusicAppearance {
        get { self[AppearanceKey.self] }
        set { self[AppearanceKey.self] = newValue }
    }
}

extension View {
    @ViewBuilder func musicPanel(_ style: MusicAppearance, radius: CGFloat = 18) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(iOS 26, *), style.glass {
            glassEffect(.regular, in: shape)
        } else if style.apple {
            background(Color(uiColor: .secondarySystemGroupedBackground), in: shape)
        } else {
            background(SpectrumStyle.surface)
        }
    }

    @ViewBuilder func musicBubble(_ style: MusicAppearance) -> some View {
        if #available(iOS 26, *), style.glass {
            glassEffect(.regular.interactive(), in: Circle())
        } else {
            background(.white.opacity(0.16), in: Circle())
        }
    }
}

struct MusicAppearanceChoices: View {
    @AppStorage(MusicAppearance.key) private var choice = MusicAppearance.spectrum
    let accent: Color
    var body: some View {
        VStack(spacing: 0) {
            ForEach(MusicAppearance.allCases, id: \.self) { item in
                Button {
                    choice = item
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: item.glass ? "circle.hexagongrid" : item.apple ? "music.note" : "waveform")
                            .foregroundStyle(accent).frame(width: 26)
                        Text(verbatim: item.rawValue).font(.body).minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                        if !item.supported { Text(verbatim: "iOS 26+").font(.caption) }
                        else if choice.effective == item { Image(systemName: "checkmark").foregroundStyle(accent) }
                    }.frame(minHeight: 50).padding(.horizontal, 12).contentShape(Rectangle())
                }.disabled(!item.supported).opacity(item.supported ? 1 : 0.55)
                .accessibilityAddTraits(choice.effective == item ? .isSelected : [])
                if item != .liquid { Divider().padding(.leading, 50) }
            }
        }.musicPanel(choice.effective)
    }
}

private enum MusicPane { case artwork, lyrics, queue }

@MainActor struct MusicPlayerChrome: View {
    @ObservedObject var game: Game
    @ObservedObject var player: OfflinePlayback
    @ObservedObject var imports: PlayerArtistImports
    @Binding var tab: Int
    var waveActive: Bool
    var compact: Bool
    var restoreBar: () -> Void
    var artist: (String) -> Void
    var exit: () -> Void
    var telegram: () -> Void
    @Environment(\.musicAppearance) private var style
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage("MT.volume") private var volume = 1.0
    @State private var pane = MusicPane.artwork
    @State private var forwardCount = 0
    @State private var backCount = 0
    @State private var holdingPlayer = false
    @State private var previousTab = 0
    @GestureState(resetTransaction: Transaction(animation: .spring(response: 0.36, dampingFraction: 0.9))) private var drag: CGFloat = 0
    @State private var add = false
    @State private var playlist: SavedTrack?
    @State private var edit: SavedTrack?
    @State private var speech = "Device"
    @State private var cover = "Auto"
    @State private var lyrics = "Auto"
    @State private var drift = false

    private var motion: Animation? {
        reduced ? nil : .spring(response: 0.46, dampingFraction: 0.92)
    }
    private var tint: Color { MusicAppearance.tint }
    private var expanded: Bool { tab == 1 && player.track != nil }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                if expanded, let track = player.track {
                    full(track, size: geo.size)
                        .offset(y: drag)
                        .transition(reduced ? .opacity : .opacity.combined(with: .offset(y: 36)))
                        .zIndex(1)
                } else {
                    dock.transition(.opacity)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .overlayPreferenceValue(MusicCoverAnchors.self) { anchors in
            GeometryReader { geo in
                let slot: CoverSlot = expanded ? (pane == .artwork ? .large : .small) : .mini
                if let anchor = anchors[slot], let track = player.track {
                    let rect = geo[anchor]
                    let paused = slot == .large && !player.artworkPlaying && !reduced
                    let side = rect.width * (paused ? 0.78 : 1)
                    let radius: CGFloat = slot == .large ? 12 : 7
                    coverImage(track, side: 420)
                        .id(track.id).transition(.opacity)
                        .clipShape(RoundedRectangle(cornerRadius: radius * 420 / max(1, side), style: .continuous))
                        .scaleEffect(side / 420)
                        .shadow(color: .black.opacity(0.28), radius: side * 0.055, y: side * 0.04)
                        .position(x: rect.midX, y: rect.midY)
                        .animation(motion, value: slot)
                        .animation(motion, value: paused)
                        .animation(reduced ? nil : .easeInOut(duration: 0.24), value: track.id)
                }
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
        .foregroundStyle(.white).buttonStyle(.plain)
        .onChange(of: player.track?.id) { id in
            if id == nil && tab == 1 { collapse() }
        }
        .onChange(of: tab) { if $0 != 1 { previousTab = $0 } }
        .onAppear { if tab != 1 { previousTab = tab } }
#if SPECTRUM_VISUAL_CAPTURE
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("QA.MusicTransition"))) { _ in
            Task { @MainActor in
                open()
                try? await Task.sleep(nanoseconds: 850_000_000)
                player.toggle()
                try? await Task.sleep(nanoseconds: 750_000_000)
                skip(1)
                try? await Task.sleep(nanoseconds: 700_000_000)
                withAnimation(motion) { pane = .queue }
                try? await Task.sleep(nanoseconds: 750_000_000)
                withAnimation(motion) { pane = .artwork }
                try? await Task.sleep(nanoseconds: 750_000_000)
                player.pause()
                collapse()
            }
        }
#endif
        .sheet(isPresented: $add) {
            OfflinePlayerLibrary(game: game, player: player, imports: imports, accent: tint, addOnly: true,
                close: { add = false }, openTelegramSetup: { add = false; telegram() })
        }
        .sheet(item: $playlist) { AddSongPlaylist(game: game, track: $0, playerContext: true) }
        .sheet(item: $edit, onDismiss: { player.reconcile() }) { track in
            SongMetadataEditor(game: game, track: track, spectrum: false, speechLanguage: $speech,
                coverSource: $cover, lyricSource: $lyrics, close: { edit = nil }, playerAccent: tint)
        }
    }

    private func open() {
        guard player.track != nil else { tab = 0; return }
        previousTab = tab == 2 ? 2 : 0
        withAnimation(motion) { tab = 1 }
    }
    private func collapse() { withAnimation(motion) { tab = previousTab } }

    private var dock: some View {
        let layout = compact ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: style.glass ? 8 : 0))
        return layout {
            if compact {
                Button(action: restoreBar) {
                    Image(systemName: "music.note.list").font(.title2).foregroundStyle(tint)
                        .frame(width: 56, height: 56).musicBubble(style)
                }.accessibilityLabel(L10n.text("Music library"))
            }
            if !waveActive, let track = player.track {
                HStack(spacing: 0) {
                    Button(action: open) {
                        HStack(spacing: 12) {
                            coverSpace(.mini, side: style.glass ? 34 : 42)
                            title(track, size: 16)
                            Spacer(minLength: 0)
                        }.frame(maxWidth: .infinity, minHeight: 50, alignment: .leading).contentShape(Rectangle())
                    }
                    .clipped().contentShape(Rectangle())
                    .simultaneousGesture(DragGesture(minimumDistance: 16).onEnded { v in
                        if abs(v.translation.width) > abs(v.translation.height) {
                            if abs(v.translation.width) > 46 { player.skip(v.translation.width < 0 ? 1 : -1) }
                        } else if v.translation.height < -30 { open() }
                    })
                    .contextMenu { actions(track) }
                    MiniTransport(player: player)
                }.padding(.leading, style.glass ? 15 : 18).padding(.trailing, 10)
                    .frame(height: style.glass ? 56 : 64)
                    .modifier(MiniSurface(glass: style.glass))
            }
            if !compact {
            HStack(spacing: 0) {
                dockItem("square.stack.fill", "Music library", selected: tab != 2) { tab = 0 }
                ZStack {
                    ModeHoldButton(accent: tint, selected: false, enabled: true, reduced: reduced,
                        tracking: $holdingPlayer, select: open, commit: exit)
                        .clipShape(Capsule())
                    dockItem("play.fill", "Player", selected: false, action: open).allowsHitTesting(false)
                }.frame(maxWidth: .infinity).frame(height: style.glass ? 50 : 44)
                    .accessibilityElement(children: .ignore).accessibilityLabel(L10n.text("Player"))
                    .accessibilityAddTraits(.isButton).accessibilityAction { open() }
                    .accessibilityAction(named: Text(L10n.text("Return to game")), exit)
                dockItem("gearshape.fill", "Settings", selected: tab == 2) { tab = 2 }
            }.padding(4).modifier(MiniSurface(glass: style.glass))
            }
        }.padding(.horizontal, style.glass ? 14 : 0).padding(.bottom, style.glass ? 6 : 0)
    }

    private func dockItem(_ icon: String, _ key: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 20, weight: .medium))
                Text(L10n.text(key)).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
            }.frame(maxWidth: .infinity).frame(height: style.glass ? 50 : 44)
                .foregroundStyle(selected ? tint : Color.white.opacity(0.75))
                .background(.white.opacity(selected && style.glass ? 0.12 : 0), in: Capsule())
                .contentShape(Rectangle())
        }.accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private func coverImage(_ track: SavedTrack, side: CGFloat) -> some View {
        if let url = player.archiveRecording?.release.artwork {
            ArchiveRemoteArtwork(url: url, size: side)
        } else {
            SongArtwork(track: track, size: side, cornerRadius: 0, compactScrolling: true)
        }
    }
    private func coverSpace(_ slot: CoverSlot, side: CGFloat) -> some View {
        Color.clear.frame(width: side, height: side)
            .anchorPreference(key: MusicCoverAnchors.self, value: .bounds) { [slot: $0] }
    }
    private func title(_ track: SavedTrack, size: CGFloat) -> some View {
        Text(track.displayTitle).font(.system(size: size, weight: size > 17 ? .bold : .medium))
            .lineLimit(1).truncationMode(.tail)
    }

    private func backdrop(_ track: SavedTrack, size: CGSize) -> some View {
        ZStack {
            Color(white: 0.18)
            coverImage(track, side: max(size.width, size.height) * 1.6)
                .rotationEffect(.degrees(drift && !reduced ? 26 : -12))
                .offset(x: drift && !reduced ? 55 : -55)
                .saturation(1.55).blur(radius: 70, opaque: true)
                .id(track.id).transition(.opacity)
            LinearGradient(colors: [.black.opacity(0.24), .black.opacity(0.54)], startPoint: .top, endPoint: .bottom)
        }.frame(width: size.width, height: size.height + 200).clipped()
            .animation(reduced ? nil : .easeInOut(duration: 0.65), value: track.id)
            .onAppear {
                if !reduced { withAnimation(.easeInOut(duration: 14).repeatForever(autoreverses: true)) { drift = true } }
            }.onDisappear { drift = false }
    }

    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($drag) { v, offset, _ in
                if !reduced && v.translation.height > abs(v.translation.width) { offset = v.translation.height }
            }.onEnded { v in
                if v.translation.height > 100 || (v.translation.height > 32 && v.predictedEndTranslation.height > 220) {
                    collapse()
                } else if abs(v.translation.width) > max(65, abs(v.translation.height)) {
                    skip(v.translation.width < 0 ? 1 : -1)
                }
            }
    }

    private func full(_ track: SavedTrack, size: CGSize) -> some View {
        let compact = size.height < 670
        let width = min(size.width, 540)
        let side: CGFloat = max(80, min(width - 64, size.height - (compact ? 320 : 385)))
        return ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                Button(action: collapse) {
                    Capsule().fill(.white.opacity(0.52)).frame(width: style.glass ? 40 : 35, height: 5)
                        .frame(maxWidth: .infinity).frame(height: 40).contentShape(Rectangle())
                }.accessibilityLabel(L10n.text("Back")).simultaneousGesture(dismissDrag)
                if pane == .artwork {
                    Spacer(minLength: 0).frame(maxHeight: 22)
                    coverSpace(.large, side: side)
                        .frame(maxWidth: .infinity).contentShape(Rectangle()).gesture(dismissDrag)
                    Spacer(minLength: compact ? 12 : 26)
                }
                metadata(track).simultaneousGesture(dismissDrag)
                if pane != .artwork {
                    Group {
                        if pane == .queue { upcoming }
                        else {
                            OfflinePlayerLyrics(raw: track.displayLyrics, accent: .white, clock: player.clock,
                                full: true, vinyl: true, seek: player.seek, expand: {})
                                .id(track.id).padding(.horizontal, 24)
                        }
                    }.frame(height: max(135, size.height - (compact ? 338 : 390)))
                        .padding(.top, 12).clipped().transition(.opacity)
                }
                Spacer(minLength: 10)
                MusicTimeline(clock: player.clock, duration: player.duration, peaks: player.seekPeaks, seek: player.seek)
                    .id(track.id).padding(.horizontal, 30)
                HStack(spacing: compact ? 22 : 34) {
                    skipButton(-1, size: compact ? 28 : 34)
                    playButton(compact ? 42 : 52)
                    skipButton(1, size: compact ? 28 : 34)
                }.frame(height: compact ? 68 : 94).buttonStyle(TransportPress())
                Spacer(minLength: 2)
                HStack(spacing: 12) {
                    Image(systemName: "speaker.fill")
                    MusicBar(value: $volume).accessibilityLabel(L10n.text("Volume"))
                    Image(systemName: "speaker.wave.3.fill")
                }.font(.caption).foregroundStyle(.white.opacity(0.72)).padding(.horizontal, 30)
                Spacer(minLength: 4)
                HStack(spacing: compact ? 40 : 58) {
                    paneButton(.lyrics, "quote.bubble", "Lyrics")
                    Button { tab = 0 } label: { Image(systemName: "music.note.list").font(.title2).frame(width: 44, height: 44) }
                        .accessibilityLabel(L10n.text("Music library"))
                    paneButton(.queue, "list.bullet", "Queue")
                }.padding(.horizontal, 15).padding(.vertical, 4)
                    .padding(.bottom, compact ? 4 : 14)
            }.frame(width: width).frame(minHeight: size.height)
                .frame(maxWidth: .infinity)
        }.scrollDisabled(size.height >= 520 && pane == .artwork)
            .background(backdrop(track, size: size).allowsHitTesting(false))
            .accessibilityAction(.escape, collapse)
    }

    private func metadata(_ track: SavedTrack) -> some View {
        HStack(spacing: 8) {
            if pane != .artwork { coverSpace(.small, side: 52) }
            VStack(alignment: .leading, spacing: 3) {
                title(track, size: pane == .artwork ? 21 : 17)
                Button { artist(track.artist) } label: {
                    HStack(spacing: 5) {
                        Text(player.cloudStatus ?? L10n.artist(track)).lineLimit(1)
                    }.font(.system(size: pane == .artwork ? 20 : 15)).foregroundStyle(.white.opacity(0.72))
                }.disabled(track.artist.isEmpty || player.archiveRecording != nil)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if player.archiveRecording == nil {
                Button { game.toggleFavorite(track) } label: {
                    Image(systemName: track.favorite == true ? "star.fill" : "star")
                        .musicSymbolResponse(track.favorite == true, reduced: reduced).id(track.id)
                        .font(.title2.weight(.medium)).frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel(L10n.text("Favorites"))
                    .accessibilityAddTraits(track.favorite == true ? .isSelected : [])
            }
            Menu { actions(track) } label: {
                Image(systemName: "ellipsis").font(.title2.bold()).frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel(track.displayTitle)
        }.padding(.leading, 32).padding(.trailing, 22).frame(minHeight: 55)
    }
    @ViewBuilder private func actions(_ track: SavedTrack) -> some View {
        if let source = player.archiveRecording {
            Button(L10n.text("Archive return to local")) { player.returnToLocal() }
            Link(L10n.text("Online open source"), destination: source.release.page)
            if let url = source.license { Link(L10n.text("Archive license"), destination: url) }
        } else {
            Button { withAnimation(motion) { player.shuffleUpcoming() } } label: {
                Label(L10n.text("Offline shuffle queue"), systemImage: "shuffle")
            }.disabled(player.queue.upcoming.count < 2)
            Button { playlist = track } label: { Label(L10n.text("Add to playlist"), systemImage: "text.badge.plus") }
            Button { game.toggleFavorite(track) } label: {
                Label(L10n.text("Favorites"), systemImage: track.favorite == true ? "star.slash" : "star")
            }
            Button { edit = track } label: { Label(L10n.text("Edit song"), systemImage: "pencil") }
        }
        Divider()
        Button { tab = 0 } label: { Label(L10n.text("Music library"), systemImage: "music.note.list") }
        Button { tab = 2 } label: { Label(L10n.text("Settings"), systemImage: "gearshape") }
    }

    private func paneButton(_ target: MusicPane, _ icon: String, _ key: String) -> some View {
        Button {
            withAnimation(motion) { pane = pane == target ? .artwork : target }
        } label: {
            Image(systemName: icon).font(.title2).frame(width: 44, height: 44)
                .foregroundStyle(.white.opacity(pane == target ? 1 : 0.7)).contentShape(Rectangle())
                .symbolVariant(pane == target ? .fill : .none)
                .musicSymbolResponse(pane == target, reduced: reduced)
        }.accessibilityLabel(L10n.text(key)).accessibilityAddTraits(pane == target ? .isSelected : [])
    }
    private func playButton(_ size: CGFloat) -> some View {
        Button { player.toggle() } label: {
            MusicPlaySymbol(playing: player.artworkPlaying, size: size)
                .frame(width: max(46, size + 22), height: max(44, size + 16))
        }.accessibilityLabel(L10n.text(player.artworkPlaying ? "Pause" : "Play"))
    }
    private func skip(_ direction: Int) {
        if direction > 0 { forwardCount &+= 1 } else { backCount &+= 1 }
        player.skip(direction)
    }
    private func skipButton(_ direction: Int, size: CGFloat) -> some View {
        Button { skip(direction) } label: {
            MusicSkipSymbol(forward: direction > 0, size: size, count: direction > 0 ? forwardCount : backCount)
                .frame(width: max(46, size + 25), height: max(44, size + 16))
        }.accessibilityLabel(L10n.text(direction > 0 ? "Next" : "Previous"))
    }

    private var upcoming: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L10n.text("Next")).font(.headline)
                Spacer()
                Button { player.toggleShuffle() } label: {
                    Image(systemName: "shuffle").musicSymbolResponse(player.queue.shuffle, reduced: reduced).frame(width: 40, height: 40)
                        .background(.white.opacity(player.queue.shuffle ? 0.28 : 0), in: Circle())
                }.accessibilityLabel(L10n.text("Offline shuffle")).disabled(player.archiveRecording != nil)
                Button { player.cycleRepeat() } label: {
                    Image(systemName: player.queue.repeatMode == .one ? "repeat.1" : "repeat")
                        .musicSymbolResponse(player.queue.repeatMode, reduced: reduced)
                        .frame(width: 40, height: 40)
                        .background(.white.opacity(player.queue.repeatMode != .off ? 0.28 : 0), in: Circle())
                }.accessibilityLabel(L10n.text("Offline repeat")).disabled(player.archiveRecording != nil)
                Button { add = true } label: { Image(systemName: "plus").frame(width: 40, height: 40) }
                    .accessibilityLabel(L10n.text("Offline add to queue"))
            }.padding(.horizontal, 24)
            let ids = player.queue.upcoming
            List {
                ForEach(ids, id: \.self) { id in
                    if let song = player.track(id) {
                        Button { player.select(id) } label: {
                            MusicRowLabel(track: song, current: false)
                        }.swipeActions {
                            Button(L10n.text("Remove"), role: .destructive) { player.removeUpcoming(id) }
                        }.contextMenu {
                            Button(L10n.text("Offline play next")) { player.playNext(id) }
                            Button(L10n.text("Remove"), role: .destructive) { player.removeUpcoming(id) }
                        }.listRowBackground(Color.clear)
                    }
                }.onMove { from, to in
                    guard let i = from.first, ids.indices.contains(i) else { return }
                    let j = to > i ? to - 1 : to
                    if ids.indices.contains(j) { player.moveUpcoming(ids[i], before: ids[j]) }
                }
            }.listStyle(.plain).scrollContentBackground(.hidden)
                .overlay { if ids.isEmpty { Text(L10n.text("No results")).foregroundStyle(.secondary) } }
        }
    }
}

struct MusicRowLabel: View {
    let track: SavedTrack
    let current: Bool
    var body: some View {
        HStack(spacing: 12) {
            SongArtwork(track: track, size: 46, cornerRadius: 6)
                .overlay {
                    if current {
                        RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.46))
                        Image(systemName: "waveform").foregroundStyle(.white)
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(track.displayTitle).font(.body)
                Text(L10n.artist(track)).font(.subheadline).foregroundStyle(.secondary)
            }.lineLimit(1).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if track.favorite == true { Image(systemName: "star.fill").font(.caption).foregroundStyle(MusicAppearance.tint) }
        }.contentShape(Rectangle())
    }
}

struct MiniSurface: ViewModifier {
    let glass: Bool
    var flat = false
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26, *), glass {
            content.glassEffect(.regular, in: Capsule())
        } else if flat { content }
        else { content.background(.regularMaterial).overlay(alignment: .top) { Divider() } }
    }
}

private struct MusicTimeline: View {
    @ObservedObject var clock: OfflinePlaybackClock
    let duration: Double
    let peaks: [CGFloat]
    @State private var waveform = false
    let seek: (Double) -> Void
    @State private var preview: Double?
    private func stamp(_ value: Double) -> String {
        let seconds = Int(value.isFinite ? min(8640000, max(0, value)) : 0)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
    var body: some View {
        let position = preview ?? clock.time
        VStack(spacing: -7) {
            OfflineSeekRail(elapsed: clock.time, duration: duration, peaks: peaks, accent: .white.opacity(0.82),
                centered: false, expectsSamples: false, closedHeight: 34, openHeight: 42, compactWaveStyle: true, musicStyle: true,
                expanded: $waveform, seek: seek, previewChanged: { preview = $0 })
                .accessibilityElement().accessibilityLabel(L10n.text("Offline seek")).accessibilityValue(stamp(position))
                .accessibilityAdjustableAction { direction in
                    seek(min(duration, max(0, position + (direction == .increment ? 5 : -5))))
                }
            HStack {
                Text(verbatim: stamp(position))
                Spacer()
                Text(verbatim: "−" + stamp(duration - position))
            }.font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.62))
        }
    }
}

private struct MusicBar: View {
    @Binding var value: Double
    @GestureState private var active = false
    var body: some View {
        GeometryReader { geo in
            let progress = CGFloat(max(0, min(1, value)))
            Capsule().fill(.white.opacity(0.24))
                .overlay(alignment: .leading) {
                    Capsule().fill(.white.opacity(active ? 1 : 0.74)).frame(width: geo.size.width * progress)
                }.frame(height: active ? 11 : 5)
                .animation(.easeOut(duration: 0.16), value: active)
                .frame(maxHeight: .infinity).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($active) { _, flag, _ in flag = true }
                    .onChanged { v in value = Double(max(0, min(1, v.location.x / max(1, geo.size.width)))) }
                )
        }.frame(height: 32)
            .accessibilityElement().accessibilityValue(Text(value, format: .percent))
            .accessibilityAdjustableAction { direction in
                value = min(1, max(0, value + (direction == .increment ? 0.05 : -0.05)))
            }
    }
}

struct MusicScrollObserver: ViewModifier {
    let minimize: ((Bool) -> Void)?
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26, *), let minimize {
            content.onScrollGeometryChange(for: Int.self) { geometry in
                let y = geometry.contentOffset.y + geometry.contentInsets.top
                return Int(max(0, y) / 42)
            } action: { old, new in
                minimize(new > old && new > 1)
            }.onDisappear { minimize(false) }
        } else { content }
    }
}

// Only the leading title region owns the drag and context-menu recognizers.
// Native buttons keep their entire hit regions, even when the title truncates.
struct MiniTransportButton: UIViewRepresentable {
    let label: String
    let identifier: String
    let action: () -> Void

    final class Control: UIButton {
        var invoke: () -> Void = {}
        @objc func activate() { invoke() }
    }

    func makeUIView(context: Context) -> Control {
        let control = Control(frame: .zero)
        control.tintColor = .white
        control.addTarget(control, action: #selector(Control.activate), for: .touchUpInside)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        return control
    }

    func updateUIView(_ control: Control, context: Context) {
        control.invoke = action
        control.accessibilityIdentifier = identifier
        control.accessibilityLabel = label
        control.isAccessibilityElement = true
    }
}

@MainActor struct MiniTransport: View {
    @ObservedObject var player: OfflinePlayback
    @State private var count = 0
    var body: some View {
        HStack(spacing: 0) {
            MiniTransportButton(label: L10n.text(player.artworkPlaying ? "Pause" : "Play"), identifier: "music.mini.toggle") {
                player.toggle()
            }.frame(width: 50, height: 50)
                .overlay {
                    MusicPlaySymbol(playing: player.artworkPlaying, size: 23)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            MiniTransportButton(label: L10n.text("Next"), identifier: "music.mini.next") {
                count &+= 1
                player.skip(1)
            }.frame(width: 50, height: 50)
                .overlay {
                    MusicSkipSymbol(forward: true, size: 21, count: count).allowsHitTesting(false)
                }
        }.fixedSize()
    }
}

private enum CoverSlot: Hashable { case mini, large, small }
private struct MusicCoverAnchors: PreferenceKey {
    static var defaultValue: [CoverSlot: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [CoverSlot: Anchor<CGRect>], nextValue: () -> [CoverSlot: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

private struct TransportPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .scaleEffect(configuration.isPressed && !reduced ? 0.88 : 1)
            .animation(reduced ? nil : .spring(response: 0.26, dampingFraction: 0.78), value: configuration.isPressed)
    }
}

/// Both mini and full controls read the same playback state. On iOS 16
/// interpolate the existing transport shape in place of symbol replacement.
struct MusicPlaySymbol: View {
    let playing: Bool
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced

    @ViewBuilder var body: some View {
        if reduced {
            Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: size))
        } else if #available(iOS 17, *) {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: size))
                .contentTransition(.symbolEffect(.replace))
                .animation(.easeInOut(duration: 0.22), value: playing)
        } else {
            OfflinePlayMorph(playing: playing, size: size * 1.24)
        }
    }
}

/// Each skip advances exactly one triangle. A new tap continues from the
/// current presentation value instead of resetting a timer mid-animation.
struct MusicSkipSymbol: View {
    let forward: Bool
    let size: CGFloat
    let count: Int
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        Triangles(phase: reduced ? 0 : Double(count), size: size)
            .scaleEffect(x: forward ? 1 : -1, y: 1)
            .animation(reduced ? nil : .timingCurve(0.25, 0.8, 0.35, 1, duration: 0.29), value: count)
            .accessibilityHidden(true)
    }
    private struct Triangles: View, Animatable {
        var phase: Double
        let size: CGFloat
        var animatableData: Double {
            get { phase }
            set { phase = newValue }
        }
        var body: some View {
            let t = CGFloat(phase - floor(phase))
            let stride = size * 0.76
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    let scale: CGFloat = i == 0 ? t : i == 1 ? 1 : 1 - t
                    Image(systemName: "play.fill").font(.system(size: size * 0.91, weight: .semibold))
                        .scaleEffect(scale)
                        .offset(x: (CGFloat(i) - 1.5 + t) * stride)
                }
            }.frame(width: size * 1.6, height: size)
        }
    }
}

extension View {
    @ViewBuilder func musicSymbolResponse<Value: Equatable>(_ value: Value, reduced: Bool) -> some View {
        if #available(iOS 17, *), !reduced {
            symbolEffect(.bounce, value: value)
        } else { self }
    }
}
