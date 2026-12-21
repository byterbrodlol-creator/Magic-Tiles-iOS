import SwiftUI
import UIKit


enum MusicAppearance: String, CaseIterable {
    case spectrum = "Spectrum"
    case classic = "Apple Music Classic"
    case liquid = "Apple Music Liquid Glass"
    static let key = "MT.offlinePlayer.appearance"
    static let miniProgressKey = "MT.offlinePlayer.miniProgress"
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
    @AppStorage(WeeklyPreference.motion) private var animate = true
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.verticalSizeClass) private var vertical

    private let labels = ["Spectrum", "iOS 18", "iOS 26"]
    private let options = MusicAppearance.allCases
    private let rowHeight: CGFloat = 44
    private var skin: MusicAppearance { choice.effective }
    private var selected: Int { options.firstIndex(of: skin) ?? 0 }

    var body: some View {
        // Keep the labels outside the changing theme material and marker.
        HStack(spacing: 0) {
            ForEach(labels.indices, id: \.self) { i in
                Button { select(i) } label: {
                    Text(verbatim: labels[i])
                        .font(.system(size: vertical == .compact ? 12 : 13, weight: .semibold))
                        .tracking(-0.15)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(ink(i))
                        .frame(maxWidth: .infinity)
                        .frame(height: rowHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!options[i].supported)
                .opacity(options[i].supported ? 1 : 0.5)
                .accessibilityAddTraits(i == selected ? .isSelected : [])
                .accessibilityIdentifier("music.appearance.\(i)")
            }
        }
        .frame(height: rowHeight)
        .background {
            GeometryReader { geo in
                let slot = geo.size.width / CGFloat(labels.count)
                marker(slot)
                    .frame(width: slot, height: rowHeight)
                    .offset(x: CGFloat(selected) * slot)
                    .animation(animate && !reduced ? .timingCurve(0.20, 0.82, 0.25, 1, duration: 0.31) : nil,
                               value: selected)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .padding(4)
        .background {
            Color.clear.weeklyMaterial(skin, radius: skin == .spectrum ? 0 : skin.glass ? 100 : 11,
                                       fill: skin == .spectrum ? skin.panel : WeeklyPlot.color(0x242426))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .weeklyPlotArrows { select(max(0, min(options.count - 1, selected + $0))) }
    }

    private func select(_ index: Int) {
        let option = options[index]
        guard option.supported, option != choice else { return }
        choice = option
    }

    private func ink(_ index: Int) -> Color {
        if skin != .spectrum { return index == selected ? .white : WeeklyPlot.color(0xeeeef0) }
        return index == selected ? SpectrumStyle.ink(.white) : skin.muted
    }

    @ViewBuilder private func marker(_ slot: CGFloat) -> some View {
        if skin == .spectrum {
            let slant = 0.08 * slot / rowHeight
            SpectrumSlant(left: selected == 0 ? 0 : slant,
                          right: selected == labels.count - 1 ? 0 : slant)
                .fill(.white)
        } else if skin.glass {
            Capsule()
                .fill(LinearGradient(colors: [.white.opacity(0.27), .white.opacity(0.14)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Capsule().strokeBorder(.white.opacity(0.27), lineWidth: 0.7))
                .shadow(color: .black.opacity(0.07), radius: 4, y: 3)
        } else {
            RoundedRectangle(cornerRadius: 9)
                .fill(WeeklyPlot.color(0x56565b))
                .shadow(color: .black.opacity(0.26), radius: 2.5, y: 1)
        }
    }
}

private enum MusicPane { case artwork, lyrics, queue }

// The glass card and the full player live in the same coordinate system.
// Clip the backing surface only. No intrinsic size changes during a gesture.
private struct PlayerSheetMask: Shape {
    let source: CGRect
    let safeArea: EdgeInsets
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let p = min(1, max(0, progress))
        let remaining = 1 - p
        let bleed = p * p * p * p
        let left = source.minX * remaining - (safeArea.leading + 1) * bleed
        let top = source.minY * remaining - (safeArea.top + 1) * bleed
        let right = source.maxX * remaining + rect.width * p + (safeArea.trailing + 1) * bleed
        let bottom = source.maxY * remaining + rect.height * p + (safeArea.bottom + 1) * bleed
        let frame = CGRect(x: left, y: top, width: max(0, right - left), height: max(0, bottom - top))
        let radius = min(32, source.height / 2) * (1 - bleed)
        return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: frame)
    }
}

// One value drives the mini text, full controls and surface. The text never
// stretches into a different aspect ratio or competes with the drag handle.
private struct PlayerFade: AnimatableModifier {
    var progress: CGFloat
    let start: CGFloat
    let end: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    func body(content: Content) -> some View {
        let amount = min(1, max(0, (progress - start) / (end - start)))
        content.opacity(Double(amount))
    }
}

private struct MusicBackdrop: View {
    let tint: Color
    let moving: Bool
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var flow = false

    var body: some View {
        let animate = moving && scene == .active && !reduced && !ProcessInfo.processInfo.isLowPowerModeEnabled
        // Keep the entire radial falloff inside the moving layer. A gradient
        // drawn into the screen width ends abruptly when its edge drifts in.
        let radius: CGFloat = 420
        LinearGradient(colors: [
            SpectrumStyle.mix(Color(white: 0.13), tint, 0.47),
            SpectrumStyle.mix(Color(white: 0.09), tint, 0.18)
        ], startPoint: .topLeading, endPoint: .bottomTrailing)
        .overlay {
            RadialGradient(colors: [tint.opacity(0.35), tint.opacity(0)],
                           center: .center, startRadius: 0, endRadius: radius)
                .frame(width: 2 * radius + 2, height: 2 * radius + 2)
                .offset(x: flow ? 78 : -72, y: flow ? -34 : -230)
        }
        .clipped()
        .animation(reduced ? nil : .easeInOut(duration: 0.46), value: tint)
        .onAppear { setFlow(animate) }
        .onChange(of: animate) { setFlow($0) }
    }

    private func setFlow(_ enabled: Bool) {
        withAnimation(enabled ? .easeInOut(duration: 13).repeatForever(autoreverses: true) : nil) {
            flow = enabled
        }
    }
}

// Slow movement stays inside the sleeve. The sleeve has a fixed layout footprint
// and is the same view in mini, Now Playing, Lyrics and Up Next.
private struct ArtworkMotion: ViewModifier {
    let active: Bool
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var zoom = false

    func body(content: Content) -> some View {
        let animate = active && !reduced && scene == .active && !ProcessInfo.processInfo.isLowPowerModeEnabled
        content.scaleEffect(zoom ? 1.035 : 1)
            .onAppear { setMotion(animate) }
            .onChange(of: animate) { setMotion($0) }
    }

    private func setMotion(_ enabled: Bool) {
        let settle: Animation? = reduced ? nil : .easeOut(duration: 0.30)
        withAnimation(enabled ? .easeInOut(duration: 12).repeatForever(autoreverses: true) : settle) {
            zoom = enabled
        }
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
    @Namespace private var playerSpace
    @State private var miniFrame = CGRect.zero
    @State private var retainSheet = false
    @GestureState(resetTransaction: Transaction(animation: MusicMotion.presentation)) private var lift: CGFloat = 0
    @Namespace private var dockSpace
    @State private var pane = MusicPane.artwork
    @State private var forwardCount = 0
    @State private var backCount = 0
    @State private var holdingPlayer = false
    @GestureState(resetTransaction: Transaction(animation: MusicMotion.presentation)) private var drag: CGFloat = 0
    @State private var add = false
    @State private var playlist: SavedTrack?
    @State private var edit: SavedTrack?
    @State private var fadeTrack: SavedTrack?
    @State private var speech = "Device"
    @State private var cover = "Auto"
    @State private var lyrics = "Auto"
    @State private var backdropTint = Color(white: 0.30)

    private var motion: Animation? {
        reduced ? nil : MusicMotion.presentation
    }
    private var tint: Color { MusicAppearance.tint }
    private var expanded: Bool { tab == 1 && player.track != nil }

    private var lifting: Bool { lift > 0 && !reduced && style.glass }
    private var presenting: Bool { expanded || lifting }

    var body: some View {
        GeometryReader { geo in
            let source = miniFrame.isEmpty || waveActive
                ? CGRect(x: 0, y: geo.size.height, width: geo.size.width, height: 0) : miniFrame
            let distance = max(1, source.midY)
            let progress = reduced ? (expanded ? CGFloat(1) : 0)
                : min(1, max(0, expanded ? 1 - drag / distance : lift / distance))
            let glass = style.glass && !waveActive
            ZStack(alignment: .bottom) {
                dock
                    .modifier(PlayerFade(progress: progress, start: 0.26, end: 0))
                    .allowsHitTesting(!expanded).accessibilityHidden(expanded)
                // Keep the modifier mounted across insertion/removal so that a
                // reversed drag continues from the currently displayed position.
                ZStack {
                    if (presenting || retainSheet), let track = player.track {
                        full(track, size: geo.size).transition(.identity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // An inserted SwiftUI child can lay out at its final position
                // before the enclosing spring settles. Wait until the sleeve
                // has cleared the title even in that first layout pass.
                .modifier(PlayerFade(progress: progress, start: 0.76, end: 0.99))
                .offset(y: glass ? source.minY * (1 - progress) : 0)
                .background {
                    if presenting || retainSheet {
                        MusicBackdrop(tint: backdropTint, moving: expanded && player.artworkPlaying)
                            .ignoresSafeArea(.container).allowsHitTesting(false).transition(.identity)
                    }
                }
                .clipShape(PlayerSheetMask(source: source, safeArea: geo.safeAreaInsets, progress: glass ? progress : 1))
                .modifier(PlayerFade(progress: progress, start: 0, end: 0.15))
                .offset(y: glass ? 0 : (geo.size.height + geo.safeAreaInsets.top + 6) * (1 - progress))
                .allowsHitTesting(expanded).accessibilityHidden(!expanded)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .coordinateSpace(name: playerSpace)
            .overlayPreferenceValue(MusicCoverAnchors.self) { anchors in
                GeometryReader { proxy in
                    if let track = player.track {
                        artwork(track, anchors: anchors, proxy: proxy, progress: progress,
                                translation: glass ? source.minY : geo.size.height + geo.safeAreaInsets.top + 6)
                    }
                }
            }
        }
        // Only retain the outgoing controls through the settlement. Hidden
        // lyrics, queues and clocks must not run while browsing the catalogue.
        .task(id: presenting) {
            if presenting { retainSheet = true; return }
            if retainSheet && !reduced {
                do { try await Task.sleep(nanoseconds: 600_000_000) } catch { return }
            }
            retainSheet = false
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
                try? await Task.sleep(nanoseconds: 650_000_000)
                await SpectrumVisualFixture.previewCoverPress()
                showArtwork()
                try? await Task.sleep(nanoseconds: 750_000_000)
                show(.lyrics)
                try? await Task.sleep(nanoseconds: 3_800_000_000)
                await SpectrumVisualFixture.previewCoverPress()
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
        .sheet(item: $fadeTrack) { TrackCrossfadeEditor(player: player, track: $0, accent: tint) }
        .sheet(item: $edit, onDismiss: { player.reconcile() }) { track in
            SongMetadataEditor(game: game, track: track, spectrum: false, speechLanguage: $speech,
                coverSource: $cover, lyricSource: $lyrics, close: { edit = nil }, playerAccent: tint)
        }
    }

    private func open() {
        guard !expanded else { return }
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
        let space = playerSpace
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
                    MiniTrackButton(clock: player.clock, duration: player.duration, expanded: expanded,
                        artwork: coverSpace(.mini, side: style.glass ? 34 : 42),
                        name: title(track, size: 16, stackBadge: compact), open: open)
                    .clipped().contentShape(Rectangle())
                    .simultaneousGesture(miniDrag)
                    .contextMenu { actions(track) }
                    .accessibilityIdentifier("apple-player-open")
                    MiniTransport(player: player)
                }.padding(.leading, style.glass ? 15 : 18).padding(.trailing, 10)
                    .frame(height: style.glass ? 56 : 64)
                    .modifier(MiniSurface(glass: style.glass))
#if SPECTRUM_VISUAL_CAPTURE
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { TelegramLayoutFixture.mini = $0 }
#endif
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { frame in
                        if !frame.isEmpty { miniFrame = frame }
                    }
            }
            if !compact { bottomDock }
        }.padding(.horizontal, style.glass ? 14 : 0).padding(.bottom, style.glass ? 6 : 0)
    }

    private var selectedDockTab: Int { expanded ? 1 : tab == 2 ? 2 : 0 }

    @ViewBuilder private var bottomDock: some View {
        if #available(iOS 26, *), style.glass {
            MusicGlassTabSelection(selected: selectedDockTab, reduced: reduced, select: chooseDockTab) {
                dockButtons(highlighted: $0)
            }
            .modifier(PlayerMaterial(glass: true))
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
                    tracking: $holdingPlayer, select: open, commit: exit, glass: style.glass)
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
    private func title(_ track: SavedTrack, size: CGFloat, stackBadge: Bool = false) -> some View {
        // Stack the badge under the title in the narrow, collapsed glass dock.
        let wavePick = player.isWavePick(track.id)
        let layout = stackBadge && wavePick
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            Text(track.displayTitle).font(.system(size: size, weight: size > 17 ? .bold : .medium))
                .lineLimit(1).truncationMode(.tail)
            if wavePick { WavePickBadge() }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .contentTransition(.opacity)
            .animation(reduced ? nil : .easeInOut(duration: 0.20), value: track.id)
    }

    @ViewBuilder private func artwork(_ track: SavedTrack, anchors: [CoverSlot: Anchor<CGRect>],
                                      proxy: GeometryProxy, progress: CGFloat, translation: CGFloat) -> some View {
        let slot: CoverSlot = pane == .artwork ? .large : .small
        let mini = anchors[.mini].map { proxy[$0] }
        let target = anchors[slot].map { proxy[$0] }
        if let frame = target ?? mini {
            let from = mini ?? CGRect(x: proxy.size.width * 0.5, y: proxy.size.height, width: 0, height: 0)
            let paused = slot == .large && !player.artworkPlaying && !reduced
            let side = from.width + (frame.width * (paused ? 0.84 : 1) - from.width) * progress
            let centerX = from.midX + (frame.midX - from.midX) * progress
            // The full-size anchor already includes the sheet's vertical
            // translation. Remove it before interpolating from the mini anchor.
            let destinationY = frame.midY - (1 - progress) * translation
            let centerY = from.midY + (destinationY - from.midY) * progress
            let radius = slot == .large ? 7 + 5 * progress : 7
            ZStack(alignment: .topLeading) {
                coverImage(track, side: 420)
                    .modifier(ArtworkMotion(active: expanded && slot == .large && player.artworkPlaying))
                    .id(track.id).transition(reduced ? .identity : .opacity)
                    .clipShape(ArtworkMask(side: side, radius: radius))
                    .shadow(color: .black.opacity(0.26), radius: 22, y: 15)
                    .modifier(ArtworkPlacement(x: centerX, y: centerY, side: side))
                    .allowsHitTesting(false).accessibilityHidden(true)
                if expanded && slot == .small {
                    MusicHitButton(label: L10n.text("Offline back to player"),
                                   identifier: "apple-player-artwork", artworkRadius: radius, action: showArtwork)
                        .frame(width: 52, height: 52)
                        .offset(x: centerX - 26, y: centerY - 26)
                        .transition(.identity)
                }
            }
            .frame(width: 420, height: 420, alignment: .topLeading)
            .animation(motion, value: slot)
            .animation(motion, value: paused)
            .animation(reduced ? nil : .easeInOut(duration: 0.24), value: track.id)
        }
    }

    private var miniDrag: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($lift) { event, amount, transaction in
                guard style.glass, !reduced else { return }
                let delta = event.translation
                if amount > 0 || -delta.height > abs(delta.width) {
                    transaction.animation = nil
                    amount = max(0, -delta.height)
                }
            }
            .onEnded { event in
                let delta = event.translation
                if abs(delta.width) > abs(delta.height) {
                    if abs(delta.width) > 46 { skip(delta.width < 0 ? 1 : -1) }
                } else if delta.height < -65 || (delta.height < -22 && event.predictedEndTranslation.height < -115) {
                    open()
                }
            }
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
                            insertion: .opacity.combined(with: .offset(y: 10))
                                .animation(.easeOut(duration: 0.18).delay(0.24)),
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
                MusicBar(apply: player.setVolume).accessibilityLabel(L10n.text("Volume"))
                Image(systemName: "speaker.wave.3.fill")
            }.font(.caption).foregroundStyle(.white.opacity(0.72)).padding(.horizontal, 30)
            HStack(spacing: compact ? 40 : 58) {
                paneButton(.lyrics, "quote.bubble", "Lyrics")
                Button { withAnimation(motion) { tab = 0 } } label: {
                    Image(systemName: "square.stack").font(.title2).frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel(L10n.text("Music library"))
                paneButton(.queue, "list.bullet", "Queue")
            }.padding(.horizontal, 15).padding(.vertical, 4)
                .modifier(PlayerMaterial(glass: style.glass))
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
                .modifier(HeadingFlight(progress: pane == .artwork ? 0 : 1))
            if player.archiveRecording == nil {
                Button { player.toggleFavorite(track) } label: {
                    Image(systemName: track.favorite == true ? "star.fill" : "star")
                        .musicSymbolResponse(track.favorite == true, reduced: reduced).id(track.id)
                        .font(.system(size: 21, weight: .medium)).frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel(L10n.text("Favorites"))
                    .accessibilityAddTraits(track.favorite == true ? .isSelected : [])
            }
            Menu { actions(track) } label: {
                Image(systemName: "ellipsis").font(.system(size: 20, weight: .bold))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel(track.displayTitle)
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
            TrackCrossfadeAction(player: player, track: track, selection: $fadeTrack)
            if !player.isTemporary(track.id) {
                Button { playlist = track } label: { Label(L10n.text("Add to playlist"), systemImage: "text.badge.plus") }
            }
            Button { player.toggleFavorite(track) } label: {
                Label(L10n.text("Favorites"), systemImage: track.favorite == true ? "star.slash" : "star")
            }
            if !player.isTemporary(track.id) {
                Button { edit = track } label: { Label(L10n.text("Edit song"), systemImage: "pencil") }
            }
        }
        Divider()
        Button { withAnimation(motion) { tab = 0 } } label: { Label(L10n.text("Music library"), systemImage: "music.note.list") }
        Button { withAnimation(motion) { tab = 2 } } label: { Label(L10n.text("Settings"), systemImage: "gearshape") }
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

    @ViewBuilder private func queueActions(_ song: SavedTrack) -> some View {
        TrackCrossfadeAction(player: player, track: song, selection: $fadeTrack)
        if !player.isTemporary(song.id) {
            Button(L10n.text("Offline play next")) { player.playNext(song.id) }
        }
        Button(L10n.text("Remove"), role: .destructive) { player.removeUpcoming(song.id) }
    }

    private func queueRow(_ song: SavedTrack) -> some View {
        HStack(spacing: 6) {
            Button { player.select(song.id) } label: {
                MusicRowLabel(track: song, current: false, wavePick: player.isWavePick(song.id))
            }.buttonStyle(.plain)
            Menu { queueActions(song) } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.borderless).accessibilityLabel(song.displayTitle)
        }
        .swipeActions {
            Button(L10n.text("Remove"), role: .destructive) { player.removeUpcoming(song.id) }
        }
        .contextMenu { queueActions(song) }
        .listRowBackground(Color.clear)
    }

    private var upcoming: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L10n.text("Next")).font(.headline)
                Spacer()
                Button { player.cycleShuffle() } label: {
                    Image(systemName: "shuffle")
                        .shuffleSparkles(player.smartShuffle)
                        .musicSymbolResponse(player.queue.shuffleMode, reduced: reduced)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                        .background(.white.opacity(player.queue.shuffle ? 0.28 : 0), in: Circle())
                }.shuffleAccessibility(player.queue.shuffleMode)
                    .disabled(player.archiveRecording != nil)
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
            let songs = player.queue.upcoming.compactMap { indexedLibrary[$0] ?? player.track($0) }
            let ids = songs.map(\.id)
            List {
                ForEach(songs, id: \.id) { song in
                    queueRow(song)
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
            let x = cell > 0 ? min(max(reduced ? origin : (travel ?? origin), cell * 0.5), cell * 2.5) : 0
            let followingFinger = !reduced && travel != nil
            let preview = followingFinger ? index(at: x, width: cell) : selected
            ZStack {
                // One native glass surface behind all tabs. A second glass
                // lens inside the same container samples and blurs its own
                // labels. Only the selection tint travels above the surface.
                Capsule().fill(.white.opacity(reduceTransparency ? 0.23 : followingFinger ? 0.20 : 0.13))
                    .frame(width: max(1, cell - 5), height: 48)
                    .scaleEffect(followingFinger ? 1.04 : 1)
                    .animation(reduced ? nil : MusicMotion.control, value: followingFinger)
                    .offset(x: x - geo.size.width * 0.5)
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
                    value = origin + drag.translation.width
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
    let wavePick: Bool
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
                HStack(spacing: 5) {
                    Text(L10n.artist(track)).font(.subheadline).foregroundStyle(.secondary)
                    if wavePick { WavePickBadge() }
                }
            }.lineLimit(1).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if track.favorite == true { Image(systemName: "star.fill").font(.caption).foregroundStyle(MusicAppearance.tint) }
        }.contentShape(Rectangle())
    }
}

private struct MiniTrackButton<Artwork: View, Name: View>: View {
    let clock: OfflinePlaybackClock
    let duration: Double
    let expanded: Bool
    let artwork: Artwork
    let name: Name
    let open: () -> Void
    @AppStorage(MusicAppearance.miniProgressKey) private var showProgress = false
    @State private var elapsed: Double?

    private var fraction: Double {
        let time = elapsed ?? clock.time
        return duration > 0 && duration.isFinite && time.isFinite ? min(1, max(0, time / duration)) : 0
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                artwork
                VStack(alignment: .leading, spacing: 5) {
                    name
                    if showProgress {
                        if expanded {
                            Color.clear.frame(height: 2)
                        } else {
                            Rectangle().fill(.white.opacity(0.17))
                                .overlay {
                                    Rectangle().fill(.white.opacity(0.76))
                                        .scaleEffect(x: CGFloat(fraction), y: 1, anchor: .leading)
                                }
                                .frame(height: 2).clipShape(Capsule())
                                .allowsHitTesting(false).accessibilityHidden(true)
                                .onReceive(clock.$time) { elapsed = $0 }
                                .transition(.identity)
                        }
                    }
                }
            }.frame(maxWidth: .infinity, minHeight: 50, alignment: .leading).contentShape(Rectangle())
        }
        .accessibilityValue(showProgress ? Text(fraction, format: .percent.precision(.fractionLength(0))) : Text(verbatim: ""))
    }
}

private struct PlayerMaterial: ViewModifier {
    let glass: Bool
    @Environment(\.accessibilityReduceTransparency) private var solid
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26, *), glass {
            if solid {
                content.background(Color(uiColor: .secondarySystemBackground), in: Capsule())
            } else {
                content.glassEffect(.regular, in: Capsule())
            }
        } else { content }
    }
}

struct MiniSurface: ViewModifier {
    let glass: Bool
    var flat = false
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26, *), glass {
            content.modifier(PlayerMaterial(glass: true))
        } else if flat { content }
        else { content.background(.regularMaterial).overlay(alignment: .top) { Divider() } }
    }
}

