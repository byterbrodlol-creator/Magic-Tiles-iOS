import SwiftUI
import UIKit

struct OfflineModeTitle: View {
    let title: String
    let accent: Color
    let enabled: Bool
    var open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var fraction: CGFloat = 0

    var body: some View {
        Text(title).font(.system(size: 32, weight: .heavy)).italic().lineLimit(2)
            .overlay(alignment: .leading) {
                GeometryReader { geo in
                    Text(title).font(.system(size: 32, weight: .heavy)).italic()
                        .foregroundStyle(accent).lineLimit(2)
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
                        .mask(alignment: .leading) { Rectangle().frame(width: geo.size.width * fraction) }
                }.allowsHitTesting(false).accessibilityHidden(true)
            }.frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: 0.65, maximumDistance: 18, perform: {
                guard enabled else { return }
                fraction = 0
                if GamePreferences.vibration > 0 { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                open()
            }, onPressingChanged: { pressed in
                guard enabled else { return }
                withAnimation(reduced ? nil : (pressed ? .linear(duration: 0.65) : .easeOut(duration: 0.18))) {
                    fraction = pressed ? 1 : 0
                }
            })
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(L10n.text("Offline hold title"))
            .accessibilityAction { if enabled { open() } }
    }
}

struct OfflineLibraryAnchor: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if !next.isEmpty { value = next }
    }
}

struct OfflinePortalMask: AnimatableModifier {
    let source: CGRect
    var progress: CGFloat
    var animatableData: CGFloat { get { progress } set { progress = newValue } }
    func body(content: Content) -> some View {
        content.mask {
            GeometryReader { geo in
                let rect = source.isEmpty ? CGRect(x: 0, y: geo.size.height, width: geo.size.width, height: 1) : source
                let p = min(1, max(0, progress))
                Rectangle()
                    .frame(width: max(1, rect.width + (geo.size.width - rect.width) * p),
                           height: max(1, rect.height + (geo.size.height - rect.height) * p))
                    .position(x: rect.midX + (geo.size.width / 2 - rect.midX) * p,
                              y: rect.midY + (geo.size.height / 2 - rect.midY) * p)
            }
        }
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
        HStack(spacing: 3) {
            Image(systemName: "play.fill").font(.system(size: 18, weight: .bold))
                .offset(x: triangle).opacity(opacity)
            Rectangle().frame(width: 3, height: 18).offset(x: bar)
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
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var phase: CGFloat = 0
    var body: some View {
        ZStack {
            Image(systemName: shuffle ? "shuffle" : "repeat").font(.system(size: 22, weight: .medium))
            ForEach(0..<2, id: \.self) { i in
                OfflineArrowPath(shuffle: shuffle, second: i == 1)
                    .trim(from: max(0, min(1, phase * 1.5 - CGFloat(i) * 0.2 - 0.23)),
                          to: max(0, min(1, phase * 1.5 - CGFloat(i) * 0.2)))
                    .stroke(accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .frame(width: 23, height: 21)
            }
        }.frame(width: 30, height: 30)
         .onChange(of: trigger) { _ in
             guard !reduced else { return }
             phase = 0
             withAnimation(.easeInOut(duration: 0.58)) { phase = 1 }
         }
    }
}
private struct OfflineArrowPath: Shape {
    let shuffle: Bool
    let second: Bool
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        var p = Path()
        if shuffle {
            let y = h * (second ? 0.76 : 0.24), end = h - y
            p.move(to: CGPoint(x: 0, y: y))
            p.addCurve(to: CGPoint(x: w, y: end), control1: CGPoint(x: w * 0.45, y: y), control2: CGPoint(x: w * 0.55, y: end))
        } else if second {
            p.move(to: CGPoint(x: w, y: h * 0.52))
            p.addQuadCurve(to: CGPoint(x: w * 0.72, y: h * 0.76), control: CGPoint(x: w, y: h * 0.76))
            p.addLine(to: CGPoint(x: 0, y: h * 0.76))
        } else {
            p.move(to: CGPoint(x: 0, y: h * 0.48))
            p.addQuadCurve(to: CGPoint(x: w * 0.28, y: h * 0.24), control: CGPoint(x: 0, y: h * 0.24))
            p.addLine(to: CGPoint(x: w, y: h * 0.24))
        }
        return p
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
                Image(systemName: liked ? "heart.fill" : "heart").font(.system(size: 25, weight: .medium))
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
            for i in 0..<16 {
                let a = Double(i) * .pi / 8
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
