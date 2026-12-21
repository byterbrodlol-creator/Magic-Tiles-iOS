import SwiftUI

enum WeeklyPlot {
    static func color(_ rgb: Int) -> Color {
        Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
              blue: Double(rgb & 255) / 255)
    }

    static func time(_ value: Int, hours: Bool = false) -> String {
        if hours { return WeeklyText.time(value) }
        let sign = value < 0 ? "−" : ""
        let formatted = abs(value).formatted(.number.locale(L10n.locale))
        return L10n.format("Weekly chart minutes", sign + formatted)
    }

    static func delta(_ value: Int) -> String {
        (value > 0 ? "+" : "") + time(value)
    }

    static func enter(_ duration: Double = 0.41, delay: Double = 0) -> Animation {
        .timingCurve(0.18, 0.86, 0.26, 1, duration: duration).delay(delay)
    }
    static func spring(_ duration: Double, delay: Double = 0) -> Animation {
        .timingCurve(0.16, 1.22, 0.3, 1, duration: duration).delay(delay)
    }

    static func heading(_ title: String, theme: WeeklyTheme, width: CGFloat) -> some View {
        let size: CGFloat = width <= 370 ? 19 : 22
        let slant = theme == .spectrum
        return Text(verbatim: slant ? title.uppercased() : title)
            .font(theme.font(size, slant ? .black : .bold, display: true))
            .tracking(size * (slant ? -0.036 : -0.034))
            .lineLimit(1).minimumScaleFactor(0.7)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(theme.ink)
            .padding(.leading, slant ? size * 0.05 : 0)
            .frame(height: size * 1.05)
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    @ViewBuilder func weeklyPlotVisible(_ visible: Binding<Bool>) -> some View {
        if #available(iOS 18, *) {
            onScrollVisibilityChange(threshold: 0.03) { if $0 { visible.wrappedValue = true } }
        } else {
            onAppear { visible.wrappedValue = true }
        }
    }

    @ViewBuilder func weeklyPlotArrows(_ action: @escaping (Int) -> Void) -> some View {
        if #available(iOS 17, *) {
            focusable()
                .onKeyPress(.leftArrow) { action(-1); return .handled }
                .onKeyPress(.rightArrow) { action(1); return .handled }
        } else { self }
    }
}

struct WeeklyPlotPress: ButtonStyle {
    let motion: Bool
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .scaleEffect(motion && pressed ? 0.964 : 1)
            .opacity(pressed && !motion ? 0.7 : 1)
            .animation(motion ? (pressed ? .easeOut(duration: 0.14) : WeeklyPlot.spring(0.26)) : nil,
                       value: pressed)
    }
}

/// One sliding marker drives both the chart selector and the ranking selector.
struct WeeklyPlotSegments: View {
    @Environment(\.weeklyAccent) private var accent
    let labels: [String]
    let selection: Int
    let theme: WeeklyTheme
    let icons: Bool
    let landscape: Bool
    let motion: Bool
    var choosingTheme = false
    let action: (Int) -> Void