// UIControl keeps the original touch (including an indirect pointer) until
// release or cancellation, even when it leaves the 44 pt hit area. The rail
// itself never moves or resizes while the value is being edited.
private struct MusicRailInput: UIViewRepresentable {
    let fraction: Double
    var canPull = false
    var preview: (Double?) -> Void
    var commit: (Double) -> Void
    var reveal: (Bool) -> Void = { _ in }

    func makeUIView(context: Context) -> Track {
        let view = Track()
        view.isAccessibilityElement = false
        view.isMultipleTouchEnabled = false
        return view
    }

    func updateUIView(_ view: Track, context: Context) { view.input = self }

    final class Track: UIControl {
        var input: MusicRailInput?
        private enum Axis { case pending, horizontal, vertical }
        private var axis = Axis.pending
        private var origin: CGPoint?
        private var grabOffset: CGFloat = 0
        private var width: CGFloat = 0
        private var permitsPull = false

        override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
            guard origin == nil, let input, bounds.width > 0 else { return false }
            let point = touch.location(in: self)
            origin = point
            width = bounds.width
            let dx = point.x - CGFloat(input.fraction) * width
            grabOffset = abs(dx) <= 10 ? dx : 0
            axis = .pending
            permitsPull = input.canPull
            input.preview(value(at: point.x))
            return true
        }

