import SwiftUI

struct WeeklyHours: View {
    let week: SpectrumWeek
    let theme: WeeklyTheme
    let motion: Bool
    let width: CGFloat
    let landscape: Bool
    @State var selected: Int? = nil

    private var small: Bool { width <= 365 }
    private var dayWidth: CGFloat { small ? 18 : 24 }

    var body: some View {
        let peak = week.peak
        let cell = selected ?? WeeklyHourGrid.initialIndex(grid: week.grid, peak: peak)
        let day = cell / 24
        let hour = cell % 24
        let point = WeeklyText.fullDays[day] + " · " + interval(hour)
        let time = WeeklyPlot.time(week.grid[day][hour])
        return VStack(alignment: .leading, spacing: 0) {
            theme.line.frame(height: 1)
            WeeklyPlot.heading(L10n.text("Weekly by hour"), theme: theme, width: width)
                .padding(.top, theme.glass ? 18 : 17)
            peakLabel(peak)
                .padding(.top, 8).padding(.bottom, 14)
            grid(cell)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.text("Weekly hourly listening"))
                .accessibilityValue(point + ", " + time)
                .accessibilityAdjustableAction { direction in
                    select(cell + (direction == .increment ? 1 : -1))
                }
                .accessibilityAction(named: Text(verbatim: L10n.text("Weekly next day"))) { select(cell + 24) }
                .accessibilityAction(named: Text(verbatim: L10n.text("Weekly previous day"))) { select(cell - 24) }
                .accessibilityIdentifier("weekly.heatmap")
                .id(week.start)
            HStack(spacing: 0) {
                ForEach([0, 6, 12, 18, 24], id: \.self) { hour in
                    if hour > 0 { Spacer(minLength: 0) }
                    Text(verbatim: String(format: "%02d", hour))
                }
            }
            .font(theme.font(10, .medium)).foregroundStyle(theme.muted)
            .frame(height: 13.5).padding(.leading, dayWidth + 4).padding(.top, 7)
            .accessibilityHidden(true)
            HStack(spacing: 4) {
                Text(verbatim: point).font(theme.font(12, .medium)).foregroundStyle(theme.muted)
                Spacer(minLength: 0)
                Text(verbatim: time).font(theme.font(12, .bold)).foregroundStyle(theme.ink)
            }
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            .frame(minHeight: 16).padding(.top, 11)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, theme.glass ? 16 : 0).padding(.bottom, theme.glass ? 16 : 0)
        .weeklyMaterial(theme, radius: theme.radius, fill: theme.glass ? theme.panel : .clear)
        .padding(.top, 16)
        .onChange(of: week.start) { _ in selected = nil }
    }

    private func interval(_ hour: Int) -> String {
        String(format: "%02d:00–%02d:00", hour, (hour + 1) % 24)
    }

    private func peakLabel(_ hour: Int) -> some View {
        let caption = week.hot[hour] > 0 ? interval(hour) + " · " + WeeklyText.time(week.hot[hour]) : "—"
        return HStack(spacing: 6) {
            Text(verbatim: L10n.text("Weekly peak hour"))
                .font(theme.font(small ? 11.5 : 13, .medium)).foregroundStyle(theme.muted)
            Spacer(minLength: 0)
            Text(verbatim: caption)
                .font(theme.font(small ? 11.5 : 13, .semibold)).foregroundStyle(theme.ink)
        }
        .lineLimit(1).minimumScaleFactor(0.72)
        .frame(minHeight: small ? 15 : 17)
        .accessibilityElement(children: .combine)
    }

    private func select(_ index: Int) {
        let next = min(WeeklyHourGrid.cellCount - 1, max(0, index))
        if selected != next { selected = next }
    }

    private func grid(_ selected: Int) -> some View {
        WeeklyGridLayout(labels: dayWidth + 4) {
            GeometryReader { geo in
                let metrics = WeeklyHourGrid(width: max(0, geo.size.width - dayWidth - 4))
                HStack(alignment: .top, spacing: 4) {
                    VStack(alignment: .leading, spacing: metrics.pitch - metrics.side) {
                        ForEach(0..<7, id: \.self) { d in
                            let active = selected / 24 == d
                            Text(verbatim: WeeklyText.days[d])
                                .font(theme.font(small ? 9 : 10, active ? .bold : .medium))
                                .foregroundStyle(active ? theme.ink : theme.muted)
                                .lineLimit(1).minimumScaleFactor(0.75)
                                .frame(width: dayWidth, height: metrics.side, alignment: .leading)
                        }
                    }
                    WeeklyCells(grid: week.grid, metrics: metrics, theme: theme, selected: selected, motion: motion)
                        .contentShape(Rectangle())
                        .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged {
                            select(metrics.index(at: $0.location))
                        })
                        .onContinuousHover { phase in
                            if case .active(let point) = phase { select(metrics.index(at: point)) }
                        }
                }
            }
        }
        .modifier(WeeklyHourKeys { select(selected + $0) })
    }
}

