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
    @State private var committed = false
    @State private var fraction: CGFloat = 0
    @State private var hold: Task<Void, Never>?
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
                    if hypot(value.translation.width, value.translation.height) > 32 {
                        cancelHold()
                        pressStarted = true
                    } else if !pressStarted { beginHold() }
                }
                .onEnded { _ in resetGesture() })
            .onChange(of: tracking) { if !$0 { resetGesture() } }
            .onChange(of: enabled) { if !$0 { cancelHold() } }
            .onChange(of: scenePhase) { if $0 != .active { cancelHold() } }
            .onDisappear { resetGesture() }
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(L10n.text("Offline hold title"))
            .accessibilityAction { if enabled { open() } }
    }

    private func beginHold() {
        guard enabled, scenePhase == .active else { return }
        pressStarted = true
        committed = false
        if !reduced { withAnimation(.linear(duration: 0.65)) { fraction = 1 } }
        hold = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard !Task.isCancelled, enabled else { return }
            fraction = 1
            try? await Task.sleep(nanoseconds: 17_000_000)
            guard !Task.isCancelled, enabled, !committed else { return }
            committed = true
            if GamePreferences.vibration > 0 { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            open()
        }
    }

    private func cancelHold() {
        hold?.cancel()
        hold = nil
        withAnimation(reduced ? nil : .easeOut(duration: 0.18)) { fraction = 0 }
    }

    private func resetGesture() {
        cancelHold()
        pressStarted = false
        committed = false
    }
}

struct OfflineSkipIcon: View {
    let forward: Bool
    let trigger: Int
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var triangle: CGFloat = 0
    @State private var bar: CGFloat = 0
    @State private var opacity: Double = 1

    var body: some View {
        ZStack {
            OfflineGlyph("vinyl.skip.triangle", size: 31)
                .offset(x: triangle).opacity(opacity)
            OfflineGlyph("vinyl.skip.bar", size: 31).offset(x: bar)
        }.scaleEffect(x: forward ? 1 : -1, y: 1)
            .frame(width: 36, height: 36)
            .clipped()
            .task(id: trigger) {
                guard trigger > 0, !reduced else { return }
                triangle = 0; bar = 0; opacity = 1
                withAnimation(.easeIn(duration: 0.09)) { triangle = 10; opacity = 0 }
                try? await Task.sleep(nanoseconds: 55_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.10)) { bar = 6 }
                try? await Task.sleep(nanoseconds: 45_000_000)
                guard !Task.isCancelled else { return }
                triangle = -8
                withAnimation(.spring(response: 0.23, dampingFraction: 0.76)) { triangle = 0; opacity = 1; bar = 0 }
            }
    }
}

struct OfflineArrowIcon: View {
    let shuffle: Bool
    let trigger: Int
    let accent: Color
    var active = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var first: CGFloat = 1
    @State private var second: CGFloat = 1
    var body: some View {
        ZStack {
            OfflineArrowShape(shuffle: shuffle, second: false)
                .stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)).scaleEffect(first)
            OfflineArrowShape(shuffle: shuffle, second: true)
                .stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)).scaleEffect(second)
        }.frame(width: 29, height: 29)
            .task(id: trigger) {
                guard trigger > 0, !reduced else { return }
                withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.16)) { first = active ? 1.2 : 0.85 }
                try? await Task.sleep(nanoseconds: 70_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.16)) { second = active ? 1.2 : 0.85 }
                try? await Task.sleep(nanoseconds: 140_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.22)) { first = 1; second = 1 }
            }
    }
}