        private func value(at x: CGFloat) -> Double {
            if x <= 0 { return 0 }
            if x >= width { return 1 }
            return OfflineSeekGeometry.fraction(x - grabOffset, pad: 0, width: width)
        }

        private func updateDirection(_ point: CGPoint, from start: CGPoint) {
            guard axis == .pending else { return }
            let dx = abs(point.x - start.x), dy = abs(point.y - start.y)
            if max(dx, dy) >= 6 {
                axis = permitsPull && dy > dx * 1.4 ? .vertical : .horizontal
            }
        }

        override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
            guard let origin else { return false }
            guard width == bounds.width else { cancelTracking(with: event); return false }
            let point = touch.location(in: self)
            updateDirection(point, from: origin)
            input?.preview(axis == .vertical ? nil : value(at: point.x))
            return true
        }

        override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
            guard let origin else { return }
            defer { reset() }
            guard let touch, width == bounds.width else { return }
            let point = touch.location(in: self)
            updateDirection(point, from: origin)
            switch axis {
            case .vertical:
                if let target = OfflineSeekGeometry.expandedAfterVerticalPull(point.y - origin.y) {
                    input?.reveal(target)
                }
            case .horizontal: input?.commit(value(at: point.x))
            case .pending: input?.commit(OfflineSeekGeometry.fraction(point.x, pad: 0, width: width))
            }
        }

        override func cancelTracking(with event: UIEvent?) { reset() }
        private func reset() {
            guard origin != nil else { return }
            origin = nil
            input?.preview(nil)
        }
    }
}