/// The grid's height follows the actual width left by the parent, including split view on iPad.
private struct WeeklyGridLayout: Layout {
    let labels: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 320
        return CGSize(width: width, height: WeeklyHourGrid(width: width - labels).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
}

private struct WeeklyHourKeys: ViewModifier {
    let move: (Int) -> Void
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 17, *) {
            content.focusable()
                .onKeyPress(.leftArrow) { move(-1); return .handled }
                .onKeyPress(.rightArrow) { move(1); return .handled }
                .onKeyPress(.upArrow) { move(-24); return .handled }
                .onKeyPress(.downArrow) { move(24); return .handled }
        } else { content }
    }
}

private struct WeeklyCells: View {
    let grid: [[Int]]
    let metrics: WeeklyHourGrid
    let theme: WeeklyTheme
    let selected: Int
    let motion: Bool
    @State private var visible = false

    var body: some View {
        let values = grid.flatMap { $0 }
        let maxValue = values.max() ?? 0
        let levels = values.map { WeeklyHourGrid.intensity($0, maximum: maxValue) }
        return WeeklyHourCanvas(levels: levels, metrics: metrics, theme: theme,
                                selected: selected, progress: visible || !motion ? 1 : 0)
            .animation(motion ? .linear(duration: WeeklyHourCanvas.duration) : nil, value: visible)
            .weeklyPlotVisible($visible)
    }
}

/// A single animation clock drives all 168 cells. Each cell has the same spring,
/// with a delay of 12 ms per column and 23 ms per day.
private struct WeeklyHourCanvas: View, Animatable {
    @Environment(\.weeklyAccent) private var accent
    let levels: [Double]
    let metrics: WeeklyHourGrid
    let theme: WeeklyTheme
    let selected: Int
    var progress: Double
    static let duration = 0.275 + 23 * 0.012 + 6 * 0.023
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let base = WeeklyPlot.color(theme.apple ? 0x312b34 : 0x272826)
        let radius: CGFloat = theme.glass ? 3 : 2
        return Canvas { context, _ in
            context.translateBy(x: 3, y: 3)
            for index in levels.indices {
                let position = step(index)
                var frame = metrics.rect(index)
                let height = frame.height * CGFloat(0.28 + 0.72 * position)
                frame.origin.y += (frame.height - height) / 2
                frame.size.height = height
                let path = Path(roundedRect: frame, cornerRadius: radius)
                context.opacity = min(1, 0.12 + 0.88 * position)
                context.fill(path, with: .color(base))
                if levels[index] > 0 {
                    context.fill(path, with: .color(accent.opacity(levels[index])))
                }
            }
            context.opacity = 1
            let marked = Path(roundedRect: metrics.rect(selected), cornerRadius: radius)
            context.stroke(marked, with: .color(.black.opacity(0.47)), lineWidth: 6)
            context.stroke(marked, with: .color(.white), lineWidth: 4)
            context.fill(marked, with: .color(base))
            context.fill(marked, with: .color(accent.opacity(levels[selected])))
        }
        .padding(-3) // Leave space for the outer focus ring.
    }

    private func step(_ i: Int) -> Double {
        if progress >= 1 { return 1 }
        let delay = 0.012 * Double(i % 24) + 0.023 * Double(i / 24)
        let t = min(1, max(0, (progress * Self.duration - delay) / 0.275))
        // Invert the x coordinate of cubic-bezier(.16, 1.22, .3, 1).
        var low = 0.0, high = 1.0
        for _ in 0..<10 {
            let m = (low + high) / 2
            let x = m * (0.48 + m * (-0.06 + 0.58 * m))
            if x < t { low = m } else { high = m }
        }
        let u = (low + high) / 2
        return u * (3.66 + u * (-4.32 + 1.66 * u))
    }
}