struct OfflineHeart: View {
    let liked: Bool
    let accent: Color
    var action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var phase: CGFloat = 1
    @State private var scale: CGFloat = 1
    var body: some View {
        Button {
            let adding = !liked
            action()
            guard !reduced else { return }
            if adding {
                phase = 0; scale = 1.35
                withAnimation(.easeOut(duration: 0.58)) { phase = 1 }
                withAnimation(.spring(response: 0.31, dampingFraction: 0.55)) { scale = 1 }
            }
            if GamePreferences.vibration > 0 { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        } label: {
            ZStack {
                OfflineGlyph(liked ? "heart.fill" : "heart", size: 26)
                    .foregroundStyle(liked ? accent : .white).scaleEffect(scale)
                OfflineHeartParticles(phase: phase, accent: accent).frame(width: 100, height: 100).allowsHitTesting(false)
            }.frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
         .accessibilityLabel(L10n.text(liked ? "Remove from favorites" : "Add to favorites"))
    }
}
private struct OfflineHeartParticles: View, Animatable {
    var phase: CGFloat
    let accent: Color
    var animatableData: CGFloat { get { phase } set { phase = newValue } }
    var body: some View {
        Canvas { context, size in
            guard phase < 1 else { return }
            for index in 0..<2 {
                let fraction = max(0, min(1, phase * 1.15 - CGFloat(index) * 0.17))
                let radius = 12 + fraction * 27
                let ring = CGRect(x: size.width / 2 - radius, y: size.height / 2 - radius, width: radius * 2, height: radius * 2)
                context.stroke(Path(ellipseIn: ring), with: .color(accent.opacity(Double((1 - fraction) * 0.65))), lineWidth: 1)
            }
            for i in 0..<20 {
                let a = Double(i) * .pi / 10
                let radius = (25 + CGFloat(i % 4) * 8) * phase
                let x = size.width / 2 + CGFloat(cos(a)) * radius
                let y = size.height / 2 + CGFloat(sin(a)) * radius
                let side = CGFloat(i % 3 == 0 ? 5 : 3) * (1 - phase * 0.8)
                var path = Path()
                path.move(to: CGPoint(x: x, y: y - side))
                path.addLine(to: CGPoint(x: x + side, y: y))
                path.addLine(to: CGPoint(x: x, y: y + side))
                path.addLine(to: CGPoint(x: x - side, y: y)); path.closeSubpath()
                context.fill(path, with: .color((i % 4 == 0 ? Color.white : accent).opacity(Double(1 - phase))))
            }
        }
    }
}


/// Stable square cover with a native crossfade on track identity changes.
struct OfflineChangingArtwork: View {
    let track: SavedTrack?
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var shown: SavedTrack?
    @State private var initialized = false
    var body: some View {
        let presented = initialized ? shown : track
        ZStack {
            if let presented = presented {
                SongArtwork(track: presented, size: size, cornerRadius: 0, compactScrolling: true, offlineIcon: true)
                    .id(presented.id)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            } else {
                Rectangle().fill(SpectrumStyle.surface)
                OfflineGlyph("music.note", size: 17)
            }
        }.frame(width: size, height: size)
            .accessibilityHidden(true)
            .task(id: track?.id) {
                if !initialized { shown = track; initialized = true; return }
                if let track = track, let url = SongLibrary.displayCoverURL(track), CoverCache.shared.cached(url) == nil {
                    let worker = Task.detached(priority: .utility) { CoverCache.shared.image(url) }
                    _ = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
                }
                guard !Task.isCancelled else { return }
                withAnimation(reduced ? nil : .easeInOut(duration: 0.34)) { shown = track }
            }
    }
}

/// The rotating layer is isolated from the cover, static grooves and the
/// playback clock. TimelineView stops ticking when hidden or paused.
struct OfflineCoverEvent: Equatable {
    enum Kind: Equatable { case none, tap, play, pause, like, unlike, shuffle, repeatMode, seek, wave, theme, queue }
    var kind: Kind = .none
    var serial = 0
}

struct OfflineVinylArtwork: View {
    let track: SavedTrack
    let size: CGFloat
    let accent: Color
    let opened: Bool
    let spinning: Bool
    var event = OfflineCoverEvent()
    var remoteArtwork: URL? = nil
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var tapCount = 0
    @State private var lastTap = 0
    @State private var scale: CGFloat = 1
    @State private var shift: CGSize = .zero
    @State private var ringOpacity = 0.0
    @State private var ringScale: CGFloat = 1
    @State private var shinePosition: CGFloat = -1.4
    @State private var shineOpacity = 0.0
    private var motion: Animation? { reduced ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.62) }

    var body: some View {
        ZStack {
            OfflineVinylDisc(accent: accent, spinning: spinning && opened && !reduced)
                .frame(width: size * 0.87, height: size * 0.87)
                .offset(x: opened ? size * 0.27 : 0)
                .accessibilityHidden(true)
            Group {
                if let remoteArtwork { ArchiveRemoteArtwork(url: remoteArtwork, size: size) }
                else { SongArtwork(track: track, size: size, cornerRadius: 0, compactScrolling: true, offlineIcon: true) }
            }
                .overlay {
                    LinearGradient(colors: [.clear, .white.opacity(0.18), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: size * 0.45).rotationEffect(.degrees(18))
                        .offset(x: size * shinePosition).opacity(shineOpacity)
                        .frame(width: size, height: size).clipped()
                        .allowsHitTesting(false)
                }
                .overlay { Rectangle().strokeBorder(.white.opacity(0.20), lineWidth: 1) }
                .overlay { Rectangle().strokeBorder(accent, lineWidth: 1.5).scaleEffect(ringScale).opacity(ringOpacity).allowsHitTesting(false) }
                .scaleEffect(scale).offset(shift)
                .offset(x: opened ? -size * 0.18 : 0)
                .shadow(color: .black.opacity(0.40), radius: 7, y: 8)
                .onTapGesture { if !reduced { tapCount += 1 } }
        }.frame(width: size, height: size)
            .animation(motion, value: opened)
            .task(id: "\(event.serial)-\(tapCount)-\(event.kind)") {
                let kind = tapCount != lastTap ? OfflineCoverEvent.Kind.tap : event.kind
                lastTap = tapCount
                await react(kind)
            }
    }

    @MainActor private func react(_ kind: OfflineCoverEvent.Kind) async {
        guard !reduced, kind != .none else {
            scale = 1; shift = .zero; ringOpacity = 0; shineOpacity = 0; return
        }
        if kind != .tap && kind != .theme { shineOpacity = 0 }
        let highlight = kind == .like || kind == .repeatMode || kind == .theme
        let glint = kind == .tap || kind == .theme
        withAnimation(.easeOut(duration: 0.12)) {
            scale = kind == .like ? 0.976 : (kind == .play ? 0.985 : 0.99)
            shift = kind == .shuffle ? CGSize(width: -4, height: 0) : (kind == .wave ? CGSize(width: 0, height: -3) : .zero)
            if highlight { ringOpacity = 0.86; ringScale = 1 }
        }
        if glint {
            shinePosition = -1.4; shineOpacity = 1
            withAnimation(.easeOut(duration: 0.56)) { shinePosition = 1.4 }
        }
        try? await Task.sleep(nanoseconds: 120_000_000)
        guard !Task.isCancelled else { return }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.74)) {
            scale = kind == .like ? 1.026 : 1
            shift = .zero
        }
        withAnimation(.easeOut(duration: 0.40)) { ringOpacity = 0; ringScale = 1.045 }
        try? await Task.sleep(nanoseconds: 180_000_000)
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.22)) { scale = 1 }
        try? await Task.sleep(nanoseconds: 280_000_000)
        guard !Task.isCancelled else { return }
        shineOpacity = 0
    }
}