private struct MusicTimeline: View {
    let clock: OfflinePlaybackClock
    let duration: Double
    let peaks: [CGFloat]
    let seek: (Double) -> Void
    @State private var draft: Double?
    @State private var waveform = false
    @State private var tick: Double?
    @State private var interpolate = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var expanded: Bool { waveform && !peaks.isEmpty }
    private var length: Double { duration.isFinite ? max(0, duration) : 0 }
    private func bounded(_ value: Double) -> Double { value.isFinite ? min(length, max(0, value)) : 0 }
    private func stamp(_ value: Double) -> String {
        let seconds = Int(value.isFinite ? min(8640000, max(0, value)) : 0)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func reveal(_ target: Bool) {
        guard !peaks.isEmpty else { return }
        withAnimation(reduced ? nil : MusicMotion.control) { waveform = target }
    }

    var body: some View {
        let position = bounded(draft.map { $0 * length } ?? tick ?? clock.time)
        let progress = length > 0 ? position / length : 0
        VStack(spacing: -5) {
            ZStack {
                if expanded {
                    OfflineSeekGraphic(peaks: peaks, centered: false, tint: .white.opacity(0.9),
                        idleInk: .white, progress: CGFloat(progress), morph: 1, liveWave: false,
                        compactWaveStyle: true, musicStyle: true, scrubbing: draft != nil)
                        .frame(height: 32)
                } else {
                    ApplePlayerSliderRail(progress: progress, active: draft != nil,
                                          interpolate: interpolate && draft == nil && !reduced)
                }
            }
            .frame(height: 44)
            .overlay {
                MusicRailInput(fraction: progress, canPull: !peaks.isEmpty,
                    preview: { next in
                        interpolate = false
                        draft = next
                        if next == nil { tick = clock.time }
                    }, commit: { seek($0 * length) }, reveal: reveal)
                    .allowsHitTesting(length > 0)
            }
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
            .accessibilityAction(named: Text(L10n.text("Wave"))) { reveal(!expanded) }
            HStack {
                Text(verbatim: stamp(position))
                Spacer()
                Text(verbatim: "−" + stamp(length - position))
            }.font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(draft == nil ? 0.62 : 1))
                .animation(reduced ? nil : .easeInOut(duration: 0.16), value: draft != nil)
                .allowsHitTesting(false)
        }
        .onReceive(clock.$time) { next in
            guard draft == nil, next != tick else { return }
            let delta = next - (tick ?? next)
            interpolate = delta > 0 && delta < 0.22
            tick = next
        }
    }
}

