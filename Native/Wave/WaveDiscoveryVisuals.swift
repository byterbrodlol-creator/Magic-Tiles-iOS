import SwiftUI

/// The plate deliberately has no appear transition: entering the same empty
/// state on another tab does not replay a notification. Only its text changes.
struct WaveNoticePanel: View {
    let message: String?
    let empty: Bool
    let progress: Double?
    let searching: Bool
    let canSearch: Bool
    let colors: WaveVisualColors
    let actionLabel: String
    let search: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var displayed: String?

    init(message: String?, empty: Bool, progress: Double?, searching: Bool, canSearch: Bool,
         colors: WaveVisualColors, actionLabel: String = "Wave search again", search: @escaping () -> Void) {
        self.message = message?.isEmpty == false ? message : nil
        self.empty = empty
        self.progress = progress
        self.searching = searching
        self.canSearch = canSearch
        self.colors = colors
        self.actionLabel = actionLabel
        self.search = search
        _displayed = State(initialValue: self.message)
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                if let displayed {
                    Text(displayed)
                        .font(.system(.caption, design: .monospaced, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .id(displayed)
                        .transition(reduced ? .identity : .asymmetric(
                            insertion: .opacity.combined(with: .offset(y: 3)),
                            removal: .opacity.combined(with: .offset(y: -2))))
                }
            }
            .foregroundStyle(colors.plateInk)
            .background(colors.plate)
            .clipped()
            .transition(.identity)
            .accessibilityIdentifier("wave.notice")
            .allowsHitTesting(false)
            // Reserve the action's position even when status text disappears
            // between phases. Background refills do not flash an action over art.
            .frame(minHeight: 44, alignment: .bottom)
            searchButton
                .opacity(empty ? 1 : 0)
                .allowsHitTesting(empty)
                .accessibilityHidden(!empty)
                .transition(.identity)
        }
        .padding(.horizontal, 14)
        .onChange(of: message) { next in
            guard next != displayed else { return }
            withAnimation(reduced ? nil : .easeInOut(duration: 0.22)) { displayed = next }
        }
    }

    private var fraction: CGFloat {
        guard let progress, progress.isFinite else { return 0 }
        return CGFloat(min(1, max(0, progress)))
    }
    private var active: Bool { searching || progress != nil }
    private var percent: Int { Int(floor(Double(fraction) * 100 + 0.00001)) }

    private var searchButton: some View {
        Button(action: search) {
            ZStack {
                colors.plate
                face(ink: colors.plateInk)
                ZStack {
                    colors.plateInk
                    face(ink: colors.plate)
                }
                .mask {
                    GeometryReader { geo in
                        Rectangle()
                            .frame(width: geo.size.width * fraction)
                            .animation(reduced || !active ? nil : .easeOut(duration: 0.24), value: fraction)
                    }
                }
            }
            .overlay { Rectangle().strokeBorder(colors.plateInk.opacity(0.7), lineWidth: 1) }
            .frame(width: 158, height: 34)
            .frame(minHeight: 44, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(OfflineArtworkPressStyle())
        .disabled(!canSearch)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text(active ? "Wave search active" : actionLabel))
        .accessibilityValue(Text(verbatim: progress != nil ? "\(percent)%" : ""))
        .accessibilityIdentifier("wave.force-search")
    }

    private func face(ink: Color) -> some View {
        HStack(spacing: 6) {
            SpectrumIcon(symbol: "magnifyingglass", size: 12)
            Text(L10n.text(active ? "Wave search active" : actionLabel).uppercased())
                .lineLimit(1).minimumScaleFactor(0.70)
            if progress != nil { Text("\(percent)%").monospacedDigit() }
        }
        .padding(.horizontal, 6)
        .font(.system(.caption2, design: .monospaced, weight: .bold))
        .foregroundStyle(ink)
    }
}

/// A slow moving field of colour. Personal mood affinities arrive as a small
/// list from the on-device taste vector; a cold start gets a balanced print.
struct WaveTasteWash: View {
    let moods: [WaveMood]
    let base: Color
    let darkness: Double
    let vivid: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scene

    private var inks: [Color] {
        let defaults: [WaveMood] = [.joy, .sad, .calm, .energy]
        var chosen: [WaveMood] = []
        for mood in moods + defaults where mood != .any && !chosen.contains(mood) {
            chosen.append(mood)
        }
        return chosen.prefix(3).map { WaveVisualColors(mood: $0, darkness: 0).accent }
    }

