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
        }.background {
            if choice.effective.apple {
                Color(uiColor: .secondarySystemGroupedBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                SpectrumStyle.surface
            }
        }
    }
}

private enum MusicPane { case artwork, lyrics, queue }

// Animate one opaque sheet. The mini-player occupies 56 pt above the tab
// bar, its gap and the lower margin. At rest the mask clears both safe areas.
private struct PlayerSheetMask: Shape {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let p = min(1, max(0, progress))
        let margin = 14 * (1 - p)
        let bleed = 110 * pow(p, 8)
        let bounds = CGRect(x: rect.minX + margin, y: rect.minY - bleed,
                            width: max(0, rect.width - 2 * margin),
                            height: 56 + p * (rect.height - 56) + 2 * bleed)
        return RoundedRectangle(cornerRadius: 28 + 20 * p, style: .continuous).path(in: bounds)
    }
}

private struct PlayerSheetReveal: ViewModifier {
    let progress: CGFloat
    let travel: CGFloat

    func body(content: Content) -> some View {
        content.clipShape(PlayerSheetMask(progress: progress))
            .offset(y: travel * (1 - progress))
    }
}

/// Shared by the artwork and the header so reversing a tap retargets the
/// running spring instead of starting a second, independent transition.
private enum MusicMotion {
    static var presentation: Animation {
        if #available(iOS 17, *) { return .spring(duration: 0.48, bounce: 0.08) }
        return .spring(response: 0.46, dampingFraction: 0.92)
    }

    static var control: Animation {
        if #available(iOS 17, *) { return .snappy(duration: 0.30) }
        return .spring(response: 0.30, dampingFraction: 0.88)
    }
}

@MainActor struct MusicPlayerChrome: View {
    @ObservedObject var game: Game
    @ObservedObject var player: OfflinePlayback
    @ObservedObject var imports: PlayerArtistImports
    @Binding var tab: Int
    @Binding var previousTab: Int
    var waveActive: Bool
    var compact: Bool
    var restoreBar: () -> Void
    var artist: (String) -> Void
    var exit: () -> Void
    var telegram: () -> Void
    @Environment(\.musicAppearance) private var style
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage("MT.volume") private var volume = 1.0
    @Namespace private var dockSpace
    @State private var pane = MusicPane.artwork
    @State private var forwardCount = 0
    @State private var backCount = 0
    @State private var holdingPlayer = false
    @GestureState(resetTransaction: Transaction(animation: .spring(response: 0.36, dampingFraction: 0.9))) private var drag: CGFloat = 0
    @State private var add = false
    @State private var playlist: SavedTrack?
    @State private var edit: SavedTrack?
    @State private var speech = "Device"
    @State private var cover = "Auto"
    @State private var lyrics = "Auto"
    @State private var backdropTint = Color(white: 0.30)

    private var motion: Animation? {
        reduced ? nil : MusicMotion.presentation
    }
    private var tint: Color { MusicAppearance.tint }
    private var expanded: Bool { tab == 1 && player.track != nil }

    private func presentation(height: CGFloat) -> AnyTransition {
        if reduced { return .identity }
        if !style.glass { return .offset(y: height + 110) }
        let distance = max(0, height - (compact ? 62 : 128))
        return .modifier(active: PlayerSheetReveal(progress: 0, travel: distance),
                         identity: PlayerSheetReveal(progress: 1, travel: distance))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                if expanded, let track = player.track {
                    full(track, size: geo.size)
                        .background { playerBackdrop.ignoresSafeArea(.container).allowsHitTesting(false) }
                        .offset(y: drag)
                        .transition(presentation(height: geo.size.height))
                        .zIndex(1)
                } else {
                    dock.transition(reduced ? .identity : .opacity.combined(with: .offset(y: 18)))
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
                    // Keep the visual layer alive during the spring, but mount
                    // a foreground button only while there is a pane to close.
                    ZStack {
                        coverImage(track, side: 420)
                            .id(track.id).transition(.opacity)
                            .scaleEffect(side / 420)
                            .frame(width: side, height: side)
                            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                            .shadow(color: .black.opacity(0.28), radius: side * 0.055, y: side * 0.04)
                            .allowsHitTesting(false).accessibilityHidden(true)

                        if slot == .small {
                            MusicHitButton(label: L10n.text("Offline back to player"),
                                           identifier: "apple-player-artwork", action: showArtwork)
                                .frame(width: side, height: side)
                                .transition(.identity)
                        }
                    }
                    .position(x: rect.midX, y: rect.midY)
                    .animation(motion, value: slot)
                    .animation(motion, value: paused)
                    .animation(reduced ? nil : .easeInOut(duration: 0.24), value: track.id)
                }
            }
        }
        .foregroundStyle(.white).buttonStyle(.plain)
        .onChange(of: player.track?.id) { id in
            if id == nil && tab == 1 { collapse() }
        }
        .onChange(of: tab) { if $0 != 1 { previousTab = $0 } }
        .onAppear {
            if tab != 1 { previousTab = tab }
            if let color = player.adaptiveAccent { backdropTint = color }
        }
        .onChange(of: player.adaptiveAccent) { color in
            if let color { backdropTint = color }
        }