// Animate the painted capsule within a fixed hit box. Flattening a larger
// capsule vertically makes its ends oval and the playhead look offset.
private struct MusicRailMask: Shape {
    var thickness: CGFloat
    var animatableData: CGFloat {
        get { thickness }
        set { thickness = newValue }
    }

    func path(in rect: CGRect) -> Path {
        Capsule().path(in: rect.insetBy(dx: 0, dy: max(0, (rect.height - thickness) / 2)))
    }
}

private struct ApplePlayerSliderRail: View {
    let progress: Double
    let active: Bool
    var interpolate = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        Rectangle().fill(.white.opacity(active ? 0.32 : 0.22))
            .overlay {
                Rectangle().fill(.white.opacity(active ? 1 : 0.68))
                    .scaleEffect(x: CGFloat(progress), y: 1, anchor: .leading)
                    .animation(interpolate ? .linear(duration: 0.10) : nil, value: progress)
            }
            .frame(height: 12)
            .clipShape(MusicRailMask(thickness: active ? 12 : 7))
            .animation(reduced ? nil : .spring(response: 0.28, dampingFraction: 0.96), value: active)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct MusicBar: View {
    let apply: (Double) -> Void
    @AppStorage("MT.volume") private var value = 1.0
    @State private var draft: Double?

    private var level: Double { draft ?? min(1, max(0, value.isFinite ? value : 0)) }

    var body: some View {
        ApplePlayerSliderRail(progress: level, active: draft != nil)
            .frame(height: 44)
            .overlay {
                MusicRailInput(fraction: level, preview: { next in
                    // Audition locally, persist once. Cancellation restores
                    // the committed gain without writing to UserDefaults.
                    draft = next
                    apply(next ?? value)
                }, commit: { value = $0 })
            }
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("apple-player-volume")
            .accessibilityValue(Text(level, format: .percent.precision(.fractionLength(0))))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: value = min(1, level + 0.05)
                case .decrement: value = max(0, level - 0.05)
                @unknown default: break
                }
            }
            .onDisappear { if draft != nil { draft = nil; apply(value) } }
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
    var artworkRadius: CGFloat? = nil
    let action: () -> Void