    var body: some View {
        let colors = inks
        let strength = max(0, min(1, 1 - darkness))
        TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: reduced || scene != .active || (!vivid && strength == 0))) { clock in
            let t = reduced ? 0 : clock.date.timeIntervalSinceReferenceDate * 0.11
            Canvas { context, size in
                let box = Path(CGRect(origin: .zero, size: size))
                context.fill(box, with: .color(base))
                let radius = max(size.width, size.height) * (vivid ? 0.87 : 0.77)
                guard colors.count == 3, radius > 0 else { return }
                let xs = [0.20 + 0.17 * sin(t), 0.77 + 0.15 * cos(0.81 * t), 0.36 + 0.22 * sin(0.67 * t + 2.2)]
                let ys = [0.16 + 0.17 * cos(0.73 * t), 0.75 + 0.15 * sin(0.94 * t), 0.65 + 0.12 * cos(0.89 * t)]
                // In dark mode the controls keep the Appearance slider's black
                // base; the art retains some colour just like a real sleeve.
                let amount = vivid ? (0.50 + 0.42 * strength) : 0.34 * strength
                for i in colors.indices {
                    let center = CGPoint(x: size.width * CGFloat(xs[i]), y: size.height * CGFloat(ys[i]))
                    let gradient = Gradient(colors: [colors[i].opacity(amount * (i == 0 ? 1 : 0.80)), colors[i].opacity(0)])
                    context.fill(box, with: .radialGradient(gradient, center: center, startRadius: 0, endRadius: radius))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Empty-state ink contours drift as one form. Registration squares have
/// fixed positions and independent eased lifetimes, not random values per frame.
struct WaveEmptyPress: View {
    let ink: Color
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scene

    private struct Mark {
        let x, y, period, offset, side: Double
    }

    private static let marks: [Mark] = {
        var seed: UInt64 = 0x4d79_5761_7665
        func sample() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 40) / 16777216.0
        }
        return (0..<22).map { index in
            // Keep the text plate and waveform silhouette visually quiet.
            let x = index.isMultiple(of: 2) ? 0.035 + 0.25 * sample() : 0.72 + 0.245 * sample()
            return Mark(x: x, y: 0.10 + sample() * 0.79,
                        period: 4.8 + 5.2 * sample(), offset: 9 * sample(), side: 2.5 + 2.8 * sample())
        }
    }()

    private static let angles: [(Double, Double, Double)] = (0..<64).map {
        let a = Double($0) * 2 * .pi / 64
        return (a, cos(a), sin(a))
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: reduced || scene != .active)) { clock in
            let time = reduced ? 1.2 : clock.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                let side = min(size.width * 0.37, size.height * 0.43)
                guard side > 0 else { return }
                let phase = time * 0.30
                let radius = side * CGFloat(1 + 0.022 * sin(phase * 0.8))
                let origin = CGPoint(x: size.width * 0.51, y: size.height * 0.49)
                var rings = Path()
                for ring in 1...23 {
                    let v = Double(ring) / 23
                    let twist = v * 3.2 + 0.62 * sin(phase * 0.73)
                    for (i, sample) in Self.angles.enumerated() {
                        let (a, cosA, sinA) = sample
                        let fluted = 0.88 + 0.11 * cos(3 * a + twist) + 0.028 * cos(2 * a - phase + 1.4 * v)
                        let r = radius * CGFloat(v * fluted)
                        let y = CGFloat(sinA) * r
                        let x = CGFloat(cosA) * r * 1.13 + CGFloat(0.075 * sin(phase + v)) * y
                        let point = CGPoint(x: origin.x + x, y: origin.y + y)
                        if i == 0 { rings.move(to: point) } else { rings.addLine(to: point) }
                    }
                    rings.closeSubpath()
                }
                context.stroke(rings, with: .color(ink.opacity(0.86)), style: StrokeStyle(lineWidth: max(0.85, side / 66), lineJoin: .round))
                for (i, mark) in Self.marks.enumerated() {
                    let cycle = ((time + mark.offset) / mark.period).truncatingRemainder(dividingBy: 1)
                    let envelope = max(0, sin((cycle * 1.65 - 0.30) * .pi))
                    let intensity = envelope * envelope
                    guard intensity > 0.015 else { continue }
                    let side = CGFloat(mark.side * (0.80 + 0.20 * intensity))
                    let rect = CGRect(x: size.width * CGFloat(mark.x), y: size.height * CGFloat(mark.y), width: side, height: side)
                    let shade = GraphicsContext.Shading.color(ink.opacity(0.31 * intensity))
                    if i.isMultiple(of: 3) { context.stroke(Path(rect), with: shade, lineWidth: 0.9) }
                    else { context.fill(Path(rect), with: shade) }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
