import SwiftUI

/// V13's two polygons share one edge when stopped, and separate into pause bars.
struct OfflinePlayMorph: View {
    let playing: Bool
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        TransportPolygons(progress: playing ? 1 : 0)
            .fill().frame(width: size, height: size)
            .animation(reduced ? nil : .timingCurve(1.0/3, 1, 2.0/3, 1, duration: 0.165), value: playing)
            .accessibilityHidden(true)
    }
}

private struct TransportPolygons: Shape {
    var progress: CGFloat
    var animatableData: CGFloat { get { progress } set { progress = newValue } }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        func point(_ x: CGFloat, _ y: CGFloat, _ endX: CGFloat, _ endY: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + (x + progress * (endX - x)) * rect.width / 24,
                    y: rect.minY + (y + progress * (endY - y)) * rect.height / 24)
        }
        path.move(to: point(5,3,5,4))
        path.addLine(to: point(12,6.7,10,4))
        path.addLine(to: point(12,17.3,10,20))
        path.addLine(to: point(5,21,5,20))
        path.closeSubpath()
        path.move(to: point(12,6.7,14,4))
        path.addLine(to: point(22,12,19,4))
        path.addLine(to: point(22,12,19,20))
        path.addLine(to: point(12,17.3,14,20))
        path.closeSubpath()
        return path
    }
}

struct OfflineSkipIcon: View {
    let forward: Bool
    let trigger: Int
    var body: some View {
        ZStack {
            SkipPart(name: "vinyl.skip.triangle", trigger: trigger, delay: 0)
            SkipPart(name: "vinyl.skip.bar", trigger: trigger, delay: 36)
        }.scaleEffect(x: forward ? 1 : -1, y: 1)
            .frame(width: 36, height: 36)
    }
}

private struct SkipPart: View {
    let name: String
    let trigger: Int
    let delay: UInt64
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var offset: CGFloat = 0
    var body: some View {
        OfflineGlyph(name, size: 31).offset(x: reduced ? 0 : offset)
            .onChange(of: reduced) { _ in offset = 0 }
            .task(id: trigger) {
                guard trigger > 0, !reduced else { return }
                if delay > 0 { try? await Task.sleep(nanoseconds: delay * 1_000_000) }
                guard !Task.isCancelled else { return }
                withAnimation(.timingCurve(0.22,0.7,0.25,1,duration: 0.070)) { offset = 2.6 }
                try? await Task.sleep(nanoseconds: 70_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.timingCurve(0.22,0.7,0.25,1,duration: 0.115)) { offset = 0 }
            }
    }
}

struct OfflineArrowIcon: View {
    let shuffle: Bool
    let trigger: Int
    let accent: Color
    var active = false
    var repeatOne = false
    var smart = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var run: ArrowReaction?

    private var input: Input { Input(trigger: trigger, active: active, one: repeatOne, reduced: reduced) }

    private struct Input: Equatable {
        let trigger: Int
        let active: Bool
        let one: Bool
        let reduced: Bool
    }

    var body: some View {
        TimelineView(.animation(paused: run == nil || reduced)) { _ in
            let sample = run?.sample(at: ProcessInfo.processInfo.systemUptime)
                ?? .settled(active: active, one: repeatOne)
            ZStack(alignment: .center) {
                Canvas { context, size in
                    let rect = CGRect(origin: .zero, size: size)
                    let style = StrokeStyle(lineWidth: size.width * 1.8 / 24,
                                            lineCap: shuffle ? .square : .round,
                                            lineJoin: shuffle ? .miter : .round)
                    for (index, stream) in [sample.first, sample.second].enumerated() {
                        for part in 0...2 {
                            let path = OfflineArrowShape(shuffle: shuffle, second: index == 1, part: part).path(in: rect)
                            context.stroke(path, with: .color(OfflinePlayerPalette.muted), style: style)
                            let window = stream.window(part: part)
                            if window.upperBound > window.lowerBound {
                                context.stroke(path.trimmedPath(from: window.lowerBound, to: window.upperBound),
                                               with: .color(accent), style: style)
                            }
                            let gleam = stream.glintWindow(part: part)
                            if gleam.upperBound > gleam.lowerBound {
                                let segment = path.trimmedPath(from: gleam.lowerBound, to: gleam.upperBound)
                                context.stroke(segment, with: .color(.white.opacity(0.35 * Double(stream.glintOpacity))), style: style)
                            }
                        }
                    }
                }
                if !shuffle {
                    Text("1")
                        .font(.system(size: 10, weight: .heavy, design: .monospaced))
                        .foregroundStyle(accent)
                        .frame(width: 12, height: 12)
                        .opacity(Double(sample.one))
                        .offset(y: 2 * (1 - sample.one))
                }
            }
            .shuffleSparkles(smart)
            .foregroundStyle(accent)
            .scaleEffect(sample.scale)
        }
        .frame(width: 31, height: 31)
        .onChange(of: input) { next in
            if next.reduced {
                run = nil
                lastSettled = .settled(active: next.active, one: next.one)
                return
            }
            let now = ProcessInfo.processInfo.systemUptime
            let previous = run?.sample(at: now) ?? lastSettled
            run = ArrowReaction(start: now, origin: previous, active: next.active,
                                one: next.one, shuffle: shuffle)
            lastSettled = .settled(active: next.active, one: next.one)
        }
        .onAppear { lastSettled = .settled(active: active, one: repeatOne) }
        .onDisappear { run = nil }
        .task(id: run?.start) {
            guard run != nil else { return }
            try? await Task.sleep(nanoseconds: 260_000_000)
            guard !Task.isCancelled else { return }
            run = nil
        }
        .accessibilityHidden(true)
    }

