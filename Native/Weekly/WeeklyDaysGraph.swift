import SwiftUI
import UIKit

struct WeeklyDayGraph: View {
    @Environment(\.weeklyAccent) private var accent
    let week: SpectrumWeek
    let previous: SpectrumWeek
    let theme: WeeklyTheme
    @Binding var day: Int
    let compare: Bool
    let hours: Bool
    let motion: Bool
    @State private var entered = false

    private var liquid: Bool { theme == .liquid }
    private var maximum: CGFloat {
        let prior = compare ? previous.minutes.max() ?? 0 : 0
        return CGFloat(max(1, week.minutes.max() ?? 0, prior)) * 1.12
    }

    var body: some View {
        let scale = maximum
        return VStack(spacing: 8) {
            GeometryReader { geo in
                let columnWidth = geo.size.width / 7
                ZStack(alignment: .top) {
                    grid
                    if liquid { trend(scale) }
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { i in
                            column(i, width: columnWidth, scale: scale)
                        }
                    }
                }
                .contentShape(Rectangle())
                .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { gesture in
                    let delta = gesture.translation
                    guard abs(delta.width) > abs(delta.height), columnWidth > 0 else { return }
                    day = max(0, min(6, Int(gesture.location.x / columnWidth)))
                })
            }
            .frame(height: 150)
            if compare { legend }
        }
        .onAppear { entered = true }
    }

    private var grid: some View {
        VStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { _ in
                theme.line.frame(height: 1)
                Spacer(minLength: 0)
            }
            theme.line.frame(height: 1)
        }
        .frame(height: 121)
        .accessibilityHidden(true)
    }

    private func trend(_ maximum: CGFloat) -> some View {
        let curve = WeeklyDayTrend(minutes: week.minutes, maximum: maximum)
        let wash = WeeklyPlot.color(0xff587d)
        return ZStack {
            WeeklyDayTrend(minutes: week.minutes, maximum: maximum, closed: true)
                .fill(LinearGradient(colors: [wash.opacity(0.49), wash.opacity(0.02)],
                                     startPoint: .top, endPoint: .bottom))
            if compare {
                WeeklyDayTrend(minutes: previous.minutes, maximum: maximum)
                    .stroke(.white.opacity(0.72), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [3, 5]))
            }
            curve.trim(from: 0, to: entered || !motion ? 1 : 0)
                .stroke(accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .animation(motion ? WeeklyPlot.enter(0.62, delay: 0.02) : nil, value: entered)
        }
        .frame(height: 121)
        .accessibilityHidden(true)
    }

    private func column(_ i: Int, width: CGFloat, scale: CGFloat) -> some View {
        let selected = day == i
        let now = CGFloat(week.minutes[i]) * 121 / scale
        let last = CGFloat(previous.minutes[i]) * 121 / scale
        let value = WeeklyPlot.time(week.minutes[i], hours: hours)
        let change = compare ? ", " + WeeklyPlot.delta(week.minutes[i] - previous.minutes[i]) : ""
        return Button { day = i } label: {
            VStack(spacing: 0) {
                ZStack(alignment: .bottom) {
                    Color.clear
                    if liquid {
                        dot(i, height: now, selected: selected)
                    } else {
                        bars(i, width: width, height: now, last: last, selected: selected)
                    }
                }
                .frame(width: width, height: 121)
                Text(verbatim: WeeklyText.days[i])
                    .font(theme.font(11, selected ? .heavy : .semibold))
                    .foregroundStyle(selected ? accent : theme.muted)
                    .frame(width: width, height: 29)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(WeeklyText.fullDays[i] + ", " + value + change)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private func bars(_ i: Int, width: CGFloat, height: CGFloat, last: CGFloat, selected: Bool) -> some View {
        WeeklyColumn(spectrum: theme == .spectrum)
            .fill(accent)
            .frame(width: width * (theme == .spectrum ? 0.58 : 0.55), height: height)
            .opacity(selected ? 1 : 0.48)
            .animation(motion ? .easeInOut(duration: 0.24) : nil, value: selected)
            .modifier(WeeklyBarPulse(active: selected, motion: motion))
            .scaleEffect(x: 1, y: entered || !motion ? 1 : 0.025, anchor: .bottom)
            .animation(motion ? WeeklyPlot.spring(0.49, delay: 0.035 * Double(i)) : nil, value: entered)
        if compare {
            Rectangle().fill(.white).frame(width: width * 0.72, height: 2)
                .shadow(color: .black.opacity(0.33), radius: 1.5, y: 1)
                .opacity(entered || !motion ? 1 : 0)
                .offset(y: -last + (entered || !motion ? 0 : 10))
                .animation(motion ? WeeklyPlot.enter(delay: 0.08 + 0.025 * Double(i)) : nil, value: entered)
        }
    }

    private func dot(_ i: Int, height: CGFloat, selected: Bool) -> some View {
        let size: CGFloat = selected ? 13 : 7
        return ZStack(alignment: .bottom) {
            if selected {
                Rectangle().fill(.white.opacity(0.38))
                    .frame(width: 1, height: max(1, height - 12))
            }
            Circle()
                .fill(selected ? .white : accent)
                .frame(width: size, height: size)
                .background {
                    Circle().fill(selected ? accent : WeeklyPlot.color(0x09090d))
                        .padding(selected ? -3 : -2)
                    if selected { Circle().fill(WeeklyPlot.color(0xff4568).opacity(0.2)).padding(-9) }
                }
                .offset(y: -height + size / 2)
        }
        .animation(motion ? .easeOut(duration: 0.22) : nil, value: selected)
        .opacity(entered || !motion ? 1 : 0)
        .animation(motion ? WeeklyPlot.enter(0.22, delay: Double(i) * 0.06) : nil, value: entered)
    }

    private var legend: some View {
        HStack(spacing: 18) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: theme == .spectrum ? 0 : 2)
                    .fill(accent).frame(width: liquid ? 12 : 8, height: liquid ? 3 : 8)
                Text(verbatim: L10n.text("Weekly this week"))
            }
            HStack(spacing: 6) {
                if liquid {
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: 1))
                        p.addLine(to: CGPoint(x: 12, y: 1))
                    }.stroke(.white, style: StrokeStyle(lineWidth: 1, dash: [3, 2])).frame(width: 12, height: 2)
                } else {
                    Rectangle().fill(.white).frame(width: 13, height: 2)
                }
                Text(verbatim: L10n.text("Weekly last week"))
            }
        }
        .frame(height: 15).font(theme.font(11, .medium)).foregroundStyle(theme.muted)
    }
}

