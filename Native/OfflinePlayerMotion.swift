import SwiftUI
import UIKit
import CoreText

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
    var active = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var phase: CGFloat = 1

    var body: some View {
        OfflineArrowChase(shuffle: shuffle, active: active, accent: accent, phase: phase)
            .frame(width: 30, height: 30)
            .task(id: trigger) {
                guard trigger > 0, !reduced else { phase = 1; return }
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) { phase = 0 }
                try? await Task.sleep(nanoseconds: 16_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.linear(duration: 0.62)) { phase = 1 }
            }
    }
}

private struct OfflineArrowChase: View, Animatable {
    let shuffle: Bool
    let active: Bool
    let accent: Color
    var phase: CGFloat
    var animatableData: CGFloat { get { phase } set { phase = newValue } }
    var body: some View {
        ZStack {
            ForEach(0..<2, id: \.self) { i in
                let t = min(1, max(0, (phase - CGFloat(i) * 0.13) / 0.87))
                let pulse = sin(t * .pi * 2) * sin(t * .pi)
                let path = OfflineArrowPath(shuffle: shuffle, second: i == 1)
                ZStack {
                    path.stroke(active ? accent : Color.secondary, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    path.trim(from: max(0, min(1, t * 1.25 - 0.25)), to: min(1, t * 1.25))
                        .stroke(accent, style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                        .opacity(phase > 0 && phase < 1 ? 1 : 0)
                }.frame(width: 23, height: 21)
                    .scaleEffect(1 + pulse * (active ? 0.22 : -0.18))
            }
        }.scaleEffect(1 + (active ? 0.20 : -0.15) * sin(phase * .pi))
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
            p.addCurve(to: CGPoint(x: w * 0.94, y: end), control1: CGPoint(x: w * 0.45, y: y), control2: CGPoint(x: w * 0.55, y: end))
            p.addLine(to: CGPoint(x: w * 0.76, y: end - h * 0.19))
            p.move(to: CGPoint(x: w * 0.94, y: end))
            p.addLine(to: CGPoint(x: w * 0.76, y: end + h * 0.19))
        } else if second {
            p.move(to: CGPoint(x: w, y: h * 0.52))
            p.addQuadCurve(to: CGPoint(x: w * 0.72, y: h * 0.76), control: CGPoint(x: w, y: h * 0.76))
            p.addLine(to: CGPoint(x: w * 0.06, y: h * 0.76))
            p.addLine(to: CGPoint(x: w * 0.24, y: h * 0.57))
            p.move(to: CGPoint(x: w * 0.06, y: h * 0.76))
            p.addLine(to: CGPoint(x: w * 0.24, y: h * 0.95))
        } else {
            p.move(to: CGPoint(x: 0, y: h * 0.48))
            p.addQuadCurve(to: CGPoint(x: w * 0.28, y: h * 0.24), control: CGPoint(x: 0, y: h * 0.24))
            p.addLine(to: CGPoint(x: w * 0.94, y: h * 0.24))
            p.addLine(to: CGPoint(x: w * 0.76, y: h * 0.05))
            p.move(to: CGPoint(x: w * 0.94, y: h * 0.24))
            p.addLine(to: CGPoint(x: w * 0.76, y: h * 0.43))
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
                phase = 0; scale = 1.4
                withAnimation(.easeOut(duration: 0.75)) { phase = 1 }
                withAnimation(.spring(response: 0.34, dampingFraction: 0.48)) { scale = 1 }
            } else {
                phase = 1; scale = 0.82
                withAnimation(.spring(response: 0.25, dampingFraction: 0.72)) { scale = 1 }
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
            for ring in 0..<2 {
                let t = max(0, min(1, phase * 1.2 - CGFloat(ring) * 0.16))
                let radius = 13 + 36 * t
                let rect = CGRect(x: size.width / 2 - radius, y: size.height / 2 - radius,
                                  width: radius * 2, height: radius * 2)
                context.stroke(Path(ellipseIn: rect), with: .color(accent.opacity(Double(1 - t) * 0.45)), lineWidth: 1)
            }
            for i in 0..<20 {
                let a = Double(i) * .pi / 10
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

// Only the real imported file extension controls this decoration.
extension SavedTrack {
    var offlineFormat: String { (filename as NSString).pathExtension.uppercased() }
}

struct OfflineCoverPlane: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.width * 0.47, y: 0))
        p.addLine(to: CGPoint(x: rect.width, y: 0))
        p.addLine(to: CGPoint(x: rect.width, y: rect.height))
        p.addLine(to: CGPoint(x: rect.width * 0.08, y: rect.height))
        p.closeSubpath()
        return p
    }
}

// Continuous drag position plus the real selected track. Never a static center pill.
struct OfflineCarouselIndicator: View {
    let count: Int
    let index: Int
    let drag: CGFloat
    let accent: Color
    var body: some View {
        let slots = max(1, min(5, count))
        let position = max(0, min(CGFloat(slots - 1), CGFloat(index % slots) - drag))
        let step: CGFloat = 17
        return ZStack(alignment: .leading) {
            HStack(spacing: 7) {
                ForEach(0..<slots, id: \.self) { _ in
                    Rectangle().fill(.white.opacity(0.18)).frame(width: 10, height: 3)
                }
            }
            Rectangle().fill(accent).frame(width: 15, height: 3)
                .offset(x: position * step - 2.5)
        }.frame(width: CGFloat(slots - 1) * step + 15, height: 5)
            .opacity(count > 1 ? 1 : 0)
            .accessibilityHidden(true)
    }
}

struct OfflineFLACBackdrop: View {
    let visible: Bool
    let accent: Color
    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                ForEach(0..<4, id: \.self) { index in
                    OfflineFLACRow(visible: visible, accent: accent, index: index)
                        .frame(height: geo.size.height * 0.235)
                }
            }.frame(width: geo.size.width * 0.56, height: geo.size.height, alignment: .leading)
                .padding(.leading, 8)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct OfflineFLACRow: View {
    let visible: Bool
    let accent: Color
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var offset: CGFloat = 1.12
    @State private var alpha: Double = 0
    @State private var exitStarted: Date?
    var body: some View {
        GeometryReader { geo in
            OfflineFLACOutline().stroke(accent, style: StrokeStyle(lineWidth: 1.2, lineJoin: .round))
                .frame(width: geo.size.width, height: geo.size.height * 0.82)
                .frame(maxHeight: .infinity)
                .offset(y: geo.size.height * offset)
                .opacity(alpha)
        }.clipped()
            .onAppear { if visible { update(true) } }
            .onChange(of: visible) { update($0) }
    }
    private func update(_ show: Bool) {
        if reduced { offset = show ? 0 : -1.12; alpha = show ? 0.8 : 0; return }
        if show {
            if let exitStarted, Date().timeIntervalSince(exitStarted) >= 0.42 + Double(index) * 0.055 {
                var reset = Transaction(animation: nil)
                reset.disablesAnimations = true
                withTransaction(reset) { offset = 1.12; alpha = 0 }
            }
            exitStarted = nil
        } else { exitStarted = Date() }
        let motion = show
            ? Animation.timingCurve(0.16, 1, 0.3, 1, duration: 0.53).delay(Double(index) * 0.085)
            : Animation.timingCurve(0.42, 0, 0.68, 1, duration: 0.42).delay(Double(index) * 0.055)
        withAnimation(motion) { offset = show ? 0 : -1.12; alpha = show ? 0.8 : 0 }
    }
}

private struct OfflineFLACOutline: Shape {
    private static let glyphPath: CGPath = {
        let font = CTFontCreateWithName("HelveticaNeue-BoldItalic" as CFString, 80, nil)
        var characters = Array("FLAC".utf16)
        let count = characters.count
        var glyphs = Array(repeating: CGGlyph(0), count: count)
        var advances = Array(repeating: CGSize.zero, count: count)
        CTFontGetGlyphsForCharacters(font, &characters, &glyphs, count)
        CTFontGetAdvancesForGlyphs(font, .horizontal, &glyphs, &advances, count)
        let result = CGMutablePath()
        var x: CGFloat = 0
        for i in 0..<count {
            if let glyph = CTFontCreatePathForGlyph(font, glyphs[i], nil) {
                result.addPath(glyph, transform: CGAffineTransform(translationX: x, y: 0))
            }
            x += advances[i].width
        }
        return result
    }()
    func path(in rect: CGRect) -> Path {
        let box = Self.glyphPath.boundingBoxOfPath
        guard box.width > 0, box.height > 0 else { return Path() }
        let scale = min(max(0, rect.width - 4) / box.width, max(0, rect.height - 4) / box.height)
        let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: -scale,
            tx: 2 - box.minX * scale, ty: (rect.height + box.height * scale) / 2 + box.minY * scale)
        return Path(Self.glyphPath).applying(transform)
    }
}