private struct OfflineVinylDisc: View {
    let accent: Color
    let spinning: Bool
    var body: some View {
        ZStack {
            Circle().fill(Color(red: 0.045, green: 0.05, blue: 0.065))
            Canvas { context, bounds in
                let diameter = min(bounds.width, bounds.height)
                for i in 0..<18 {
                    let radius = diameter * (0.20 + CGFloat(i) * 0.016)
                    let rect = CGRect(x: bounds.width / 2 - radius, y: bounds.height / 2 - radius, width: radius * 2, height: radius * 2)
                    context.stroke(Path(ellipseIn: rect), with: .color(.white.opacity(i % 3 == 0 ? 0.12 : 0.055)), lineWidth: 0.7)
                }
            }
            GeometryReader { geo in
                let d = min(geo.size.width, geo.size.height) * 0.35
                ZStack {
                    Circle().fill(accent).animation(.easeInOut(duration: 0.60), value: accent)
                    Circle().strokeBorder(.black.opacity(0.28), lineWidth: 1).padding(5)
                    OfflineVinylRotor(spinning: spinning)
                    Circle().fill(Color.black).frame(width: d * 0.075, height: d * 0.075)
                }.frame(width: d, height: d).position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
            Circle().fill(AngularGradient(colors: [.clear, .white.opacity(0.16), .clear, .clear, .white.opacity(0.09), .clear], center: .center))
            Circle().strokeBorder(.white.opacity(0.10), lineWidth: 1)
        }
    }
}

/// Core Animation owns the rotation. No per-frame SwiftUI state or clock.
private struct OfflineVinylRotor: UIViewRepresentable {
    let spinning: Bool
    func makeUIView(context: Context) -> RotorView { RotorView(frame: .zero) }
    func updateUIView(_ uiView: RotorView, context: Context) { uiView.setSpinning(spinning) }
    static func dismantleUIView(_ uiView: RotorView, coordinator: ()) { uiView.setSpinning(false, immediate: true) }

