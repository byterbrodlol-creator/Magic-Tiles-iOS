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
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var scale: CGFloat = 1
    @State private var lastTrigger: Int?

    var body: some View {
        ZStack {
            ForEach(0..<2, id: \.self) { index in
                ArrowStream(shuffle: shuffle, second: index == 1, active: active,
                            trigger: trigger, accent: accent)
            }
        }.frame(width: 29, height: 29)
            .scaleEffect(reduced ? 1 : scale)
            .onAppear { lastTrigger = trigger; scale = 1 }
            .task(id: trigger) {
                guard let previous = lastTrigger, previous != trigger, !reduced else { return }
                lastTrigger = trigger
                withAnimation(.easeOut(duration: 0.064)) { scale = 0.864 }
                try? await Task.sleep(nanoseconds: 64_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.timingCurve(0.18,0.9,0.22,1.15,duration: 0.092)) { scale = 1.1554 }
                try? await Task.sleep(nanoseconds: 92_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.074)) { scale = 1 }
            }
            .accessibilityHidden(true)
    }
}

private struct ArrowStream: View {
    let shuffle: Bool
    let second: Bool
    let active: Bool
    let trigger: Int
    let accent: Color
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var lastActive: Bool?
    @State private var glint: CGFloat = 1
    @State private var reverse = false
    @State private var settled = true

    var body: some View {
        let duration = shuffle ? 0.155 : 0.145
        let delay = second ? (shuffle ? 0.048 : 0.092) : 0
        let paint = Animation.timingCurve(1.0/3,1,2.0/3,1,duration: duration).delay(delay)
        ArrowLayers(shuffle: shuffle, second: second, accent: accent, reverse: reverse,
                    progress: active ? 1 : 0, glint: reduced ? 1 : glint)
            .animation(reduced ? nil : paint, value: active)
            .onAppear { lastActive = active }
            .task(id: active) {
                if settled { reverse = !active }
                settled = false
                try? await Task.sleep(nanoseconds: UInt64((duration + delay) * 1_000_000_000))
                guard !Task.isCancelled else { return }
                settled = true
            }
            .onChange(of: trigger) { _ in
                defer { lastActive = active }
                glint = 1
                guard !reduced, !shuffle, active, settled, lastActive == true else { return }
                var reset = Transaction(animation: nil)
                reset.disablesAnimations = true
                withTransaction(reset) { glint = 0 }
                withAnimation(.linear(duration: duration).delay(delay)) { glint = 1 }
            }
    }
}

/// Linear travel along the shaft (79%), then simultaneous tips (21%).
private struct ArrowLayers: View, Animatable {
    let shuffle: Bool
    let second: Bool
    let accent: Color
    let reverse: Bool
    var progress: CGFloat
    var glint: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(progress, glint) }
        set { progress = newValue.first; glint = newValue.second }
    }
    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            let style = StrokeStyle(lineWidth: size.width * 1.8 / 24, lineCap: .square, lineJoin: .miter)
            for part in 0...2 {
                let path = OfflineArrowShape(shuffle: shuffle, second: second, part: part).path(in: rect)
                func fraction(_ phase: CGFloat) -> CGFloat {
                    min(1, max(0, part == 0 ? phase / 0.79 : (phase - 0.79) / 0.21))
                }
                context.stroke(path, with: .color(OfflinePlayerPalette.muted), style: style)
                let beginning: CGFloat = reverse ? fraction(1 - progress) : 0
                let end: CGFloat = reverse ? 1 : fraction(progress)
                if end > beginning {
                    context.stroke(path.trimmedPath(from: beginning, to: end), with: .color(accent), style: style)
                }
                let front = glint * 1.32 - 0.16
                let start = fraction(front - 0.2), finish = fraction(front)
                if finish > start {
                    context.stroke(path.trimmedPath(from: start, to: finish), with: .color(.white), style: style)
                }
            }
        }
    }
}