    private var spectrum: Bool { theme == .spectrum }
    private var liquid: Bool { theme == .liquid }
    private var inset: CGFloat { icons ? 3 : (spectrum ? 4 : liquid ? 5 : 3) }
    private var height: CGFloat { icons ? 34 : (spectrum ? (landscape ? 36 : 44) : 40) }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(labels.indices, id: \.self) { i in
                Button { action(i) } label: {
                    label(i)
                        .foregroundStyle(ink(i))
                        .frame(maxWidth: .infinity).frame(height: max(44, height))
                        .contentShape(Rectangle())
                }
                .buttonStyle(WeeklyPlotPress(motion: motion))
                .disabled(choosingTheme && i == 2 && !MusicAppearance.liquid.supported)
                .opacity(choosingTheme && i == 2 && !MusicAppearance.liquid.supported ? 0.5 : 1)
                .accessibilityLabel(labels[i])
                .accessibilityAddTraits(i == selection ? .isSelected : [])
            }
        }
        .frame(height: height)
        .background {
            GeometryReader { geo in
                let slot = geo.size.width / CGFloat(labels.count)
                marker(slot)
                    .frame(width: slot)
                    .offset(x: CGFloat(selection) * slot)
                    .animation(motion ? .timingCurve(0.16, 1.35, 0.32, 1, duration: 0.31) : nil,
                               value: selection)
            }
        }
        .padding(inset)
        .weeklyMaterial(theme, radius: spectrum ? 0 : liquid ? 100 : 11,
                         fill: spectrum ? theme.panel : WeeklyPlot.color(0x242426))
        .weeklyPlotArrows { action(max(0, min(labels.count - 1, selection + $0))) }
    }

    @ViewBuilder private func label(_ i: Int) -> some View {
        if icons {
            WeeklyChartGlyph(index: i, liquid: liquid)
                .stroke(style: StrokeStyle(lineWidth: i == 1 ? 1.425 : 1.5, lineCap: .round, lineJoin: .round))
                .frame(width: 19, height: 19)
        } else {
            Text(verbatim: labels[i])
                .font(theme.font(landscape ? 12 : 13, spectrum || i == selection ? .semibold : .medium))
                .tracking(-0.15).lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private func ink(_ i: Int) -> Color {
        if i != selection { return spectrum || icons ? theme.muted : WeeklyPlot.color(0xeeeef0) }
        if spectrum { return SpectrumStyle.ink(accent) }
        return liquid && icons ? WeeklyPlot.color(0xff9fb2) : .white
    }

    @ViewBuilder private func marker(_ slot: CGFloat) -> some View {
        if spectrum {
            let slant = 0.08 * slot / height
            SpectrumSlant(left: selection == 0 ? 0 : slant,
                          right: selection == labels.count - 1 ? 0 : slant)
                .fill(choosingTheme ? Color.white : accent)
        } else if liquid {
            Capsule()
                .fill(LinearGradient(colors: [.white.opacity(0.27), .white.opacity(0.14)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Capsule().strokeBorder(.white.opacity(0.27), lineWidth: 0.7))
                .shadow(color: .black.opacity(0.07), radius: 4, y: 3)
        } else {
            RoundedRectangle(cornerRadius: 9)
                .fill(WeeklyPlot.color(icons ? 0x56565c : 0x56565b))
                .shadow(color: .black.opacity(0.26), radius: 2.5, y: 1)
        }
    }
}

private struct WeeklyChartGlyph: Shape {
    let index: Int
    let liquid: Bool

    func path(in rect: CGRect) -> Path {
        var p = Path()
        switch index {
        case 0 where liquid:
            p.move(to: CGPoint(x: 3, y: 17))
            p.addLine(to: CGPoint(x: 8, y: 10))
            p.addLine(to: CGPoint(x: 14, y: 14))
            p.addLine(to: CGPoint(x: 21, y: 4))
            p.move(to: CGPoint(x: 3, y: 21))
            p.addLine(to: CGPoint(x: 21, y: 21))
        case 0:
            for i in 0..<3 {
                p.addRect(CGRect(x: 3 + i * 8, y: 9 - i * 3, width: 3, height: 10 + i * 3))
            }
        case 1:
            let center = CGPoint(x: 12, y: 12)
            p.addArc(center: center, radius: 9.8, startAngle: .degrees(-102),
                     endAngle: .degrees(-348), clockwise: true)
            p.addArc(center: center, radius: 3.65, startAngle: .degrees(33),
                     endAngle: .degrees(237), clockwise: false)
            p.closeSubpath()
            p.move(to: CGPoint(x: 14, y: 2.4))
            p.addLine(to: CGPoint(x: 14, y: 9))
            p.addLine(to: CGPoint(x: 15, y: 10))
            p.addLine(to: CGPoint(x: 21.6, y: 10))
            p.addArc(center: center, radius: 9.8, startAngle: .degrees(-12),
                     endAngle: .degrees(-78), clockwise: true)
            p.closeSubpath()
        default:
            p.addRect(CGRect(x: 3, y: 4, width: 18, height: 16))
            for y: CGFloat in [9, 14] {
                p.move(to: CGPoint(x: 3, y: y))
                p.addLine(to: CGPoint(x: 21, y: y))
            }
            p.move(to: CGPoint(x: 10, y: 4))
            p.addLine(to: CGPoint(x: 10, y: 20))
        }
        return p.applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24))
    }
}