#if SPECTRUM_VISUAL_CAPTURE
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("QA.MusicTransition"))) { _ in
            Task { @MainActor in
                open()
                try? await Task.sleep(nanoseconds: 850_000_000)
                player.toggle()
                try? await Task.sleep(nanoseconds: 750_000_000)
                skip(1)
                try? await Task.sleep(nanoseconds: 700_000_000)
                show(.queue)
                try? await Task.sleep(nanoseconds: 950_000_000)
                showArtwork()
                try? await Task.sleep(nanoseconds: 750_000_000)
                show(.lyrics)
                try? await Task.sleep(nanoseconds: 4_100_000_000)
                showArtwork()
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
    private func show(_ target: MusicPane) { withAnimation(motion) { pane = target } }
    private func showArtwork() { show(.artwork) }

    @ViewBuilder private var dock: some View {
        if #available(iOS 26, *), style.glass {
            // Share the material render pass without fusing the separated capsules.
            GlassEffectContainer(spacing: 0) { dockContents }
        } else {
            dockContents
        }
    }

    private var dockContents: some View {
        let layout = compact ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: style.glass ? 8 : 0))
        return layout {
            if compact {
                if #available(iOS 26, *) {
                    Button { withAnimation(motion) { restoreBar() } } label: {
                        Image(systemName: "music.note.list").font(.title2).foregroundStyle(tint)
                            .frame(width: 56, height: 56).contentShape(Circle())
                    }.accessibilityLabel(L10n.text("Music library"))
                        .glassEffect(.regular.interactive(), in: Circle())
                        .glassEffectID("tabs", in: dockSpace)
                }
            }
            if !waveActive, let track = player.track {
                HStack(spacing: 0) {
                    Button(action: open) {
                        HStack(spacing: 12) {
                            coverSpace(.mini, side: style.glass ? 34 : 42)
                            title(track, size: 16)
                        }.frame(maxWidth: .infinity, minHeight: 50, alignment: .leading).contentShape(Rectangle())
                    }
                    .clipped().contentShape(Rectangle())
                    .simultaneousGesture(DragGesture(minimumDistance: 16).onEnded { v in
                        if abs(v.translation.width) > abs(v.translation.height) {
                            if abs(v.translation.width) > 46 { player.skip(v.translation.width < 0 ? 1 : -1) }
                        } else if v.translation.height < -30 { open() }
                    })
                    .contextMenu { actions(track) }
                    .accessibilityIdentifier("apple-player-open")
                    MiniTransport(player: player)
                }.padding(.leading, style.glass ? 15 : 18).padding(.trailing, 10)
                    .frame(height: style.glass ? 56 : 64)
                    .modifier(MiniSurface(glass: style.glass))
            }
            if !compact { bottomDock }
        }.padding(.horizontal, style.glass ? 14 : 0).padding(.bottom, style.glass ? 6 : 0)
    }

    private var selectedDockTab: Int { tab == 2 ? 2 : 0 }

    @ViewBuilder private var bottomDock: some View {
        if #available(iOS 26, *), style.glass {
            MusicGlassTabSelection(selected: selectedDockTab, reduced: reduced, select: chooseDockTab) {
                dockButtons(highlighted: $0)
            }
            .glassEffect(.regular, in: Capsule())
            .glassEffectID("tabs", in: dockSpace)
        } else {
            dockButtons(highlighted: selectedDockTab).padding(4)
                .background {
                    Rectangle().fill(.regularMaterial).ignoresSafeArea(.container, edges: .bottom)
                        .overlay(alignment: .top) { Divider() }
                }
        }
    }

    private func chooseDockTab(_ index: Int) {
        switch index {
        case 0, 2: withAnimation(reduced ? nil : MusicMotion.control) { tab = index }
        case 1: open()
        default: break
        }
    }

    private func dockButtons(highlighted: Int) -> some View {
        HStack(spacing: 0) {
            dockItem("square.stack.fill", "Music library", selected: selectedDockTab == 0,
                     highlighted: highlighted == 0) { chooseDockTab(0) }
            ZStack {
                ModeHoldButton(accent: tint, selected: false, enabled: true, reduced: reduced,
                    tracking: $holdingPlayer, select: open, commit: exit)
                    .clipShape(Capsule())
                dockItem("play.fill", "Player", selected: false, highlighted: highlighted == 1, action: open)
                    .allowsHitTesting(false)
            }.frame(maxWidth: .infinity).frame(height: style.glass ? 50 : 44)
                .accessibilityElement(children: .ignore).accessibilityLabel(L10n.text("Player"))
                .accessibilityAddTraits(.isButton).accessibilityAction { open() }
                .accessibilityAction(named: Text(L10n.text("Return to game")), exit)
            dockItem("gearshape.fill", "Settings", selected: selectedDockTab == 2,
                     highlighted: highlighted == 2) { chooseDockTab(2) }
        }
    }

    private func dockItem(_ icon: String, _ key: String, selected: Bool, highlighted: Bool,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 20, weight: .medium))
                    .scaleEffect(!reduced && highlighted ? 1.07 : 1)
                    .animation(reduced ? nil : MusicMotion.control, value: highlighted)
                Text(L10n.text(key)).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
            }.frame(maxWidth: .infinity).frame(height: style.glass ? 50 : 44)
                .foregroundStyle(highlighted ? tint : Color.white.opacity(0.75))
                .contentShape(Rectangle())
        }.accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier(key == "Settings" ? "apple-dock-settings" : key == "Music library" ? "apple-dock-library" : "apple-dock-player")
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
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentTransition(.opacity)
            .animation(reduced ? nil : .easeInOut(duration: 0.20), value: track.id)
    }

    // The existing player extracts the cover color asynchronously. A static
    // gradient uses that result without continuously blurring a screen-sized image.
    private var playerBackdrop: some View {
        LinearGradient(colors: [
            SpectrumStyle.mix(Color(white: 0.12), backdropTint, 0.39),
            SpectrumStyle.mix(Color(white: 0.09), backdropTint, 0.20),
            SpectrumStyle.mix(Color(white: 0.07), backdropTint, 0.13)
        ], startPoint: .topLeading, endPoint: .bottomTrailing)
        .animation(reduced ? nil : .easeInOut(duration: 0.34), value: backdropTint)
    }

    private func dismissDrag(allowsTrackSkip: Bool) -> some Gesture {
        // The player moves during this gesture; measure against the stationary screen.
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($drag) { value, offset, transaction in
                transaction.animation = nil
                let dy = value.translation.height
                offset = !reduced && dy > abs(value.translation.width) ? dy : 0
            }.onEnded { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if dy > abs(dx), dy > 100 || (dy > 32 && value.predictedEndTranslation.height > 220) {
                    collapse()
                } else if allowsTrackSkip && abs(dx) > max(65, abs(dy)) {
                    skip(dx < 0 ? 1 : -1)
                }
            }
    }

    private var grabber: some View {
        Capsule().fill(.white.opacity(0.52)).frame(width: style.glass ? 40 : 35, height: 5)
            .frame(maxWidth: .infinity).frame(height: 44).contentShape(Rectangle())
            .gesture(dismissDrag(allowsTrackSkip: false).exclusively(before: TapGesture().onEnded { _ in collapse() }))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.text("Back"))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("apple-player-grabber")
            .accessibilityAction { collapse() }
    }

    private func full(_ track: SavedTrack, size: CGSize) -> some View {
        let compact = size.height < 670
        let width = min(size.width, 540)
        let content = VStack(spacing: 0) {
            grabber
            playerStage(track, compact: compact)
            // Keep the seek, volume and transport controls mounted across all
            // panes, including a change while the waveform is expanded.
            playerControls(track, compact: compact)
        }.frame(width: width)
        return Group {
            if size.height < 460 {
                ScrollView(showsIndicators: false) { content.frame(height: 510) }
            } else {
                content
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityAction(.escape, collapse)
    }

    private func playerStage(_ track: SavedTrack, compact: Bool) -> some View {
        GeometryReader { geo in
            let header: CGFloat = 56
            let bottom = max(0, geo.size.height - header - (compact ? 6 : 16))
            let artworkHeight = max(0, bottom - (compact ? 14 : 26))
            let side = max(1, min(geo.size.width - 64, artworkHeight))
            ZStack(alignment: .topLeading) {
                if pane == .artwork {
                    coverSpace(.large, side: side)
                        .frame(width: geo.size.width, height: artworkHeight)
                        .contentShape(Rectangle())
                        .gesture(dismissDrag(allowsTrackSkip: true))
                        .accessibilityElement(children: .ignore)
                        .accessibilityAddTraits(.isImage)
                        .accessibilityLabel(track.displayTitle)
                        .accessibilityIdentifier("apple-player-large-cover")
                } else {
                    paneContent(track)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .clipped()
                        .padding(.top, header + 8)
                        .transition(reduced ? .identity : .asymmetric(
                            insertion: .opacity.combined(with: .offset(y: 14))
                                .animation(.easeOut(duration: 0.22).delay(0.22)),
                            removal: .opacity.animation(.easeOut(duration: 0.075))))
                }

                movingHeader(track, height: header)
                    .offset(y: pane == .artwork ? bottom : 0)

                if pane != .artwork {
                    coverSpace(.small, side: 52)
                        .padding(.leading, 24).padding(.top, 2)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }.frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }

    // Apply the long vertical translation to one geometry group. Otherwise
    // the artist button can pick up a different curve from the title text
    // when their font sizes change, briefly crossing the title mid-flight.
    @ViewBuilder private func movingHeader(_ track: SavedTrack, height: CGFloat) -> some View {
        let row = metadata(track).frame(height: height)
        if #available(iOS 17, *) {
            row.geometryGroup()
        } else {
            row.compositingGroup()
        }
    }

    @ViewBuilder private func paneContent(_ track: SavedTrack) -> some View {
        if pane == .queue {
            upcoming
        } else {
            OfflinePlayerLyrics(raw: track.displayLyrics, accent: .white, clock: player.clock,
                full: true, vinyl: true, appleMotion: true, seek: player.seek, expand: {})
                .id(track.id).padding(.horizontal, 24)
        }
    }

    private func playerControls(_ track: SavedTrack, compact: Bool) -> some View {
        VStack(spacing: 2) {
            MusicTimeline(clock: player.clock, duration: player.duration, peaks: player.seekPeaks, seek: player.seek)
                .id(track.id).padding(.horizontal, 32)
            HStack(spacing: compact ? 22 : 34) {
                skipButton(-1, size: compact ? 28 : 34)
                playButton(compact ? 42 : 52)
                skipButton(1, size: compact ? 28 : 34)
            }.frame(height: compact ? 64 : 90).buttonStyle(TransportPress())
            HStack(spacing: 12) {
                Image(systemName: "speaker.fill")
                MusicBar(value: $volume).accessibilityLabel(L10n.text("Volume"))
                Image(systemName: "speaker.wave.3.fill")
            }.font(.caption).foregroundStyle(.white.opacity(0.72)).padding(.horizontal, 30)
            HStack(spacing: compact ? 40 : 58) {
                paneButton(.lyrics, "quote.bubble", "Lyrics")
                Button { withAnimation(motion) { tab = 0 } } label: {
                    Image(systemName: "music.note.list").font(.title2).frame(width: 44, height: 44)
                }.accessibilityLabel(L10n.text("Music library"))
                paneButton(.queue, "list.bullet", "Queue")
            }.padding(.horizontal, 15).padding(.vertical, 4)
                .padding(.bottom, compact ? 2 : 12)
        }
    }

    private func metadata(_ track: SavedTrack) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                title(track, size: pane == .artwork ? 21 : 17)
                Button { artist(track.artist) } label: {
                    HStack(spacing: 5) {
                        Text(player.cloudStatus ?? L10n.artist(track)).lineLimit(1)
                            .contentTransition(.opacity)
                            .animation(reduced ? nil : .easeInOut(duration: 0.20), value: track.id)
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
                .accessibilityIdentifier("apple-player-more")
        }.padding(.leading, pane == .artwork ? 32 : 88).padding(.trailing, 22).frame(minHeight: 55)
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
            show(pane == target ? .artwork : target)
        } label: {
            Image(systemName: icon).font(.title2).frame(width: 44, height: 44)
                .foregroundStyle(.white.opacity(pane == target ? 1 : 0.7)).contentShape(Rectangle())
                .symbolVariant(pane == target ? .fill : .none)
                .musicSymbolResponse(pane == target, reduced: reduced)
        }.accessibilityLabel(L10n.text(key)).accessibilityAddTraits(pane == target ? .isSelected : [])
            .accessibilityIdentifier(target == .lyrics ? "apple-pane-lyrics" : "apple-pane-queue")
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
                    Image(systemName: "shuffle").musicSymbolResponse(player.queue.shuffle, reduced: reduced).frame(width: 44, height: 44).contentShape(Rectangle())
                        .background(.white.opacity(player.queue.shuffle ? 0.28 : 0), in: Circle())
                }.accessibilityLabel(L10n.text("Offline shuffle")).disabled(player.archiveRecording != nil)
                Button { player.cycleRepeat() } label: {
                    Image(systemName: player.queue.repeatMode == .one ? "repeat.1" : "repeat")
                        .musicSymbolResponse(player.queue.repeatMode, reduced: reduced)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                        .background(.white.opacity(player.queue.repeatMode != .off ? 0.28 : 0), in: Circle())
                }.accessibilityLabel(L10n.text("Offline repeat")).disabled(player.archiveRecording != nil)
                Button { add = true } label: { Image(systemName: "plus").frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .accessibilityLabel(L10n.text("Offline add to queue"))
            }.padding(.horizontal, 24)
            let indexedLibrary = Dictionary(game.library.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let songs = player.queue.upcoming.compactMap { indexedLibrary[$0] }
            let ids = songs.map(\.id)
            List {
                ForEach(songs, id: \.id) { song in
                    let id = song.id
                        Button { player.select(id) } label: {
                            MusicRowLabel(track: song, current: false)
                        }.swipeActions {
                            Button(L10n.text("Remove"), role: .destructive) { player.removeUpcoming(id) }
                        }.contextMenu {
                            Button(L10n.text("Offline play next")) { player.playNext(id) }
                            Button(L10n.text("Remove"), role: .destructive) { player.removeUpcoming(id) }
                        }.listRowBackground(Color.clear)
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

/// The tab buttons keep their normal hit targets and selected VoiceOver state.
/// Only a drag starting on the current lens can reselect, so a press on Play
/// remains the existing UIKit hold gesture rather than becoming a dock drag.
@available(iOS 26.0, *)
private struct MusicGlassTabSelection<Content: View>: View {
    let selected: Int
    let reduced: Bool
    let select: (Int) -> Void
    let content: (Int) -> Content
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Namespace private var trackSpace
    @GestureState private var travel: CGFloat?

    init(selected: Int, reduced: Bool, select: @escaping (Int) -> Void,
         @ViewBuilder content: @escaping (Int) -> Content) {
        self.selected = selected
        self.reduced = reduced
        self.select = select
        self.content = content
        _travel = GestureState(wrappedValue: nil, resetTransaction: Transaction(
            animation: reduced ? nil : .spring(response: 0.32, dampingFraction: 0.87)
        ))
    }

    var body: some View {
        GeometryReader { geo in
            let cell = geo.size.width / 3
            let origin = cell * (CGFloat(selected) + 0.5)
            let x = cell > 0 ? min(max(origin + (reduced ? 0 : (travel ?? 0)), cell * 0.5), cell * 2.5) : 0
            let followingFinger = !reduced && travel != nil
            let preview = followingFinger ? index(at: x, width: cell) : selected
            ZStack {
                // One native glass surface behind all tabs. A second glass
                // lens inside the same container samples and blurs its own
                // labels. Only the selection tint travels above the surface.
                Capsule().fill(.white.opacity(reduceTransparency ? 0.23 : followingFinger ? 0.20 : 0.13))
                    .frame(width: max(1, cell - (followingFinger ? 1 : 5)), height: followingFinger ? 50 : 48)
                    .animation(reduced ? nil : MusicMotion.control, value: followingFinger)
                    .position(x: x, y: geo.size.height * 0.5)
                    .animation(reduced ? nil : MusicMotion.control, value: selected)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                content(preview)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .contentShape(Rectangle())
            .coordinateSpace(name: trackSpace)
            .simultaneousGesture(DragGesture(minimumDistance: 14, coordinateSpace: .named(trackSpace))
                .updating($travel) { drag, value, transaction in
                    guard cell.isFinite, cell > 0, index(at: drag.startLocation.x, width: cell) == selected,
                          value != nil || isHorizontal(drag.translation) else { return }
                    transaction.animation = nil
                    value = drag.translation.width
                }
                .onEnded { drag in
                    guard cell.isFinite, cell > 0, index(at: drag.startLocation.x, width: cell) == selected,
                          isHorizontal(drag.translation) else { return }
                    // Release to the nearest actual cell, not a velocity projection.
                    let destination = index(at: origin + drag.translation.width, width: cell)
                    if destination != selected { select(destination) }
                })
        }
        .frame(height: 50)
        .padding(4)
    }

    private func isHorizontal(_ delta: CGSize) -> Bool {
        abs(delta.width) >= 14 && abs(delta.width) > abs(delta.height) * 1.25
    }

    private func index(at x: CGFloat, width: CGFloat) -> Int {
        guard x.isFinite, width.isFinite, width > 0 else { return selected }
        if x < width { return 0 }
        return x < width * 2 ? 1 : 2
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
    let seek: (Double) -> Void
    @GestureState private var draft: Double? = nil
    @State private var waveform = false
    @State private var waveformPreview: Double?
    @State private var lastTick: Double?
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var expanded: Bool { waveform && !peaks.isEmpty }

    private var length: Double { duration.isFinite ? max(0, duration) : 0 }
    private func bounded(_ value: Double) -> Double { value.isFinite ? min(length, max(0, value)) : 0 }
    private func stamp(_ value: Double) -> String {
        let seconds = Int(value.isFinite ? min(8640000, max(0, value)) : 0)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    var body: some View {
        let position = bounded((expanded ? waveformPreview : draft.map { $0 * length }) ?? clock.time)
        let progress = length > 0 ? position / length : 0
        VStack(spacing: -8) {
            Group {
                if expanded {
                    OfflineSeekRail(elapsed: clock.time, duration: length, peaks: peaks,
                        accent: .white.opacity(0.82), centered: false, expectsSamples: false,
                        closedHeight: 44, openHeight: 44, compactWaveStyle: true, musicStyle: true,
                        expanded: $waveform, seek: seek, previewChanged: { waveformPreview = $0 })
                } else {
                    GeometryReader { geo in
                        ApplePlayerSliderRail(progress: progress, active: draft != nil,
                                              interpolate: isPlaybackTick)
                            .gesture(DragGesture(minimumDistance: 0)
                                .updating($draft) { value, draft, transaction in
                                    transaction.animation = nil
                                    if length > 0, !Self.vertical(value.translation) {
                                        draft = ApplePlayerSliderRail.fraction(value.location.x, width: geo.size.width)
                                    } else { draft = nil }
                                }
                                .onEnded { value in
                                    if Self.vertical(value.translation) {
                                        guard !peaks.isEmpty, OfflineSeekGeometry.expandedAfterVerticalPull(value.translation.height) == true else { return }
                                        withAnimation(reduced ? nil : .easeInOut(duration: 0.24)) { waveform = true }
                                    } else if length > 0 {
                                        seek(ApplePlayerSliderRail.fraction(value.location.x, width: geo.size.width) * length)
                                    }
                                })
                    }
                }
            }.frame(height: 44)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.text("Offline seek"))
                .accessibilityValue(stamp(position))
                .accessibilityIdentifier("apple-player-seek")
                .accessibilityAdjustableAction { direction in
                    guard length > 0 else { return }
                    switch direction {
                    case .increment: seek(bounded(position + 5))
                    case .decrement: seek(bounded(position - 5))
                    @unknown default: break
                    }
                }
                .accessibilityAction(named: Text(L10n.text("Wave"))) {
                    guard !peaks.isEmpty else { return }
                    withAnimation(reduced ? nil : .easeInOut(duration: 0.24)) { waveform.toggle() }
                }
            HStack {
                Text(verbatim: stamp(position))
                Spacer()
                Text(verbatim: "−" + stamp(length - position))
            }.font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(draft == nil ? 0.60 : 1))
                .allowsHitTesting(false)
        }
        .onChange(of: clock.time) { lastTick = $0 }
    }

    private var isPlaybackTick: Bool {
        guard let lastTick, draft == nil, !reduced else { return false }
        let delta = clock.time - lastTick
        return delta > 0 && delta < 0.22
    }
    private static func vertical(_ delta: CGSize) -> Bool {
        abs(delta.height) > max(8, abs(delta.width))
    }
}

private struct ApplePlayerSliderRail: View {
    let progress: Double
    let active: Bool
    var interpolate = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    static func fraction(_ location: CGFloat, width: CGFloat) -> Double {
        guard location.isFinite, width.isFinite, width > 0 else { return 0 }
        return Double(min(1, max(0, location / width)))
    }

    var body: some View {
        GeometryReader { geometry in
            // Clip once so the playhead stays straight at any position. Only
            // interpolate normal clock ticks; taps and seeks apply immediately.
            Rectangle().fill(.white.opacity(active ? 0.34 : 0.24))
                .overlay {
                    Rectangle().fill(.white.opacity(active ? 1 : 0.76))
                        .scaleEffect(x: CGFloat(progress), y: 1, anchor: .leading)
                        .animation(interpolate ? .linear(duration: 0.10) : nil, value: progress)
                }
                .frame(height: active ? 14 : 7)
                .clipShape(Capsule())
                .animation(reduced ? nil : .spring(response: 0.28, dampingFraction: 0.92), value: active)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }.contentShape(Rectangle())
    }
}

private struct MusicBar: View {
    @Binding var value: Double
    @GestureState private var draft: Double? = nil

    var body: some View {
        GeometryReader { geo in
            ApplePlayerSliderRail(progress: draft ?? min(1, max(0, value.isFinite ? value : 0)), active: draft != nil)
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($draft) { event, draft, transaction in
                        transaction.animation = nil
                        draft = ApplePlayerSliderRail.fraction(event.location.x, width: geo.size.width)
                    }
                    .onChanged { event in
                        let step = (ApplePlayerSliderRail.fraction(event.location.x, width: geo.size.width) * 100).rounded() / 100
                        if step != value { value = step }
                    }
                    .onEnded { event in value = ApplePlayerSliderRail.fraction(event.location.x, width: geo.size.width) })
        }.frame(height: 44)
            .accessibilityElement(children: .ignore).accessibilityValue(Text(value, format: .percent))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: value = min(1, value + 0.05)
                case .decrement: value = max(0, value - 0.05)
                @unknown default: break
                }
            }
    }
}

struct MusicScrollObserver: ViewModifier {
    let minimize: ((Bool) -> Void)?
    @State private var compact = false
    @State private var turningPoint = 0.0

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26, *), let minimize {
            content.onScrollGeometryChange(for: Int.self) { geometry in
                // Rubber-banding at the bottom isn't a change of scroll
                // direction. Keep it out of the dock's collapse threshold.
                let end = max(0, geometry.contentSize.height + geometry.contentInsets.top
                              + geometry.contentInsets.bottom - geometry.containerSize.height)
                let y = min(end, geometry.contentOffset.y + geometry.contentInsets.top)
                return y.isFinite ? Int(max(0, min(y, 10_000_000)) / 8) * 8 : 0
            } action: { _, next in
                let y = Double(next)
                if compact {
                    turningPoint = max(turningPoint, y)
                    if y <= 8 || turningPoint - y >= 48 {
                        compact = false
                        turningPoint = y
                        minimize(false)
                    }
                } else {
                    turningPoint = min(turningPoint, y)
                    if y >= 56, y - turningPoint >= 56 {
                        compact = true
                        turningPoint = y
                        minimize(true)
                    }
                }
            }.onDisappear {
                compact = false
                turningPoint = 0
                minimize(false)
            }
        } else { content }
    }
}

// Native hit targets stay independent of the animated SwiftUI content.
private struct MusicHitButton: UIViewRepresentable {
    let label: String
    let identifier: String
    let action: () -> Void

    final class Control: UIButton {
        var invoke: () -> Void = {}
        @objc func activate() { invoke() }

        override var isHighlighted: Bool {
            didSet {
                guard oldValue != isHighlighted else { return }
                let color = isHighlighted ? UIColor.white.withAlphaComponent(0.12) : .clear
                if isHighlighted || UIAccessibility.isReduceMotionEnabled {
                    backgroundColor = color
                } else {
                    UIView.animate(withDuration: 0.14, delay: 0,
                        options: [.beginFromCurrentState, .allowUserInteraction]) { self.backgroundColor = color }
                }
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            layer.cornerRadius = min(bounds.height, bounds.width) * 0.5
        }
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
            MusicHitButton(label: L10n.text(player.artworkPlaying ? "Pause" : "Play"), identifier: "music.mini.toggle") {
                player.toggle()
            }.frame(width: 50, height: 50)
                .overlay {
                    MusicPlaySymbol(playing: player.artworkPlaying, size: 23)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            MusicHitButton(label: L10n.text("Next"), identifier: "music.mini.next") {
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
            .contentShape(Rectangle())
            .background {
                Circle().fill(.white.opacity(configuration.isPressed ? 0.12 : 0))
                    .allowsHitTesting(false)
            }
            .scaleEffect(configuration.isPressed && !reduced ? 0.92 : 1)
            .animation(reduced ? nil : configuration.isPressed ? .easeOut(duration: 0.09) : MusicMotion.control,
                       value: configuration.isPressed)
    }
}

/// Keep a fixed footprint. The two rounded halves of Play separate into
/// Pause bars without the disappearing frame of a symbol replacement.
struct MusicPlaySymbol: View {
    let playing: Bool
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        MusicPlayShape(pause: playing ? 1 : 0)
            .fill()
            .frame(width: size, height: size)
            .animation(reduced ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: playing)
            .accessibilityHidden(true)
    }
}

private struct MusicPlayShape: Shape {
    var pause: CGFloat
    var animatableData: CGFloat {
        get { pause }
        set { pause = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let t = min(1, max(0, pause))
        func pt(_ x: CGFloat, _ y: CGFloat, _ u: CGFloat, _ v: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + (x + (u - x) * t) * rect.width,
                    y: rect.minY + (y + (v - y) * t) * rect.height)
        }
        var p = Path()
        // The small overlap at rest seals the seam on non-integral scales.
        for right in [false, true] {
            let l: CGFloat = right ? 0.568 : 0.194
            let r = l + 0.238
            let a: CGFloat = right ? 0.436 : 0.16
            let b: CGFloat = right ? 0.96 : 0.466
            let top = (a - 0.16) * 0.55 + 0.06
            let tip = (b - 0.16) * 0.55 + 0.06
            let cutL: CGFloat = right ? 0 : 0.105
            let cutR: CGFloat = right ? 0.108 : 0
            let rad: CGFloat = 0.060
            p.move(to: pt(a, top + cutL, l, 0.10 + rad))
            p.addQuadCurve(to: pt(a + cutL, top + cutL * 0.55, l + rad, 0.10),
                           control: pt(a, top, l, 0.10))
            p.addLine(to: pt(b - cutR, tip - cutR * 0.55, r - rad, 0.10))
            p.addQuadCurve(to: pt(b - cutR, right ? 1 - tip + cutR * 0.55 : tip, r, 0.10 + rad),
                           control: pt(b, tip, r, 0.10))
            p.addLine(to: pt(b - cutR, 1 - tip + cutR * 0.55, r, 0.90 - rad))
            p.addQuadCurve(to: pt(b - cutR, 1 - tip + cutR * 0.55, r - rad, 0.90),
                           control: pt(b - cutR, 1 - tip + cutR * 0.55, r, 0.90))
            p.addLine(to: pt(a + cutL, 1 - top - cutL * 0.55, l + rad, 0.90))
            p.addQuadCurve(to: pt(a, 1 - top - cutL, l, 0.90 - rad),
                           control: pt(a, 1 - top, l, 0.90))
            p.closeSubpath()
        }
        return p
    }
}

/// Move intact rounded triangles through two slots. No slicing or swapping
/// of glyph halves at the midpoint, even when the user taps repeatedly.
struct MusicSkipSymbol: View {
    let forward: Bool
    let size: CGFloat
    let count: Int
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        SkipHandoff(phase: reduced ? 0 : Double(count), size: size)
            .scaleEffect(x: forward ? 1 : -1, y: 1)
            .animation(reduced ? nil : .timingCurve(0.27, 0.06, 0.20, 1, duration: 0.31), value: count)
            .accessibilityHidden(true)
    }

    private struct SkipHandoff: View, Animatable {
        var phase: Double
        let size: CGFloat
        var animatableData: Double {
            get { phase }
            set { phase = newValue }
        }

        var body: some View {
            Canvas { context, canvas in
                let t = CGFloat(phase - floor(phase))
                let step = canvas.width / 2
                func triangle(_ x: CGFloat, _ scale: CGFloat) {
                    guard scale > 0.001 else { return }
                    let side = size * scale
                    let box = CGRect(x: x * step - side * 0.53, y: (canvas.height - side) / 2,
                                     width: side, height: side)
                    context.fill(MusicPlayShape(pause: 0).path(in: box), with: .color(.white))
                }
                triangle(t * 0.5, t)
                triangle(0.5 + t, 1)
                triangle(1.5 + t * 0.5, 1 - t)
            }.frame(width: size * 1.44, height: size)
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