    final class Control: UIButton {
        var invoke: () -> Void = {}
        var artworkRadius: CGFloat? {
            didSet { if oldValue != artworkRadius { setNeedsLayout() } }
        }
        @objc func activate() { invoke() }

        override var isHighlighted: Bool {
            didSet {
                guard oldValue != isHighlighted else { return }
                let color = isHighlighted ? UIColor.white.withAlphaComponent(artworkRadius == nil ? 0.12 : 0.24) : .clear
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
            layer.cornerCurve = artworkRadius == nil ? .circular : .continuous
            layer.cornerRadius = artworkRadius ?? (min(bounds.height, bounds.width) * 0.5)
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
        control.artworkRadius = artworkRadius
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

// The heading shares the sleeve's path in the middle of a pane change.
// Only the text fades while the surfaces cross. Leave the buttons in flight.
private struct HeadingFlight: AnimatableModifier {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    func body(content: Content) -> some View {
        let leavingLarge = 1 - progress / 0.30
        let enteringSmall = (progress - 0.89) / 0.11
        content.opacity(Double(max(0, min(1, max(leavingLarge, enteringSmall)))))
    }
}

// Keep position and scale in one interpolated transform, including when a
// playback-state change and collapse arrive in the same display frame.
private struct ArtworkPlacement: GeometryEffect {
    var x: CGFloat
    var y: CGFloat
    var side: CGFloat
    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { .init(.init(x, y), side) }
        set {
            x = newValue.first.first
            y = newValue.first.second
            side = newValue.second
        }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        let scale = side / max(1, size.width)
        return ProjectionTransform(CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
            tx: x - side / 2, ty: y - side / 2))
    }
}

// Resolve the radius after interpolation. Animating its reciprocal instead
// gives the cover oversized corners halfway through the opening spring.
private struct ArtworkMask: Shape {
    var side: CGFloat
    var radius: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(side, radius) }
        set { side = newValue.first; radius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        RoundedRectangle(cornerRadius: radius * rect.width / max(1, side), style: .continuous).path(in: rect)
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
            .scaleEffect(configuration.isPressed && !reduced ? 0.84 : 1)
            .animation(reduced ? nil : configuration.isPressed ? .easeOut(duration: 0.09) : MusicMotion.control,
                       value: configuration.isPressed)
    }
}

// The state changes immediately. Only the two glyphs shrink and exchange
// places, so a second tap can reverse the transition from its current frame.
private struct PlayReplacement: View, Animatable {
    var phase: CGFloat
    let size: CGFloat
    var animatableData: CGFloat {
        get { phase }
        set { phase = newValue }
    }

