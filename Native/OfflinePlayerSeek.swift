import SwiftUI

struct OfflinePlayerSeek: View {
    @ObservedObject var clock: OfflinePlaybackClock
    let duration: Double
    let peaks: [CGFloat]
    let accent: Color
    var seek: (Double) -> Void
    @Binding var expanded: Bool
    var codec: String? = nil
    var vinyl = false
    var expectsSamples = false
    @State private var preview: Double?

    private var time: Double { preview ?? clock.time }
    private var canSeek: Bool { duration.isFinite && duration > 0 }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if let codec, !codec.isEmpty { OfflineCodecBadge(codec: codec, tint: accent) }
                Spacer()
                (Text(Self.format(time)).foregroundColor(accent) + Text(" / " + Self.format(duration)))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .monospacedDigit().foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }.frame(height: 24)
            OfflineSeekRail(elapsed: clock.time, duration: duration, peaks: peaks,
                            accent: accent, centered: vinyl, expectsSamples: expectsSamples,
                            expanded: $expanded, seek: seek, previewChanged: { preview = $0 })
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text("Offline seek"))
        .accessibilityValue(Self.format(time))
        .accessibilityAdjustableAction { direction in
            guard canSeek else { return }
            seek(min(duration, max(0, clock.time + (direction == .increment ? 5 : -5))))
        }
        .accessibilityAction(named: Text(L10n.text("Offline waveform"))) { expanded.toggle() }
    }

    static func format(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "00:00" }
        let n = Int(min(max(0, seconds), Double(Int32.max)))
        return String(format: "%02d:%02d", n / 60, n % 60)
    }
}

/// The same touch surface used by both the offline player and Wave. Attach
/// recognition to the full rectangular rail, not to an overlay beneath a ScrollView.
struct OfflineSeekRail: View {
    let elapsed: Double, duration: Double
    let peaks: [CGFloat]
    let accent: Color
    let centered: Bool, expectsSamples: Bool
    var idleInk: Color = .white
    var closedHeight: CGFloat = 40
    var openHeight: CGFloat = 64
    var liveWave = false
    var compactWaveStyle = false
    var musicStyle = false
    @Binding var expanded: Bool
    let seek: (Double) -> Void
    let previewChanged: (Double?) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @GestureState private var touching = false
    @State private var drag: SeekAxis?
    @State private var preview: Double?
    @State private var interactiveMorph: CGFloat?

    private enum SeekAxis {
        case vertical
        case horizontal(pad: CGFloat, width: CGFloat)
    }

    private var waveformVisible: Bool { expanded && (expectsSamples || !peaks.isEmpty) }
    private var canSeek: Bool { duration.isFinite && duration > 0 }
    private var progress: CGFloat {
        let t = preview ?? elapsed
        return canSeek && t.isFinite ? CGFloat(min(1, max(0, t / duration))) : 0
    }
    private var motion: Animation? { reduced ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.32) }

    var body: some View {
        GeometryReader { geo in
            let pad: CGFloat = musicStyle || (waveformVisible && (!peaks.isEmpty || compactWaveStyle)) ? 0 : OfflineSeekGeometry.railPadding
            let width = max(1, geo.size.width - pad * 2)
            OfflineSeekGraphic(peaks: peaks, centered: centered, tint: accent, idleInk: idleInk,
                               progress: progress, morph: interactiveMorph ?? (waveformVisible ? 1 : 0), liveWave: liveWave,
                               compactWaveStyle: compactWaveStyle, musicStyle: musicStyle, scrubbing: preview != nil)
                .animation(motion, value: waveformVisible)
                .animation(reduced ? nil : OfflineAccentMotion.transition, value: accent)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .highPriorityGesture(
                    DragGesture(minimumDistance: 7, coordinateSpace: .local)
                        .updating($touching) { _, active, _ in active = true }
                        .onChanged { value in
                            if drag == nil {
                                drag = abs(value.translation.height) > abs(value.translation.width)
                                    ? .vertical : .horizontal(pad: pad, width: width)
                            }
                            if case .vertical = drag, compactWaveStyle, !reduced {
                                let change = -value.translation.height / 39
                                interactiveMorph = min(1, max(0, (waveformVisible ? 1 : 0) + change))
                            }
                            if case .horizontal(let p, let w) = drag, canSeek {
                                let t = duration * OfflineSeekGeometry.fraction(value.location.x, pad: p, width: w)
                                preview = t
                                previewChanged(t)
                            }
                        }
                        .onEnded { value in
                            defer { reset() }
                            // If GestureState reset first on this OS, a completed
                            // drag still has an end translation. Cancellation does not.
                            let resolved = drag ?? (abs(value.translation.height) > abs(value.translation.width)
                                ? SeekAxis.vertical : .horizontal(pad: pad, width: width))
                            switch resolved {
                            case .vertical:
                                if let target = OfflineSeekGeometry.expandedAfterVerticalPull(value.translation.height) {
                                    withAnimation(motion) { expanded = target }
                                }
                            case .horizontal(let p, let w):
                                if canSeek { seek(duration * OfflineSeekGeometry.fraction(value.location.x, pad: p, width: w)) }
                            }
                        })
                .gesture(SpatialTapGesture().onEnded { value in
                    if canSeek { seek(duration * OfflineSeekGeometry.fraction(value.location.x, pad: pad, width: width)) }
                })
        }
        .frame(height: waveformVisible ? openHeight : closedHeight)
        .animation(motion, value: waveformVisible)
        .onChange(of: touching) { if !$0 { reset() } }
    }

    private func reset() {
        drag = nil; preview = nil; previewChanged(nil)
        if interactiveMorph != nil { withAnimation(motion) { interactiveMorph = nil } }
    }
}

