import SwiftUI

struct WeeklyDays: View {
    @Environment(\.weeklyAccent) private var accent
    let week: SpectrumWeek
    let previous: SpectrumWeek
    let theme: WeeklyTheme
    @Binding var day: Int
    let compare: Bool
    let hours: Bool
    let motion: Bool
    let width: CGFloat
    let landscape: Bool
    @State var mode: Int = 1

    private var spectrum: Bool { theme == .spectrum }
    private var liquid: Bool { theme == .liquid }
    private var small: Bool { width <= 365 || (landscape && width <= 706) }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                WeeklyPlot.heading(L10n.text("Weekly by day"), theme: theme, width: width)
                Spacer(minLength: 0)
                WeeklyPlotSegments(labels: [L10n.text("Weekly graph"), L10n.text("Weekly ring"),
                                             L10n.text("Weekly table")],
                                   selection: mode, theme: theme, icons: true,
                                   landscape: landscape, motion: motion) { mode = $0 }
                    .frame(width: small ? 133 : 144)
                    .accessibilityIdentifier("weekly.chart.mode")
            }
            Group {
                if mode == 2 {
                    WeeklyDayTable(week: week, previous: previous, day: $day, theme: theme,
                                   hours: hours, compare: compare, motion: motion)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        selectedDayLabel
                        if mode == 1 {
                            WeeklyDayRing(week: week, theme: theme, day: $day, hours: hours, motion: motion,
                                          width: width, landscape: landscape, small: small)
                                .padding(.top, 9)
                        } else {
                            WeeklyDayGraph(week: week, previous: previous, theme: theme, day: $day,
                                          compare: compare, hours: hours, motion: motion)
                                .padding(.top, 12)
                        }
                    }
                }
            }
            .id(week.start)
            .weeklyPlotArrows { day = max(0, min(6, day + $0)) }
        }
        .padding(.top, spectrum ? 0 : liquid ? 11 : 10)
        .padding([.horizontal, .bottom], spectrum ? 0 : liquid ? 16 : 15)
        .weeklyMaterial(theme, radius: theme.radius, fill: spectrum ? .clear : theme.panel)
        .padding(.top, spectrum ? 23 : liquid ? 16 : 14)
    }

    private var hint: String {
        guard let leader = week.track.max(by: { $0.byDay[day] < $1.byDay[day] }),
              leader.byDay[day] > 0 else { return "—" }
        let prefix = week.best == day ? L10n.text("Weekly day peak") + " · " : ""
        return prefix + leader.name + (leader.sub.isEmpty ? "" : " — " + leader.sub)
    }

    private var selectedDayLabel: some View {
        let minutes = week.minutes[day]
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(verbatim: WeeklyText.fullDays[day])
                    .font(theme.font(width <= 370 ? 13 : 15, .bold)).tracking(-0.3)
                    .foregroundStyle(theme.ink)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Text(verbatim: WeeklyPlot.time(minutes, hours: hours))
                        .font(theme.font(13, .bold)).foregroundStyle(accent)
                    if compare {
                        let delta = minutes - previous.minutes[day]
                        Text(verbatim: "(\(WeeklyPlot.delta(delta)))")
                            .font(theme.font(11, .regular)).foregroundStyle(theme.muted)
                    }
                }
            }.frame(minHeight: 23).lineLimit(1).minimumScaleFactor(0.7)
            ZStack(alignment: .leading) {
                Text(verbatim: hint)
                    .font(theme.font(12, .medium)).tracking(-0.1).foregroundStyle(theme.muted)
                    .frame(minHeight: 20, alignment: .topLeading)
                    .fixedSize(horizontal: false, vertical: true)
                    .id(day)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 4)),
                                            removal: .identity))
            }
            .animation(motion ? WeeklyPlot.enter() : nil, value: day)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct WeeklyDayTable: View {
    @Environment(\.weeklyAccent) private var accent
    let week: SpectrumWeek
    let previous: SpectrumWeek
    @Binding var day: Int
    let theme: WeeklyTheme
    let hours: Bool
    let compare: Bool
    let motion: Bool
    @State private var entered = false

    var body: some View {
        VStack(spacing: 0) {
            row(L10n.text("Weekly day"), L10n.text("Weekly time"), L10n.text("Weekly starts"),
                L10n.text("Weekly difference"))
                .font(theme.font(11, .semibold)).tracking(0.1).foregroundStyle(theme.muted)
                .frame(height: 45).accessibilityAddTraits(.isHeader)
            ForEach(0..<7, id: \.self) { i in
                Button { day = i } label: {
                    row(WeeklyText.days[i], WeeklyPlot.time(week.minutes[i], hours: hours),
                        String(week.dayPlays[i]), WeeklyPlot.delta(week.minutes[i] - previous.minutes[i]))
                        .font(theme.font(13, .medium))
                        .foregroundStyle(day == i ? accent : theme.ink)
                        .frame(height: 41).contentShape(Rectangle())
                        .overlay(alignment: .top) { theme.line.frame(height: 1) }
                }
                .buttonStyle(WeeklyPlotPress(motion: motion))
                .accessibilityLabel(dayDescription(i))
                .accessibilityAddTraits(day == i ? .isSelected : [])
                .offset(y: entered || !motion ? 0 : 6)
                .opacity(entered || !motion ? 1 : 0)
                .animation(motion ? WeeklyPlot.enter(delay: Double(i) * 0.026) : nil, value: entered)
            }
            row(L10n.text("Weekly total"), WeeklyPlot.time(week.total, hours: hours),
                String(week.count), WeeklyPlot.delta(week.total - previous.total))
                .font(theme.font(13, .bold)).foregroundStyle(theme.ink)
                .frame(height: 42)
                .overlay(alignment: .top) { theme.line.frame(height: 1) }
                .accessibilityElement(children: .combine)
        }
        .monospacedDigit()
        .onAppear { entered = true }
    }

    private func dayDescription(_ i: Int) -> String {
        let value = WeeklyPlot.time(week.minutes[i], hours: hours)
        let count = L10n.format("Weekly plays value", Int64(week.dayPlays[i]))
        var details = [WeeklyText.fullDays[i], value, count]
        if compare { details.append(WeeklyPlot.delta(week.minutes[i] - previous.minutes[i])) }
        return details.joined(separator: ", ")
    }

    private func row(_ title: String, _ time: String, _ count: String, _ difference: String) -> some View {
        GeometryReader { geo in
            let first = geo.size.width * 0.16
            let number = (geo.size.width - first) / (compare ? 3 : 2)
            HStack(spacing: 0) {
                Text(verbatim: title).frame(width: first, alignment: .leading)
                Text(verbatim: time).frame(width: number, alignment: .trailing)
                Text(verbatim: count).frame(width: number, alignment: .trailing)
                if compare {
                    Text(verbatim: difference).padding(.leading, 4)
                        .frame(width: number, alignment: .trailing)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.6).frame(height: geo.size.height)
        }
    }
}

private struct WeeklyDayRing: View {
    @Environment(\.weeklyAccent) private var accent
    let week: SpectrumWeek
    let theme: WeeklyTheme
    @Binding var day: Int
    let hours: Bool
    let motion: Bool
    let width: CGFloat
    let landscape: Bool
    let small: Bool
    @State private var entered = false

    private var colors: [Color] {
        let rgb = theme == .spectrum
            ? [0xf3cc8f, 0xf493a9, 0xccabfb, 0x9ab8ff, 0x76d5dc, 0xdcf8a5, 0x86d9a5]
            : [0xffa076, 0xf5ce78, 0x63d9bd, 0x65baff, 0xa39bff, 0xff5377, 0xfb93ca]
        var palette = rgb.map(WeeklyPlot.color)
        if theme == .spectrum { palette[5] = accent }
        return palette
    }

    private var numberSize: CGFloat {
        if landscape { return max(18, min(28, width * 0.0355)) }
        return small ? 21 : max(23, min(31, width * 0.07))
    }

    private func share(_ slice: WeeklyRingScale.Slice) -> String {
        slice.percent.formatted(.number.precision(.fractionLength(0...1)).locale(L10n.locale)) + "%"
    }

    var body: some View {
        let scale = WeeklyRingScale(seconds: week.daySeconds, minutes: week.minutes)
        let palette = colors
        let gap: CGFloat = small ? 7 : 12
        let height: CGFloat = small ? 182 : 203
        return GeometryReader { geo in
            let available = max(0, geo.size.width - gap)
            let keyWidth = min(available, max(small ? 100 : 114, available / 2.38))
            let side = min(214, available - keyWidth)
            HStack(spacing: gap) {
                ring(scale, palette: palette, side: side)
                    .frame(width: side, height: side)
                    .frame(width: available - keyWidth)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
                VStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { i in
                        key(i, swatch: palette[i], percent: share(scale.slices[i]))
                            .opacity(entered || !motion ? 1 : 0)
                            .offset(y: entered || !motion ? 0 : 5)
                            .animation(motion ? WeeklyPlot.enter(delay: 0.032 * Double(i)) : nil, value: entered)
                    }
                }.frame(width: keyWidth)
            }.frame(height: geo.size.height)
        }
        .frame(height: max(height, min(214, (width - (theme == .spectrum ? 32 : 68) - gap) * 1.38 / 2.38)))
        .onAppear { entered = true }
    }

    private func ring(_ scale: WeeklyRingScale, palette: [Color], side: CGFloat) -> some View {
        let unit = side / 200
        return ZStack {
            if scale.empty {
                Circle().stroke(theme.line, lineWidth: 23 * unit).frame(width: 158 * unit, height: 158 * unit)
            }
            ForEach(0..<7, id: \.self) { i in
                let slice = scale.slices[i]
                let selected = day == i
                let shift = selected ? 4 * unit : 0
                WeeklyArc(slice: slice)
                    .trim(from: 0, to: entered || !motion ? 1 : 0)
                    .stroke(palette[i], lineWidth: (selected ? 30 : 23) * unit)
                    .opacity(selected ? 1 : 0.83)
                    .offset(x: shift * CGFloat(sin(slice.center)), y: -shift * CGFloat(cos(slice.center)))
                    .animation(motion ? .timingCurve(0.16, 1.35, 0.32, 1, duration: 0.35) : nil, value: day)
                    .animation(motion ? WeeklyPlot.enter(0.405, delay: Double(i) * 0.046) : nil, value: entered)
            }
            VStack(spacing: 4) {
                Text(verbatim: share(scale.slices[day]))
                    .font(theme.font(numberSize, theme == .spectrum ? .black : .bold))
                    .italic(theme == .spectrum).monospacedDigit().tracking(-0.86)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .id(day)
                    .transition(.scale(scale: 0.89).combined(with: .opacity))
                Text(verbatim: L10n.text("Weekly share caption"))
                    .font(theme.font(small ? 10.5 : 12, .medium))
                    .foregroundStyle(theme.muted).lineLimit(1).minimumScaleFactor(0.7)
            }
            .animation(motion ? WeeklyPlot.spring(0.315) : nil, value: day)
            .frame(width: side * 0.59)
            .opacity(entered || !motion ? 1 : 0)
            .offset(y: entered || !motion ? 0 : 4)
            .animation(motion ? WeeklyPlot.enter(delay: 0.14) : nil, value: entered)
        }
        .frame(width: side, height: side)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged {
            if let picked = scale.day(at: $0.location, side: side), picked != day { day = picked }
        })
    }

    private func key(_ i: Int, swatch: Color, percent: String) -> some View {
        let selected = day == i
        let corner: CGFloat = theme == .spectrum ? 0 : theme == .classic ? 8 : 24
        let mark = RoundedRectangle(cornerRadius: theme == .spectrum ? 0 : 5)
        let time = WeeklyPlot.time(week.minutes[i], hours: hours)
        return Button { day = i } label: {
            HStack(spacing: 0) {
                mark.fill(swatch)
                    .frame(width: small ? 7 : 9, height: small ? 7 : 9)
                    .overlay {
                        if selected {
                            mark.inset(by: -1).stroke(theme.base, lineWidth: 2)
                            mark.inset(by: -2.5).stroke(swatch, lineWidth: 1)
                        }
                    }
                    .transformEffect(CGAffineTransform(a: 1, b: 0, c: theme == .spectrum ? -0.158 : 0, d: 1,
                                                       tx: theme == .spectrum ? 0.7 : 0, ty: 0))
                    .padding(.trailing, small ? 6 : 8)
                Text(verbatim: WeeklyText.days[i])
                    .font(theme.font(small ? 12 : 13, .medium))
                    .foregroundStyle(selected ? .white : theme.muted)
                Spacer(minLength: 2)
                Text(verbatim: time)
                    .font(theme.font(small ? 11.5 : 12.5, selected ? .bold : .semibold))
                    .foregroundStyle(selected ? swatch : theme.ink)
            }
            .lineLimit(1).minimumScaleFactor(0.66).monospacedDigit().tracking(-0.17)
            .padding(.horizontal, small ? 6 : 9)
            .frame(height: small ? 26 : 29)
            .background(.white.opacity(selected ? 0.07 : 0), in: RoundedRectangle(cornerRadius: corner))
            .contentShape(Rectangle())
        }
        .buttonStyle(WeeklyPlotPress(motion: motion))
        .accessibilityLabel(WeeklyText.fullDays[i] + ", " + time + ", " + percent)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct WeeklyArc: Shape {
    let slice: WeeklyRingScale.Slice
    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard slice.end > slice.start else { return path }
        path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width * 79 / 200,
                    startAngle: .radians(slice.start + slice.gap - .pi / 2),
                    endAngle: .radians(slice.end - slice.gap - .pi / 2), clockwise: false)
        return path
    }
}