    var body: some View {
        let pause = Double(min(1, max(0, (phase - 0.38) / 0.24)))
        let strength = abs(phase * 2 - 1)
        ZStack {
            Image(systemName: "play.fill").opacity(1 - pause)
            Image(systemName: "pause.fill").opacity(pause)
        }
        .font(.system(size: size * 0.88, weight: .semibold))
        .frame(width: size, height: size)
        .scaleEffect(0.30 + 0.70 * strength)
        .opacity(0.68 + 0.32 * Double(strength))
    }
}

struct MusicPlaySymbol: View {
    let playing: Bool
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        PlayReplacement(phase: playing ? 1 : 0, size: size)
            .animation(reduced ? nil : .timingCurve(0.17, 0.12, 0.22, 1, duration: 0.34), value: playing)
            .accessibilityHidden(true)
    }
}

// Each integer is the same two-wedge resting pose. The outgoing wedge
// recedes as its neighbour slides across and a new one grows behind it.
private struct SkipFlight: View, Animatable {
    var phase: CGFloat
    let size: CGFloat
    var animatableData: CGFloat {
        get { phase }
        set { phase = newValue }
    }
    private var step: CGFloat { size * 0.62 }

    private func ease(_ start: CGFloat, _ end: CGFloat) -> CGFloat {
        let t = min(1, max(0, (phase - floor(phase) - start) / (end - start)))
        return t * t * (3 - 2 * t)
    }

