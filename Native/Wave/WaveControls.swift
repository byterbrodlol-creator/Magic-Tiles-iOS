import SwiftUI

/// The queue is a row of actual prepared slots, not a byte-progress meter.
struct WaveReadyLabel: View {
    let ready: Int, target: Int
    let loading: Bool
    let colors: WaveVisualColors
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        HStack(spacing: 7) {
            TimelineView(.animation(minimumInterval: 0.35, paused: reduced || !loading)) { clock in
                let beat = (!reduced && loading) ? Int(clock.date.timeIntervalSinceReferenceDate / 0.35) % 3 : 1
                HStack(spacing: 2) {
                    ForEach(0..<max(0, target), id: \.self) { i in
                        ZStack(alignment: .bottom) {
                            Rectangle().strokeBorder(colors.plateInk.opacity(0.7), lineWidth: 1)
                            if i < ready { Rectangle().fill(colors.plateInk) }
                            else if i == ready && loading {
                                Rectangle().fill(colors.plateInk.opacity(0.55)).frame(height: CGFloat(3 + 2 * beat))
                            }
                        }.frame(width: 4, height: CGFloat(9 + 2 * (i % 3)))
                    }
                }
            }.frame(width: 17)
            Text(L10n.text("Ready").uppercased())
            Text("\(ready)/\(target)").monospacedDigit()
            OfflineGlyph("chevron.down", size: 10)
        }
        .font(.system(.caption2, design: .monospaced, weight: .bold))
        .foregroundStyle(colors.plateInk).padding(.horizontal, 9).padding(.vertical, 7)
        .background(colors.plate)
        .frame(minHeight: 44, alignment: .bottom)
        .contentShape(Rectangle())
    }
}

struct WaveTransferLabel: View {
    @Environment(\.musicAppearance) private var skin
    let progress: WaveTrackProgress
    let colors: WaveVisualColors
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var title: String {
        switch progress.stage {
        case .stream: return L10n.text("Wave opening stream")
        case .download: return L10n.text("Downloading audio")
        case .verify: return L10n.text("Verifying audio")
        case .importing: return L10n.text("Online downloading")
        }
    }
    private var percent: Int? {
        progress.fraction.flatMap { value in value.isFinite ? Int((min(1, max(0, value)) * 100).rounded(.down)) : nil }
    }
    var body: some View {
        if skin.apple {
            VStack(spacing: 4) {
                Text(title).font(.caption.bold())
                Text(progress.title).font(.caption).lineLimit(1)
                if let percent { ProgressView(value: Double(percent), total: 100).tint(.white) }
                else { ProgressView().tint(.white) }
            }
        } else { spectrumLabel }
    }
    private var spectrumLabel: some View {
        HStack(spacing: 7) {
            TimelineView(.animation(minimumInterval: 0.18, paused: reduced || percent != nil)) { clock in
                let beat = !reduced && percent == nil ? Int(clock.date.timeIntervalSinceReferenceDate / 0.18) % 7 : 3
                HStack(alignment: .center, spacing: 2) {
                    ForEach(0..<7, id: \.self) { i in
                        let lit = percent.map { i < ($0 * 7 / 100) } ?? (abs(i - beat) <= 1)
                        Rectangle().fill(colors.plateInk.opacity(lit ? 1 : 0.32))
                            .frame(width: 2, height: CGFloat(3 + (3 - abs(3 - i)) * 3))
                    }
                }
            }.frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title.uppercased()).font(.system(.caption2, design: .monospaced, weight: .heavy))
                Text(progress.title).font(.caption2).lineLimit(1)
            }
            if let percent { Text("\(percent)%").font(.caption.bold()).monospacedDigit() }
        }
        .foregroundStyle(colors.plateInk).padding(.horizontal, 8).padding(.vertical, 5)
        .background(colors.plate)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("wave.transfer")
        .allowsHitTesting(false)
    }
}

/// A pressed vinyl sleeve with its corner folded down, crossed through the groove.
/// Deliberately distinct from a generic system thumbs-down.
struct WaveRejectMark: View {
    let trigger: Int
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var struck = false
    var body: some View {
        Canvas { context, size in
            var p = Path()
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * size.width / 28, y: y * size.height / 28) }
            p.move(to: point(3, 5)); p.addLine(to: point(21, 5)); p.addLine(to: point(25, 9))
            p.addLine(to: point(25, 23)); p.addLine(to: point(3, 23)); p.closeSubpath()
            p.move(to: point(20, 5)); p.addLine(to: point(20, 10)); p.addLine(to: point(25, 10))
            p.move(to: point(7, 18)); p.addQuadCurve(to: point(15, 10), control: point(7, 10))
            p.move(to: point(10, 19)); p.addQuadCurve(to: point(16, 13), control: point(10, 13))
            p.move(to: point(18, 19)); p.addLine(to: point(23, 14))
            p.move(to: point(18, 14)); p.addLine(to: point(23, 19))
            context.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 1.8, lineCap: .square, lineJoin: .bevel))
        }.frame(width: 28, height: 28)
        .rotationEffect(.degrees(struck ? -12 : 0)).scaleEffect(struck ? 0.88 : 1)
        .task(id: trigger) {
            guard trigger > 0, !reduced else { struck = false; return }
            withAnimation(.easeOut(duration: 0.08)) { struck = true }
            try? await Task.sleep(nanoseconds: 85_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.28, dampingFraction: 0.62)) { struck = false }
        }
        .accessibilityHidden(true)
    }
}

/// An original offset-print label, not album art. Geometry varies by song and is
/// fitted inside the poster so no long title or generic placeholder is clipped.
struct WaveMissingArt: View {
    let seed: String
    let compact: Bool
    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            context.fill(Path(rect), with: .color(.white))
            guard size.width > 0, size.height > 0 else { return }
            let hash = seed.utf8.prefix(128).reduce(UInt32(2166136261)) { ($0 ^ UInt32($1)) &* 16777619 }
            let tilt = CGFloat(Int(hash % 31) - 15) / 100
            let shape = CGFloat(3 + hash % 6)
            let steps = compact ? 7 : 26
            let center = CGPoint(x: size.width * 0.52, y: size.height * 0.49)
            let s = min(size.width * 0.39, size.height * 0.40)
            var cuts = Path()
            for ring in 0..<steps {
                let v = CGFloat(ring + 1) / CGFloat(steps)
                for j in 0...120 {
                    let a = CGFloat(j) * .pi / 60
                    let r = s * v * (0.84 + 0.14 * cos(a * shape + v * 3 + tilt * 8))
                    let y = sin(a) * r
                    let p = CGPoint(x: center.x + cos(a) * r * 1.17 + tilt * y, y: center.y + y)
                    if j == 0 { cuts.move(to: p) } else { cuts.addLine(to: p) }
                }
                cuts.closeSubpath()
            }
            context.stroke(cuts, with: .color(.black.opacity(0.84)), lineWidth: max(0.8, s / 62))
        }
        .accessibilityHidden(true)
    }
}