    @State private var lastSettled = ArrowReaction.Sample.settled(active: false, one: false)
}

private struct ArrowReaction {
    struct Stream {
        var progress: CGFloat
        var reverse = false
        var glint: CGFloat = 1
        var glintOpacity: CGFloat = 0

        private func phase(_ value: CGFloat, part: Int) -> CGFloat {
            ArrowReaction.clamp(part == 0 ? value / 0.79 : (value - 0.79) / 0.21)
        }

        func window(part: Int) -> ClosedRange<CGFloat> {
            reverse ? phase(1 - progress, part: part)...1 : 0...phase(progress, part: part)
        }

        func glintWindow(part: Int) -> ClosedRange<CGFloat> {
            let head = glint * 1.32 - 0.16
            return phase(head - 0.2, part: part)...phase(head, part: part)
        }
    }

    struct Sample {
        var first: Stream
        var second: Stream
        var scale: CGFloat = 1
        var one: CGFloat

        static func settled(active: Bool, one: Bool) -> Self {
            let stream = Stream(progress: active ? 1 : 0)
            return Self(first: stream, second: stream, one: one ? 1 : 0)
        }
    }

    let start: TimeInterval
    let origin: Sample
    let active: Bool
    let one: Bool
    let shuffle: Bool

    func sample(at now: TimeInterval) -> Sample {
        let elapsed = CGFloat(max(0, now - start))
        let duration: CGFloat = shuffle ? 0.155 : 0.145
        let stagger: CGFloat = shuffle ? 0.048 : 0.092
        let target: CGFloat = active ? 1 : 0
        let startGlint = !shuffle && one && origin.one == 0 && origin.first.progress == 1 && origin.second.progress == 1
        func stream(_ previous: Stream, delay: CGFloat) -> Stream {
            let t = Self.clamp((elapsed - delay) / duration)
            let inverse = 1 - t
            let eased = 1 - inverse * inverse * inverse
            var next = previous
            // Switch direction only where the neutral and accent windows have identical endpoints.
            if previous.progress == 0 || previous.progress == 1 {
                next.reverse = !active
            }
            next.progress += (target - previous.progress) * eased
            if startGlint {
                next.glint = t
                next.glintOpacity = 1
            } else {
                next.glintOpacity *= 1 - Self.clamp(elapsed / 0.080)
            }
            return next
        }

        let phase = Self.clamp(elapsed / 0.238)
        let scale: CGFloat
        if phase < 0.28 {
            scale = Self.mix(origin.scale, 0.9, Self.ease(phase / 0.28))
        } else if phase < 0.68 {
            scale = Self.mix(0.9, 1.08, Self.ease((phase - 0.28) / 0.40))
        } else {
            scale = Self.mix(1.08, 1, Self.ease((phase - 0.68) / 0.32))
        }
        return Sample(first: stream(origin.first, delay: 0), second: stream(origin.second, delay: stagger),
                      scale: scale, one: Self.mix(origin.one, one ? 1 : 0, Self.ease(Self.clamp(elapsed / 0.180))))
    }

    private static func clamp(_ value: CGFloat) -> CGFloat { min(1, max(0, value)) }
    private static func mix(_ a: CGFloat, _ b: CGFloat, _ phase: CGFloat) -> CGFloat {
        a + (b - a) * phase
    }

    /// Invert V13's local button timing curve, without overshooting the requested scale limits.
    private static func ease(_ value: CGFloat) -> CGFloat {
        if value == 0 || value == 1 { return value }
        func bezier(_ t: CGFloat, _ p1: CGFloat, _ p2: CGFloat) -> CGFloat {
            let u = 1 - t
            return 3 * u * u * t * p1 + 3 * u * t * t * p2 + t * t * t
        }
        var lower: CGFloat = 0
        var upper: CGFloat = 1
        for _ in 0..<12 {
            let middle = (lower + upper) / 2
            if bezier(middle, 0.18, 0.22) < value { lower = middle } else { upper = middle }
        }
        return clamp(bezier((lower + upper) / 2, 0.9, 1.15))
    }
}