private struct WeeklyBarPulse: ViewModifier {
    let active: Bool
    let motion: Bool
    @State private var raised = true

    func body(content: Content) -> some View {
        content.scaleEffect(x: 1, y: raised || !motion ? 1 : 0.9, anchor: .bottom)
            .onChange(of: active) { selected in
                guard selected, motion else { return }
                raised = false
                DispatchQueue.main.async { withAnimation(WeeklyPlot.spring(0.24)) { raised = true } }
            }
    }
}

private struct WeeklyColumn: Shape {
    let spectrum: Bool
    func path(in rect: CGRect) -> Path {
        if !spectrum {
            return Path(UIBezierPath(roundedRect: rect, byRoundingCorners: [.topLeft, .topRight],
                                     cornerRadii: CGSize(width: 6, height: 6)).cgPath)
        }
        var bars = Path()
        for y in stride(from: rect.maxY, to: rect.minY, by: -7) {
            let h = min(y - rect.minY, 5)
            bars.addRect(CGRect(x: rect.minX, y: y - h, width: rect.width, height: h))
        }
        return bars
    }
}

private struct WeeklyDayTrend: Shape {
    let minutes: [Int]
    let maximum: CGFloat
    var closed = false

    func path(in rect: CGRect) -> Path {
        let pitch = rect.width / 7
        var p = Path()
        var y = rect.maxY
        for (i, value) in minutes.enumerated() {
            let x = rect.minX + CGFloat(i) * pitch
            let nextY = rect.maxY - rect.height * CGFloat(value) / maximum
            let next = CGPoint(x: x + pitch / 2, y: nextY)
            if i == 0 { p.move(to: next) }
            else {
                p.addCurve(to: next, control1: CGPoint(x: x, y: y), control2: CGPoint(x: x, y: nextY))
            }
            y = nextY
        }
        if closed {
            p.addLine(to: CGPoint(x: rect.maxX - pitch / 2, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX + pitch / 2, y: rect.maxY))
            p.closeSubpath()
        }
        return p
    }
}