    private func wedge(_ x: CGFloat, _ amount: CGFloat) -> some View {
        Image(systemName: "play.fill").resizable().fontWeight(.semibold)
            .frame(width: step * 1.04, height: size * 0.72)
            .scaleEffect(amount).opacity(Double(amount))
            .offset(x: x * step)
    }

    var body: some View {
        let outgoing = ease(0, 0.65)
        let incoming = ease(0.31, 1)
        ZStack {
            wedge(0.5 + 0.32 * outgoing, 1 - outgoing)
            wedge(-0.82 + 0.32 * incoming, incoming)
            wedge(ease(0.17, 0.81) - 0.5, 1)
        }
        .frame(width: size * 1.48, height: size)
    }
}

struct MusicSkipSymbol: View {
    let forward: Bool
    let size: CGFloat
    let count: Int
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        SkipFlight(phase: reduced ? 0 : CGFloat(count), size: size)
            .scaleEffect(x: forward ? 1 : -1, y: 1)
            .animation(reduced ? nil : .linear(duration: 0.29), value: count)
            .accessibilityHidden(true)
    }
}

extension View {
    @ViewBuilder func musicSymbolResponse<Value: Equatable>(_ value: Value, reduced: Bool) -> some View {
        if #available(iOS 17, *), !reduced {
            symbolEffect(.bounce, value: value)
        } else { self }
    }
}