    final class RotorView: UIView {
        private let marker = CALayer()
        private let top = CATextLayer()
        private let bottom = CATextLayer()
        private var running = false
        private var targetAngle: Double = 0
        private var generation = 0
        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
            layer.addSublayer(marker)
            for (layer, value) in [(top, "SPECTRUM"), (bottom, "33⅓ RPM")] {
                layer.string = value
                layer.font = UIFont.monospacedSystemFont(ofSize: 7, weight: .heavy)
                layer.fontSize = 7
                layer.foregroundColor = UIColor.black.withAlphaComponent(0.62).cgColor
                layer.alignmentMode = .center
                layer.contentsScale = max(1, UITraitCollection.current.displayScale)
                marker.addSublayer(layer)
            }
        }
        required init?(coder: NSCoder) { return nil }
        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            marker.bounds = bounds
            marker.position = CGPoint(x: bounds.midX, y: bounds.midY)
            top.frame = CGRect(x: 0, y: bounds.height * 0.20, width: bounds.width, height: 10)
            bottom.frame = CGRect(x: 0, y: bounds.height * 0.67, width: bounds.width, height: 10)
            CATransaction.commit()
        }
        func setSpinning(_ value: Bool, immediate: Bool = false) {
            guard running != value || immediate else { return }
            generation += 1
            let token = generation
            let angle = ((marker.presentation()?.value(forKeyPath: "transform.rotation.z") as? NSNumber)?.doubleValue ?? targetAngle).truncatingRemainder(dividingBy: 2 * .pi)
            marker.removeAllAnimations()
            running = value
            if immediate {
                targetAngle = angle
                marker.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(angle)))
                return
            }
            let delta = value ? 0.44 : 0.55
            let destination = angle + delta
            targetAngle = destination
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            marker.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(destination)))
            let ramp = CABasicAnimation(keyPath: "transform.rotation.z")
            ramp.fromValue = angle; ramp.toValue = destination
            ramp.duration = value ? 0.25 : 0.32
            ramp.timingFunction = CAMediaTimingFunction(name: value ? .easeIn : .easeOut)
            if value {
                CATransaction.setCompletionBlock { [weak self] in
                    guard let self = self, self.running, self.generation == token else { return }
                    let loop = CABasicAnimation(keyPath: "transform.rotation.z")
                    loop.fromValue = destination; loop.toValue = destination + 2 * Double.pi
                    loop.duration = 1.8; loop.repeatCount = .infinity
                    loop.timingFunction = CAMediaTimingFunction(name: .linear)
                    self.marker.add(loop, forKey: "offline.spin")
                }
            }
            marker.add(ramp, forKey: "offline.ramp")
            CATransaction.commit()
        }
    }
}

/// Small artwork uses the same playback state without an extra rotating clock.
struct OfflineVinylThumbnail: View {
    let track: SavedTrack
    let size: CGFloat
    let accent: Color
    let opened: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        ZStack {
            ZStack {
                Circle().fill(Color.black)
                Circle().strokeBorder(.white.opacity(0.17), lineWidth: 1)
                Circle().fill(accent).frame(width: size * 0.23, height: size * 0.23)
            }.frame(width: size * 0.88, height: size * 0.88)
                .offset(x: opened ? size * 0.27 : 0)
            OfflineChangingArtwork(track: track, size: size).offset(x: opened ? -size * 0.12 : 0)
        }.frame(width: size + 16, height: size)
            .animation(reduced ? nil : .easeInOut(duration: 0.35), value: opened)
            .animation(reduced ? nil : .easeInOut(duration: 0.45), value: accent)
    }
}

struct OfflineArtworkPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed && !reduced ? 0.97 : 1, anchor: .leading)
            .animation(reduced ? nil : .easeOut(duration: 0.20), value: configuration.isPressed)
    }
}
