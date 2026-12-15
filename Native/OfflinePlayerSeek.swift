import SwiftUI

struct OfflinePlayerSeek: View {
    @ObservedObject var clock: OfflinePlaybackClock
    let duration: Double
    let samples: [Float]
    let accent: Color
    var seek: (Double) -> Void
    @Binding var expanded: Bool
    var codec: String? = nil
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var axis: Bool?
    @State private var preview: Double?
    @GestureState private var touching = false
    @State private var peaks: [CGFloat] = []
    private var time: Double { preview ?? clock.time }
    private var progress: CGFloat { duration.isFinite && duration > 0 ? CGFloat(min(1, max(0, time / duration))) : 0 }
    private var motion: Animation? { reduced ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.34) }

    var body: some View {
        VStack(spacing: 0) {
            if let codec = codec, !codec.isEmpty {
                HStack {
                    OfflineCodecBadge(codec: codec)
                    Spacer()
                    Text(Self.format(time) + " / " + Self.format(duration))
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }.padding(.bottom, 6)
            }
            GeometryReader { geo in
                let hasWave = expanded && !peaks.isEmpty
                let pad: CGFloat = hasWave ? 0 : 6
                let width = max(1, geo.size.width - pad * 2)
                let x = width * progress
                ZStack {
                    if hasWave {
                        ZStack(alignment: .leading) {
                            OfflineWaveformGraphic(peaks: peaks, centered: codec != nil, tint: .white.opacity(0.26)).equatable()
                            OfflineWaveformGraphic(peaks: peaks, centered: codec != nil, tint: accent).equatable()
                                .mask(alignment: .leading) { Rectangle().frame(width: x) }
                            if codec != nil {
                                Rectangle().fill(accent).frame(width: 1).offset(x: min(width - 1, x))
                            }
                        }.frame(height: 70)
                            .transition(.opacity.combined(with: .modifier(active: OfflineWaveFold(amount: 0.045, centered: codec != nil), identity: OfflineWaveFold(amount: 1, centered: codec != nil))))
                    } else {
                        ZStack(alignment: .leading) {
                            Rectangle().fill(.white.opacity(0.22)).frame(height: 3)
                            Rectangle().fill(accent).frame(width: x, height: 3)
                            Circle().fill(.white).frame(width: 12, height: 12).offset(x: x - 6)
                        }.frame(height: 24).padding(.horizontal, pad)
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .animation(preview != nil || reduced ? nil : .linear(duration: 0.1), value: progress)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .updating($touching) { _, state, _ in state = true }
                        .onChanged { value in
                            let dx = value.translation.width, dy = value.translation.height
                            if axis == nil, max(abs(dx), abs(dy)) > 7 { axis = abs(dy) > abs(dx) }
                            if axis == true {
                                if dy < -18 && !expanded { withAnimation(motion) { expanded = true } }
                                if dy > 18 && expanded { withAnimation(motion) { expanded = false } }
                            } else if axis == false, duration > 0 {
                                preview = duration * Double(min(1, max(0, (value.location.x - pad) / width)))
                            }
                        }.onEnded { value in
                            if axis != true, duration > 0 {
                                seek(duration * Double(min(1, max(0, (value.location.x - pad) / width))))
                            }
                            preview = nil; axis = nil
                        })
            }.frame(height: expanded ? 78 : 44)
            if codec == nil || codec?.isEmpty == true {
                HStack {
                    Text(Self.format(time)); Spacer(); Text(Self.format(duration))
                }.font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .onAppear { updatePeaks() }
        .onChange(of: samples) { _ in updatePeaks() }
        .onChange(of: touching) { value in
            if !value {
                // Gesture end commits before cancellation cleanup.
                Task { @MainActor in
                    await Task.yield()
                    if !touching { preview = nil; axis = nil }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text("Offline seek"))
        .accessibilityValue(Self.format(time))
        .accessibilityAdjustableAction { direction in seek(clock.time + (direction == .increment ? 5 : -5)) }
        .accessibilityAction(named: Text(L10n.text("Offline waveform"))) {
            if !samples.isEmpty { withAnimation(motion) { expanded.toggle() } }
        }
    }

    private func updatePeaks() {
        let count = 96
        guard !samples.isEmpty else { peaks = []; return }
        peaks = (0..<count).map { index in
            let start = min(samples.count - 1, index * samples.count / count)
            let end = min(samples.count, max(start + 1, (index + 1) * samples.count / count))
            let peak = samples[start..<end].max() ?? 0
            return CGFloat(pow(Double(max(0, min(1, peak))), 1.35))
        }
    }

    static func format(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "0:00" }
        let n = Int(max(0, seconds))
        return "\(n / 60):\(String(format: "%02d", n % 60))"
    }
}

private struct OfflineWaveFold: AnimatableModifier {
    var amount: CGFloat
    let centered: Bool
    var animatableData: CGFloat { get { amount } set { amount = newValue } }
    func body(content: Content) -> some View { content.scaleEffect(x: 1, y: amount, anchor: centered ? .center : .bottom) }
}

/// A whole static vector layer; progress only changes the clipping rectangle,
/// not the waveform's sampling or individual bars.
private struct OfflineWaveformGraphic: View, Equatable {
    let peaks: [CGFloat]
    let centered: Bool
    let tint: Color
    var body: some View {
        Canvas { context, size in
            guard !peaks.isEmpty else {
                context.fill(Path(CGRect(x: 0, y: size.height / 2, width: size.width, height: 2)), with: .color(tint))
                return
            }
            let step = size.width / CGFloat(peaks.count)
            var path = Path()
            for (index, peak) in peaks.enumerated() {
                let height = max(3, peak * (size.height - 4))
                path.addRect(CGRect(x: CGFloat(index) * step, y: centered ? (size.height - height) / 2 : size.height - height,
                                    width: max(0.75, step - 1.4), height: height))
            }
            context.fill(path, with: .color(tint))
        }.allowsHitTesting(false)
    }
}

private struct OfflineCodecBadge: View {
    let codec: String
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var tint: Color {
        switch codec {
        case "FLAC": return Color(red: 0.51, green: 0.84, blue: 0.96)
        case "WAV": return Color(red: 0.72, green: 0.72, blue: 0.92)
        case "AAC", "M4A": return Color(red: 0.87, green: 0.73, blue: 0.47)
        case "ALAC": return Color(red: 0.55, green: 0.85, blue: 0.78)
        default: return Color(red: 0.77, green: 0.78, blue: 0.80)
        }
    }
    var body: some View {
        ZStack {
            Text(codec).font(.system(size: 11, weight: .heavy, design: .monospaced))
                .foregroundStyle(.black)
                .id(codec)
                .transition(.asymmetric(insertion: .offset(x: -64), removal: .offset(x: 64)))
        }.frame(width: CGFloat(max(3, min(8, codec.count))) * 8 + 22, height: 24)
            .background(tint).clipped()
            .animation(reduced ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.36), value: codec)
            .accessibilityLabel(codec)
    }
}
