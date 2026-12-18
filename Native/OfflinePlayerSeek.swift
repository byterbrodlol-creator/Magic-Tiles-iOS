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
    @Binding var expanded: Bool
    let seek: (Double) -> Void
    let previewChanged: (Double?) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @GestureState private var touching = false
    @State private var drag: SeekAxis?
    @State private var preview: Double?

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
            let pad: CGFloat = waveformVisible && !peaks.isEmpty ? 0 : OfflineSeekGeometry.railPadding
            let width = max(1, geo.size.width - pad * 2)
            OfflineSeekGraphic(peaks: peaks, centered: centered, tint: accent, idleInk: idleInk,
                               progress: progress, morph: waveformVisible ? 1 : 0)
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

    private func reset() { drag = nil; preview = nil; previewChanged(nil) }
}

/// One geometry throughout: touching bars form the rail at zero and separate
/// into real peaks as the gesture expands it. Playback updates only this view.
private struct OfflineSeekGraphic: View, Animatable {
    let peaks: [CGFloat]
    let centered: Bool
    let idleInk: Color
    let progress: CGFloat
    var morph: CGFloat
    var channels: OfflineAccentMotion.Channels

    init(peaks: [CGFloat], centered: Bool, tint: Color, idleInk: Color, progress: CGFloat, morph: CGFloat) {
        self.peaks = peaks
        self.centered = centered
        self.idleInk = idleInk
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
            let pad = OfflineSeekGeometry.railPadding * (1 - amount)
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
                    let (y, h) = OfflineSeekGeometry.barYAndHeight(peak: peak, height: size.height, morph: amount, centered: centered)
                    path.addRect(CGRect(x: pad + CGFloat(index) * step, y: y, width: step - gap, height: h))
                }
            }
            context.fill(path, with: .color(idleInk.opacity(0.24)))
            var filled = context
            filled.clip(to: Path(CGRect(x: 0, y: 0, width: max(0, x), height: size.height)))
            filled.fill(path, with: .color(tint))
            if amount < 1 {
                let dot = CGRect(x: x - 6, y: midpoint - 6, width: 12, height: 12)
                context.fill(Path(ellipseIn: dot), with: .color(idleInk.opacity(Double(1 - amount))))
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
        }.frame(width: 58, height: 24)
            .background(tint).clipped()
            .animation(reduced ? nil : OfflineAccentMotion.transition, value: tint)
            .animation(reduced ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.36), value: codec)
            .accessibilityLabel(codec)
    }
}
