import SwiftUI

/// Owns the geometry and timing of the transition. The two scenes keep their
/// identity so changing mode does not recreate playback or navigation state.
@MainActor struct SpectrumModeHost<GameScene: View, MusicScene: View>: View {
    @Binding var musicMode: Bool
    @Binding var gameTab: Int
    @Binding var musicTab: Int
    var accent: Color
    var canSwitch: Bool
    var showDock: Bool
    var gameplayActive: Bool = false
    @ViewBuilder var gameScene: () -> GameScene
    @ViewBuilder var musicScene: () -> MusicScene

    @AppStorage("MT.offlinePlayer.vinylStyle") private var vinylStyle = true
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(MusicAppearance.key) private var appearance = MusicAppearance.spectrum
    private var skin: MusicAppearance { appearance.effective }
    @State private var weeklyTravel: CGFloat = 0
    @State private var mountedMusic = false
    @State private var progress: CGFloat = 0
    @State private var transitioning = false
    @State private var motion: Task<Void, Never>?

    private static var duration: Double { 0.46 }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                ZStack {
                    gameScene()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .offset(y: -geo.size.height * 0.27 * progress)
                        .opacity(!musicMode || transitioning ? 1 : 0)
                        .allowsHitTesting(!musicMode && !transitioning)
                        .accessibilityHidden(musicMode || transitioning)
                    if mountedMusic || musicMode {
                        musicScene()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(SpectrumStyle.base)
                            .offset(y: geo.size.height * (1 - progress))
                            .opacity(musicMode || transitioning ? 1 : 0)
                            .allowsHitTesting(musicMode && !transitioning)
                            .accessibilityHidden(!musicMode || transitioning)
                    }
                }
                .clipShape(Rectangle().inset(by: musicMode && skin.apple && !transitioning ? -100 : 0))
            }
            if (showDock || musicMode || transitioning) && !(musicMode && skin.apple) {
                SpectrumModePanel(
                    musicMode: musicMode, selectedTab: musicMode ? musicTab : gameTab,
                    accent: accent, canSwitchMode: canSwitch && !transitioning,
                    onSelect: { tab in
                        guard canSwitch, !transitioning else { return }
                        if musicMode { musicTab = tab } else { gameTab = tab }
                    },
                    onSwitchMode: { switchMode(to: !musicMode) }
                )
                .padding(.bottom, musicMode ? -66 * weeklyTravel : 0)
                .opacity(musicMode ? 1 - Double(weeklyTravel) : 1)
                .allowsHitTesting(weeklyTravel == 0)
                .accessibilityHidden(weeklyTravel > 0)
            }
        }
        .onPreferenceChange(WeeklyTravel.self) { weeklyTravel = $0 }
        // Gameplay owns its entire vertical viewport, including the notch and
        // home-indicator areas. Expanding only the hosted scene is too late:
        // the GeometryReader above clips to the host's layout bounds.
        .ignoresSafeArea(.container, edges: gameplayActive ? .vertical : [])
        .background {
            if musicMode || transitioning {
                (skin.apple ? Color.black : vinylStyle ? OfflinePlayerPalette.background : SpectrumStyle.base)
                    .ignoresSafeArea()
            } else if showDock {
                SpectrumStyle.base.ignoresSafeArea()
            }
        }
        .onAppear { settle(musicMode) }
        .onChange(of: musicMode) { target in
            // A saved startup preference updates the binding from the root.
            if !transitioning { settle(target) }
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active { settle(musicMode) }
        }
        .onDisappear { motion?.cancel() }
    }

    private func settle(_ target: Bool) {
        motion?.cancel()
        motion = nil
        var tx = Transaction(animation: nil)
        tx.disablesAnimations = true
        withTransaction(tx) {
            mountedMusic = mountedMusic || target
            progress = target ? 1 : 0
            transitioning = false
        }
    }

    private func switchMode(to target: Bool) {
        guard canSwitch, !transitioning else { return }
        if target { musicTab = 1 } else { gameTab = 1 }
        guard !reduced else {
            musicMode = target
            settle(target)
            return
        }
        mountedMusic = mountedMusic || target
        transitioning = true
        musicMode = target
        motion = Task { @MainActor in
            // Let SwiftUI insert the incoming scene at its offscreen position.
            await Task.yield()
            guard !Task.isCancelled else { return }
            withAnimation(.timingCurve(0.22, 0.78, 0.22, 1, duration: Self.duration)) {
                progress = target ? 1 : 0
            }
            try? await Task.sleep(nanoseconds: UInt64(Self.duration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            transitioning = false
            motion = nil
        }
    }
}
