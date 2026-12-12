import SwiftUI

struct OfflinePlayerSeek: View {
    @ObservedObject var clock: OfflinePlaybackClock
    let duration: Double
    let samples: [Float]
    let accent: Color
    var seek: (Double) -> Void
    @Binding var expanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var axis: Bool? // true = vertical; false = horizontal
    private let barCount = 80
    private var progress: CGFloat { duration > 0 ? CGFloat(min(1, max(0, clock.time / duration))) : 0 }

    private func amplitude(_ index: Int) -> CGFloat {
        guard !samples.isEmpty else { return 0 }
        let start = index * samples.count / barCount
        let end = max(start + 1, (index + 1) * samples.count / barCount)
        guard start < samples.count else { return 0 }
        let peak = samples[start..<min(end, samples.count)].max() ?? 0
        return CGFloat(pow(Double(max(0, min(1, peak))), 1.35))
    }
    private var motion: Animation? { reduced ? nil : .timingCurve(0.19, 1, 0.3, 1, duration: 0.46) }
    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                ZStack(alignment: .bottomLeading) {
                    ZStack(alignment: .leading) {
                        Rectangle().fill(.white.opacity(0.22)).frame(height: 3)
                        Rectangle().fill(accent).frame(width: geo.size.width * progress, height: 3)
                        Circle().fill(.white).frame(width: 12, height: 12)
                            .offset(x: max(0, min(geo.size.width - 12, geo.size.width * progress - 6)))
                            .scaleEffect(expanded ? 0 : 1)
                    }.frame(height: 16).opacity(expanded ? 0 : 1)
                    Canvas { context, size in
                        let step = size.width / CGFloat(barCount)
                        let width = max(1, step - 2)
                        for i in 0..<barCount {
                            let height = max(3, amplitude(i) * 68)
                            let path = Path(CGRect(x: CGFloat(i) * step, y: size.height - height, width: width, height: height))
                            context.fill(path, with: .color(CGFloat(i) / CGFloat(barCount) < progress ? accent : .white.opacity(0.25)))
                        }
                    }.frame(height: 70)
                        .scaleEffect(x: 1, y: expanded ? 1 : 0.045, anchor: .bottom)
                        .opacity(expanded ? 1 : 0)
                        .allowsHitTesting(false)
                }.padding(.bottom, 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .onChanged { value in
                            let x = value.translation.width, y = value.translation.height
                            if axis == nil, max(abs(x), abs(y)) > 7 { axis = abs(y) > abs(x) }
                            if axis == true {
                                if y < -18 && !expanded && !samples.isEmpty { withAnimation(motion) { expanded = true } }
                                if y > 18 && expanded { withAnimation(motion) { expanded = false } }
                            } else if axis == false, geo.size.width > 0 {
                                seek(duration * Double(min(1, max(0, value.location.x / geo.size.width))))
                            }
                        }.onEnded { value in
                            if axis != true, geo.size.width > 0 { seek(duration * Double(min(1, max(0, value.location.x / geo.size.width)))) }
                            axis = nil
                        })
            }.frame(height: expanded ? 96 : 44)
            HStack {
                Text(Self.format(clock.time)); Spacer(); Text(Self.format(duration))
            }.font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }.accessibilityElement(children: .ignore)
         .accessibilityLabel(L10n.text("Offline seek"))
         .accessibilityValue(Self.format(clock.time))
         .accessibilityAdjustableAction { direction in
             seek(clock.time + (direction == .increment ? 5 : -5))
         }
         .accessibilityAction(named: Text(L10n.text("Offline waveform"))) {
             if !samples.isEmpty { withAnimation(motion) { expanded.toggle() } }
         }
    }
    static func format(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "0:00" }
        let n = Int(max(0, seconds))
        return "\(n / 60):\(String(format: "%02d", n % 60))"
    }
}