/// One geometry throughout: touching bars form the rail at zero and separate
/// into real peaks as the gesture expands it. Playback updates only this view.
private struct OfflineSeekGraphic: View, Animatable {
    let peaks: [CGFloat]
    let centered: Bool
    let idleInk: Color
    let progress: CGFloat
    let liveWave: Bool
    let compactWaveStyle: Bool
    let musicStyle: Bool
    let scrubbing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scene
    var morph: CGFloat
    var channels: OfflineAccentMotion.Channels

    init(peaks: [CGFloat], centered: Bool, tint: Color, idleInk: Color, progress: CGFloat, morph: CGFloat, liveWave: Bool, compactWaveStyle: Bool, musicStyle: Bool, scrubbing: Bool) {
        self.musicStyle = musicStyle
        self.scrubbing = scrubbing
        self.peaks = peaks
        self.centered = centered
        self.idleInk = idleInk
        self.progress = progress
        self.liveWave = liveWave
        self.compactWaveStyle = compactWaveStyle
        self.morph = morph
        channels = OfflineAccentMotion.components(tint)
    }

    var animatableData: AnimatablePair<CGFloat, OfflineAccentMotion.Channels> {
        get { AnimatablePair(morph, channels) }
        set { morph = newValue.first; channels = newValue.second }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0,
                                paused: !liveWave || reduced || scene != .active || peaks.isEmpty || morph <= 0)) { frame in
            graphic(phase: liveWave && !reduced && scene == .active ? frame.date.timeIntervalSinceReferenceDate : nil)
        }
    }

    private func graphic(phase: Double?) -> some View {
        Canvas { context, size in
            let tint = OfflineAccentMotion.color(channels)
            let available = !peaks.isEmpty
            let amount = available || compactWaveStyle ? min(1, max(0, morph)) : 0
            let pad = musicStyle ? 0 : OfflineSeekGeometry.railPadding * (1 - amount)
            let width = max(1, size.width - pad * 2)
            let x = pad + width * progress
            let midpoint = size.height / 2
            if musicStyle && (amount == 0 || !available) {
                let height: CGFloat = scrubbing ? 11 : 5
                let rail = CGRect(x: 0, y: midpoint - height / 2, width: width, height: height)
                let shape = Path(roundedRect: rail, cornerRadius: height / 2)
                context.fill(shape, with: .color(.white.opacity(0.25)))
                context.clip(to: shape)
                context.fill(Path(CGRect(x: 0, y: rail.minY, width: x, height: height)),
                             with: .color(.white.opacity(scrubbing ? 1 : 0.72)))
                return
            }
            let barCount = max(1, peaks.count)
            let step = width / CGFloat(barCount)
            let gap = min(1.4, step * 0.55) * amount
            var path = Path()
            if amount == 0 || !available {
                path.addRect(CGRect(x: pad, y: midpoint - 1.5, width: width, height: 3))
            } else {
                for (index, peak) in peaks.enumerated() {
                    let base = OfflineSeekGeometry.barYAndHeight(peak: peak, height: size.height, morph: amount, centered: centered)
                    let h: CGFloat
                    if let phase {
                        let distance = Double(index) - Double(progress) * Double(barCount - 1)
                        let pulse = 0.5 + 0.5 * sin(phase * 9)
                        let near = exp(-distance * distance / 46)
                        let bounce = 5 * near * pulse + sin(Double(index) * 0.45 - phase * 7) * (1 + near)
                        h = min(size.height, max(1, base.height + CGFloat(bounce) * amount))
                    } else { h = base.height }
                    let y = centered ? midpoint - h / 2 : base.y
                    path.addRect(CGRect(x: pad + CGFloat(index) * step, y: y, width: step - gap, height: h))
                }
            }
            context.fill(path, with: .color(idleInk.opacity(0.24)))
            var filled = context
            filled.clip(to: Path(CGRect(x: 0, y: 0, width: max(0, x), height: size.height)))
            filled.fill(path, with: .color(tint))
            if amount < 1 && !musicStyle {
                let dot = CGRect(x: x - 6, y: midpoint - 6, width: 12, height: 12)
                context.fill(Path(ellipseIn: dot), with: .color(idleInk.opacity(Double(1 - amount))))
            }
            if compactWaveStyle && !available && amount > 0 {
                // A quiet split rail indicates the open state without invented
                // peaks, a placeholder label, or a box underneath.
                let separation = 6 * amount
                let marks = Path { path in
                    for y in [midpoint - separation, midpoint + separation] {
                        path.move(to: CGPoint(x: pad, y: y))
                        path.addLine(to: CGPoint(x: pad + width, y: y))
                    }
                }
                context.stroke(marks, with: .color(tint.opacity(Double(0.55 * amount))),
                               style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
            }
            if centered && available && amount > 0 && progress > 0 {
                let cursorHeight = compactWaveStyle ? 3 + amount * 31 : size.height
                let cursor = CGRect(x: min(size.width - 1, x), y: midpoint - cursorHeight / 2, width: 1, height: cursorHeight)
                context.fill(Path(cursor), with: .color(tint.opacity(Double(amount))))
            }
        }
    }
}

private struct OfflineCodecBadge: View {
    let codec: String
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        ZStack {
            Text(codec).font(.system(size: 11, weight: .heavy, design: .monospaced))
                .foregroundStyle(SpectrumStyle.ink(tint))
                .lineLimit(1).minimumScaleFactor(0.7)
                .id(codec)
                .transition(reduced ? .identity : .asymmetric(insertion: .offset(x: -74), removal: .offset(x: 74)))
        }.frame(width: 58, height: 24)
            .background(tint).clipped()
            .animation(reduced ? nil : OfflineAccentMotion.transition, value: tint)
            .animation(reduced ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.36), value: codec)
            .accessibilityLabel(codec)
    }
}
