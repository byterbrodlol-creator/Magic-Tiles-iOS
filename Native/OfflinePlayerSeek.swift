import SwiftUI

struct OfflinePlayerSeek: View {
    @ObservedObject var clock: OfflinePlaybackClock
    let duration: Double
    let samples: [Float]
    let accent: Color
    var seek: (Double) -> Void
    @Binding var expanded: Bool
    var codec: String? = nil
    var vinyl = false
    var expectsSamples = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var gesture: SeekAxis?
    @State private var preview: Double?
    @GestureState private var touching = false
    @State private var peaks: [CGFloat] = []

    private enum SeekAxis {
        case vertical
        case horizontal(pad: CGFloat, width: CGFloat)
    }

    private var waveformVisible: Bool { expanded && (expectsSamples || !peaks.isEmpty) }
    private var time: Double { preview ?? clock.time }
    private var canSeek: Bool { duration.isFinite && duration > 0 }
    private var progress: CGFloat { canSeek && time.isFinite ? CGFloat(min(1, max(0, time / duration))) : 0 }
    private var motion: Animation? { reduced ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.32) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if let codec, !codec.isEmpty { OfflineCodecBadge(codec: codec, tint: accent) }
                Spacer()
                Text(Self.format(time) + " / " + Self.format(duration))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .monospacedDigit().foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }.frame(height: 24)
            GeometryReader { geo in
                let pad: CGFloat = waveformVisible ? 0 : 6
                let width = max(1, geo.size.width - pad * 2)
                OfflineSeekGraphic(peaks: peaks, centered: vinyl, tint: accent,
                                   progress: progress, morph: waveformVisible ? 1 : 0)
                    .animation(reduced ? nil : OfflineAccentMotion.transition, value: accent)
                    .contentShape(Rectangle())
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 7, coordinateSpace: .local)
                            .updating($touching) { _, active, _ in active = true }
                            .onChanged { value in
                                if gesture == nil {
                                    gesture = abs(value.translation.height) > abs(value.translation.width)
                                        ? .vertical : .horizontal(pad: pad, width: width)
                                }
                                if case .horizontal(let startPad, let startWidth) = gesture, canSeek {
                                    preview = seekTime(value.location.x, pad: startPad, width: startWidth)
                                }
                            }
                            .onEnded { value in
                                switch gesture {
                                case .vertical:
                                    if value.translation.height < -18 { expanded = true }
                                    if value.translation.height > 18 { expanded = false }
                                case .horizontal(let startPad, let startWidth):
                                    if canSeek { seek(seekTime(value.location.x, pad: startPad, width: startWidth)) }
                                case nil: break
                                }
                                resetGesture()
                            })
                    .gesture(SpatialTapGesture().onEnded { value in
                        if canSeek { seek(seekTime(value.location.x, pad: pad, width: width)) }
                    })
            }.frame(height: waveformVisible ? 64 : 40)
                .animation(motion, value: waveformVisible)
        }
        .onAppear { updatePeaks() }
        .onChange(of: samples) { _ in updatePeaks() }
        .onChange(of: touching) { if !$0 { resetGesture() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text("Offline seek"))
        .accessibilityValue(Self.format(time))
        .accessibilityAdjustableAction { direction in
            guard canSeek else { return }
            seek(min(duration, max(0, clock.time + (direction == .increment ? 5 : -5))))
        }
        .accessibilityAction(named: Text(L10n.text("Offline waveform"))) { expanded.toggle() }
    }

    private func seekTime(_ x: CGFloat, pad: CGFloat, width: CGFloat) -> Double {
        duration * Double(min(1, max(0, (x - pad) / width)))
    }

    private func resetGesture() { preview = nil; gesture = nil }

    private func updatePeaks() {
        let count = min(104, samples.count)
        guard count > 0 else { peaks = []; return }
        peaks = (0..<count).map { index in
            let start = index * samples.count / count
            let end = (index + 1) * samples.count / count
            let peak = samples[start..<end].lazy.filter(\.isFinite).max() ?? 0
            return CGFloat(pow(Double(max(0, min(1, peak))), 1.35))
        }
    }

    static func format(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "00:00" }
        let n = Int(min(max(0, seconds), Double(Int32.max)))
        return String(format: "%02d:%02d", n / 60, n % 60)
    }
}

/// One geometry throughout: touching bars form the rail at zero and separate
/// into real peaks as the gesture expands it. Playback updates only this view.
private struct OfflineSeekGraphic: View, Animatable {
    let peaks: [CGFloat]
    let centered: Bool
    let progress: CGFloat
    var morph: CGFloat
    var channels: OfflineAccentMotion.Channels

    init(peaks: [CGFloat], centered: Bool, tint: Color, progress: CGFloat, morph: CGFloat) {
        self.peaks = peaks
        self.centered = centered
        self.progress = progress
        self.morph = morph
        channels = OfflineAccentMotion.components(tint)
    }

    var animatableData: AnimatablePair<CGFloat, OfflineAccentMotion.Channels> {
        get { AnimatablePair(morph, channels) }
        set { morph = newValue.first; channels = newValue.second }
    }

    var body: some View {
        Canvas { context, size in
            let tint = OfflineAccentMotion.color(channels)
            let amount = peaks.isEmpty ? 0 : min(1, max(0, morph))
            let pad = 6 * (1 - amount)
            let width = max(1, size.width - pad * 2)
            let x = pad + width * progress
            let midpoint = size.height / 2
            let barCount = max(1, peaks.count)
            let step = width / CGFloat(barCount)
            let gap = min(1.4, step * 0.55) * amount
            var path = Path()
            if amount == 0 {
                path.addRect(CGRect(x: pad, y: midpoint - 1.5, width: width, height: 3))
            } else {
                for (index, peak) in peaks.enumerated() {
                    let peakHeight = max(3, peak * (size.height - 4))
                    let nominalY = centered ? (size.height - peakHeight) / 2 : size.height - peakHeight
                    let y = (midpoint - 1.5) * (1 - amount) + nominalY * amount
                    let h = 3 * (1 - amount) + peakHeight * amount
                    path.addRect(CGRect(x: pad + CGFloat(index) * step, y: y, width: step - gap, height: h))
                }
            }
            context.fill(path, with: .color(.white.opacity(0.24)))
            var filled = context
            filled.clip(to: Path(CGRect(x: 0, y: 0, width: max(0, x), height: size.height)))
            filled.fill(path, with: .color(tint))
            if amount < 1 {
                let dot = CGRect(x: x - 6, y: midpoint - 6, width: 12, height: 12)
                context.fill(Path(ellipseIn: dot), with: .color(.white.opacity(Double(1 - amount))))
            }
            if centered && amount > 0 && progress > 0 {
                let cursor = CGRect(x: min(size.width - 1, x), y: 0, width: 1, height: size.height)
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
        }.frame(width: 74, height: 24)
            .background(tint).clipped()
            .animation(reduced ? nil : OfflineAccentMotion.transition, value: tint)
            .animation(reduced ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.36), value: codec)
            .accessibilityLabel(codec)
    }
}
