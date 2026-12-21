import SwiftUI

struct WeeklyHandle: View {
    let theme: WeeklyTheme
    let motion: Bool
    let pressed: Bool
    let raised: Bool
    @State private var hint = false

    var body: some View {
        ZStack(alignment: .top) {
            Group {
                if raised { Capsule().fill(.white.opacity(0.91)).frame(width: theme.apple ? 96 : 74, height: 22).offset(y: 17) }
                else {
                    WeeklyTabShape(theme: theme)
                        .fill(LinearGradient(colors: [.white, theme.glass ? Color(white: 0.94) : .white],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(width: theme.apple ? 132 : 148, height: 45)
                }
            }
            .scaleEffect(x: pressed ? 1.045 : 1, y: pressed ? 1.12 : hint ? 1.145 : 1, anchor: .top)
            .shadow(color: .black.opacity(theme.glass || raised ? 0.22 : 0), radius: 8, y: 3)
            HStack(spacing: 7) {
                Image(systemName: "waveform").font(.system(size: 14, weight: .semibold))
                Text(L10n.text("Recap")).textCase(theme.apple ? nil : .uppercase)
                    .font(theme.apple ? .system(size: 14, weight: .bold) : .custom("AvenirNext-Heavy", fixedSize: 14))
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
            }.offset(y: hint ? 12 : 7).opacity(raised ? 0 : 1)
            Capsule().frame(width: pressed ? 46 : raised ? 33 : 35, height: 3)
                .offset(y: raised ? 26 : pressed ? 34 : hint ? 37 : 32).opacity(0.65)
        }
        .foregroundStyle(Color(white: 0.075)).frame(width: 148, height: 48, alignment: .top)
        .contentShape(Rectangle())
        .animation(motion ? .spring(response: 0.28, dampingFraction: 0.8) : nil, value: pressed)
        .animation(motion ? .easeOut(duration: 0.18) : nil, value: raised)
        .task(id: motion) {
            guard motion else { hint = false; return }
            try? await Task.sleep(nanoseconds: 450_000_000)
            for _ in 0..<2 {
                guard !Task.isCancelled, !pressed, !raised else { return }
                withAnimation(.easeOut(duration: 0.285)) { hint = true }
                try? await Task.sleep(nanoseconds: 285_000_000)
                withAnimation(.easeInOut(duration: 0.31)) { hint = false }
                try? await Task.sleep(nanoseconds: 855_000_000)
            }
        }
    }
}

private struct WeeklyTabShape: Shape {
    let theme: WeeklyTheme
    func path(in r: CGRect) -> Path {
        if theme.apple {
            let radius: CGFloat = theme.glass ? 26 : 20
            return Path(UIBezierPath(roundedRect: r, byRoundingCorners: [.bottomLeft, .bottomRight],
                                     cornerRadii: CGSize(width: radius, height: radius)).cgPath)
        }
        return Path { p in
            p.move(to: .zero)
            p.addLine(to: CGPoint(x: r.width, y: 0))
            p.addLine(to: CGPoint(x: r.width * 0.88, y: r.height))
            p.addLine(to: CGPoint(x: r.width * 0.12, y: r.height))
            p.closeSubpath()
        }
    }
}

struct WeeklyBanner: View {
    let profile: AccountProfile?
    let theme: WeeklyTheme
    let height: CGFloat
    let open: (CGRect) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage(WeeklyPreference.motion) private var animate = true
    @State private var origin: CGRect = .zero
    private var classic: Bool { theme == .classic }
    private var bannerHeight: CGFloat {
        if height < 510 { return 136 }
        if height <= 700 { return 155 }
        if classic { return 144 }
        return theme.glass ? min(203, max(164, height * 0.22)) : min(205, max(168, height * 0.245))
    }

    var body: some View {
        Button { open(origin) } label: {
            GeometryReader { geo in
                let size = classic ? max(66, min(89, geo.size.width * 0.21)) : max(80, min(103, geo.size.width * 0.26))
                HStack(spacing: classic ? 15 : 10) {
                    if classic { face(size) }
                    copy
                    Spacer(minLength: 0)
                    if classic { Image(systemName: "chevron.right").foregroundStyle(theme.muted) }
                    else { face(size) }
                }
                .padding(.horizontal, theme.glass ? 22 : 18)
                .frame(width: geo.size.width, height: geo.size.height)
                .background {
                    if classic { Color(white: 0.085) }
                    else {
                        LinearGradient(colors: [Color(white: 0.235), Color(white: 0.10), Color(white: 0.017), Color(white: 0.035)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                        WeeklyStars(moving: animate && !reduced)
                    }
                }
            }
            .frame(height: bannerHeight)
            .clipShape(RoundedRectangle(cornerRadius: theme.glass ? 32 : theme.radius))
            .overlay(RoundedRectangle(cornerRadius: theme.glass ? 32 : theme.radius).strokeBorder(.white.opacity(classic ? 0 : 0.22)))
            .foregroundStyle(.white).contentShape(Rectangle())
        }.buttonStyle(.plain)
        .weeklyBanner()
    }

    private func face(_ size: CGFloat) -> some View {
        ProfileAvatar(symbol: profile?.avatar ?? "music.note", jpeg: profile?.avatarJpeg, size: size - 8,
                      nickname: profile?.nickname, accountID: profile?.id)
            .padding(4).overlay(Circle().strokeBorder(.white, lineWidth: classic ? 0 : 2))
            .background(GeometryReader { proxy in
                let rect = proxy.frame(in: .global)
                Color.clear.onAppear { origin = rect }.onChange(of: rect) { origin = $0 }
            })
            .weeklyFace()
    }

    private var copy: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !theme.apple {
                Text(L10n.text("Player profile").uppercased()).font(.system(size: 10, weight: .bold))
                    .tracking(1.65).padding(.bottom, 13)
            }
            Text(profile?.nickname ?? L10n.text("Profile"))
                .font(theme.apple ? .system(size: classic ? 26 : 31, weight: .bold) : .custom("AvenirNext-Heavy", fixedSize: 32))
                .tracking(-1.1)
            if let profile {
                Text(verbatim: "@" + profile.username).foregroundStyle(theme.muted)
                    .font(.system(size: 13)).padding(.top, 8)
            }
            HStack(spacing: 6) {
                Text(L10n.text("My profile"))
                if !classic { Image(systemName: "arrow.up.right") }
            }.font(.system(size: 13, weight: .semibold))
                .foregroundStyle(classic ? theme.accent : .white).padding(.top, 14)
        }.lineLimit(1).minimumScaleFactor(0.63)
    }
}

private struct WeeklyStars: View {
    let moving: Bool
    @State private var born = Date()
    private static let stars: [[Double]] = {
        var seed: UInt32 = 305
        func sample() -> Double {
            seed = seed &* 1664525 &+ 1013904223
            return Double(seed) / 4294967296
        }
        return (0..<36).map { _ in [sample(), sample(), sample(), sample(), sample()] }
    }()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1/30, paused: !moving)) { context in
            let time = moving ? context.date.timeIntervalSince(born) : 0
            Canvas { canvas, size in
                let breath = 0.5 - cos(time * .pi / 13) * 0.5
                var orbit = canvas
                orbit.translateBy(x: size.width * (0.72 + 0.01 * breath), y: size.height * (0.61 + 0.07 * breath))
                orbit.rotate(by: .degrees(-7 * breath))
                orbit.scaleBy(x: 1 + 0.09 * breath, y: 1 + 0.09 * breath)
                func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                    CGPoint(x: (x / 370 - 0.72) * size.width, y: (y / 200 - 0.61) * size.height)
                }
                for n in 0..<13 {
                    let i = CGFloat(n)
                    var curve = Path()
                    curve.move(to: pt(75, 219 + i * 2))
                    curve.addCurve(to: pt(396, 9 + i * 3), control1: pt(178, 100 - i * 3), control2: pt(244, 247 - i * 6))
                    orbit.stroke(curve, with: .color(.white.opacity(0.72 * (0.06 + Double(n) * 0.011))), lineWidth: 0.7)
                }
                for (i, a) in Self.stars.enumerated() {
                    let p = (1 - cos(.pi * (time + 6 * a[4]) / (3 + 5 * a[3]))) / 2
                    let ray = i.isMultiple(of: 8)
                    let d = (ray ? a[2] * 7 + 5 : a[2] * 1.8 + 0.65) * (0.8 + 0.43 * p)
                    let rect = CGRect(x: (a[0] * 0.74 + 0.24) * size.width + 10 * p - 4,
                                      y: a[1] * 0.97 * size.height + 6 - 14 * p, width: d, height: d)
                    var path = Path(ellipseIn: rect)
                    if ray {
                        path = Path()
                        for n in 0..<8 {
                            let angle = Double(n) * .pi / 4
                            let r = n.isMultiple(of: 2) ? d / 2 : d / 9
                            let point = CGPoint(x: rect.midX + cos(angle) * r, y: rect.midY + sin(angle) * r)
                            if n == 0 { path.move(to: point) } else { path.addLine(to: point) }
                        }
                        path.closeSubpath()
                    }
                    canvas.fill(path, with: .color(.white.opacity(0.14 + 0.76 * sin(p * 2.5))))
                }
            }
        }.accessibilityHidden(true)
    }
}
