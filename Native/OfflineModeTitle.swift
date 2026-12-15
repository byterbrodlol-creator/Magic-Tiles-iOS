import SwiftUI
import UIKit

struct OfflineModeTitle: View {
    let title: String
    let accent: Color
    let enabled: Bool
    var open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scenePhase
    @GestureState private var tracking = false
    @State private var pressStarted = false
    @State private var didFill = false
    @State private var committed = false
    @State private var fraction: CGFloat = 0
    @State private var hold: Task<Void, Never>?
    private static let holdSeconds = 0.65
    private static let maximumTravel: CGFloat = 32
    private let titleFont = Font.system(size: 32, weight: .heavy).italic()

    var body: some View {
        Text(title).font(titleFont).lineLimit(1)
            .overlay(alignment: .leading) {
                GeometryReader { geo in
                    Text(title).font(titleFont).lineLimit(1).foregroundStyle(accent)
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
                        .mask(alignment: .leading) { Rectangle().frame(width: geo.size.width * fraction) }
                }.allowsHitTesting(false).accessibilityHidden(true)
            }
            .fixedSize(horizontal: true, vertical: false)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 0)
                .updating($tracking) { _, active, _ in active = true }
                .onChanged { value in
                    if hypot(value.translation.width, value.translation.height) > Self.maximumTravel && !didFill {
                        cancelHold()
                        pressStarted = true
                    } else if !pressStarted { beginHold() }
                }
                .onEnded { _ in endTracking() })
            .onChange(of: tracking) { if !$0 { endTracking() } }
            .onChange(of: enabled) { if !$0 { resetGesture() } }
            .onChange(of: scenePhase) { if $0 != .active { resetGesture() } }
            .onDisappear { resetGesture() }
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(L10n.text("Offline hold title"))
            .accessibilityAction { if enabled && !committed { finishOpening() } }
    }

    private func beginHold() {
        guard enabled, scenePhase == .active else { return }
        pressStarted = true
        didFill = false
        committed = false
        if !reduced { withAnimation(.linear(duration: Self.holdSeconds)) { fraction = 1 } }
        hold = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(Self.holdSeconds * 1_000_000_000))
            guard !Task.isCancelled, enabled else { return }
            fraction = 1
            didFill = true
            // Let the completed mask render before presenting the player.
            try? await Task.sleep(nanoseconds: 17_000_000)
            guard !Task.isCancelled, enabled, !committed else { return }
            finishOpening()
        }
    }

    private func finishOpening() {
        committed = true
        if GamePreferences.vibration > 0 { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        open()
    }

    private func endTracking() {
        if !didFill { resetGesture() }
    }

    private func cancelHold() {
        hold?.cancel()
        hold = nil
        didFill = false
        withAnimation(reduced ? nil : .easeOut(duration: 0.18)) { fraction = 0 }
    }

    private func resetGesture() {
        cancelHold()
        pressStarted = false
        committed = false
    }
}
