import SwiftUI

struct WeeklyTicket: View {
    let week: SpectrumWeek
    let previous: SpectrumWeek
    let theme: WeeklyTheme
    let width: CGFloat
    let landscape: Bool
    let hours: Bool
    let compare: Bool
    let motion: Bool
    let progress: CGFloat
    let move: (Int) -> Void
    let watch: () -> Void
    @State private var front: UIImage?
    @State private var back: UIImage?
    @State private var began = Date()
    @State private var from = 0
    @State private var target = 0
    @State private var animating = false
    private var compact: Bool { landscape || width <= 370 }
    private var padding: CGFloat { compact ? 12 : theme.glass ? 18 : 16 }
    private var color: Color { theme.apple ? .white : SpectrumStyle.base }
    private var fontSize: CGFloat {
        if landscape { return hours ? min(36, max(27, width * 0.044)) : min(49, max(34, width * 0.0555)) }
        return hours ? min(55, max(32, width * 0.097)) : min(64, max(38, width * 0.125))
    }
    private var mainHeight: CGFloat {
        let header: CGFloat = theme.apple ? 19 : 13.5
        let outer: CGFloat = compact ? (landscape ? 24 : 32) : theme.glass ? 37 : 32
        return header + outer + (hours ? 25 : 14) + fontSize * 1.12 + 19
    }

    var body: some View {
        let tone = week.tone
        VStack(spacing: 0) {
            TimelineView(.animation(paused: !animating)) { context in
                let t = animating ? max(0, context.date.timeIntervalSince(began)) : 1
                let phase = 1 - pow(max(0, 1 - t / 0.63), 4)
                let value = Double(from) + Double(target - from) * phase
                let amount = progress < 1 && motion ? Double(week.total) * min(1, Double(progress) * 1.35) : value
                main(minutes: Int(amount.rounded()), elapsed: t, tone: tone)
            }
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 12).onEnded { value in
                let travel = value.translation
                if abs(travel.width) > 46, abs(travel.width) > 1.5 * abs(travel.height) {
                    move(travel.width < 0 ? 1 : -1)
                }
            })
            split
            footer
        }
        .foregroundStyle(color)
        .weeklyMaterial(theme, radius: theme.radius, fill: theme.apple ? theme.panel : Color(red: 240/255, green: 239/255, blue: 231/255))
        .task(id: week.start) {
            from = target
            target = week.total
            began = Date()
            animating = motion
            if motion {
                try? await Task.sleep(nanoseconds: 880_000_000)
                if !Task.isCancelled { animating = false }
            }
        }
        .onChange(of: week.total) { total in
            if !animating { from = target }
            target = total
        }
        .task(id: Array(week.track.prefix(2).map(\.trackID))) {
            let top = week.track.first
            let next = week.track.dropFirst().first { $0.album != top?.album || $0.sub != top?.sub }
            let first = await WeeklyArtwork.load(top?.trackID)
            let second = await WeeklyArtwork.load(next?.trackID ?? week.track.dropFirst().first?.trackID)
            if !Task.isCancelled { front = first; back = second }
        }
    }

    private func main(minutes: Int, elapsed: Double, tone: Color) -> some View {
        GeometryReader { geo in
            let side = geo.size.width * 0.26
            VStack(alignment: .leading, spacing: 0) {
                Text(L10n.text("Time in music")).textCase(theme.apple ? nil : .uppercase)
                    .font(theme.font(theme.apple ? 14 : 10, theme.apple ? .medium : .heavy))
                    .tracking(theme.apple ? -0.1 : 1.32)
                    .foregroundStyle(theme.apple ? Color.white.opacity(0.76) : color)
                    .frame(height: theme.apple ? 19 : 13.5)
                HStack(alignment: .firstTextBaseline, spacing: hours ? 4 : 7) {
                    if hours {
                        digits(String(minutes / 60))
                        unit(WeeklyText.text("hr"))
                    }
                    digits(hours ? String(format: "%02d", minutes % 60) : WeeklyText.count(minutes))
                    unit(WeeklyText.text("min"))
                }
                .lineLimit(1).minimumScaleFactor(0.55)
                .fixedSize(horizontal: false, vertical: true)
                .frame(height: fontSize * 1.12).padding(.top, hours ? 14 : 9).padding(.bottom, hours ? 11 : 5)
                .accessibilityElement(children: .ignore).accessibilityLabel(WeeklyText.time(week.total))
                delta.frame(height: 19)
            }
            .padding(.leading, padding).padding(.top, compact ? (landscape ? 12 : 16) : theme.glass ? 22 : 17)
            .frame(width: geo.size.width * 0.61, alignment: .leading)
            WeeklyReel(front: front, back: back, theme: theme, tone: tone, elapsed: elapsed, story: false)
                .frame(width: side, height: side)
                .position(x: geo.size.width * 0.786, y: mainHeight * 0.5 + side * 0.04)
        }.frame(height: mainHeight).clipped()
    }

    private func digits(_ string: String) -> some View {
        Text(verbatim: string).font(theme.font(fontSize, .heavy, display: true))
            .tracking(-fontSize * (theme.apple ? 0.052 : 0.045))
    }
    private func unit(_ string: String) -> some View {
        Text(verbatim: string).font(theme.font(fontSize * 0.35, .bold, display: true)).tracking(-0.6)
    }
    private var delta: some View {
        let change = week.total - previous.total
        let percent = previous.total > 0 ? Int((Double(change) * 100 / Double(previous.total)).rounded()) : 0
        return HStack(spacing: 4) {
            if compare {
                Image(systemName: change > 0 ? "arrow.up.right" : change < 0 ? "arrow.down.right" : "arrow.right")
                Text(previous.total == 0 && change > 0 ? "—" : (percent > 0 ? "+" : "") + "\(percent)%")
                    .fontWeight(.heavy)
            } else {
                Text(L10n.count("%lld tracks", week.track.count))
            }
            Text(L10n.text("this week")).foregroundStyle(theme.apple ? Color.white.opacity(0.72) : color)
        }
        .foregroundStyle(theme.apple ? theme.accent : color)
        .font(theme.font(compact ? 10 : 12, .semibold)).lineLimit(1).minimumScaleFactor(0.65)
    }
    private var split: some View {
        GeometryReader { geo in
            Path { p in
                p.move(to: CGPoint(x: padding, y: 0))
                p.addLine(to: CGPoint(x: geo.size.width - padding, y: 0))
            }.stroke(theme.apple ? theme.line : color.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: theme.apple ? [] : [3,3]))
            if !theme.apple {
                Circle().fill(theme.base).frame(width: 15, height: 15).position(x: 0, y: 0)
                Circle().fill(theme.base).frame(width: 15, height: 15).position(x: geo.size.width, y: 0)
            }
        }.frame(height: 1)
    }
    private var footer: some View {
        HStack(spacing: compact ? 5 : 12) {
            pair(week.count, L10n.text("Weekly plays"))
            Spacer(minLength: 0)
            pair(week.track.count, L10n.text("Weekly tracks"))
            Spacer(minLength: 0)
            Button(action: watch) {
                HStack(spacing: 6) {
                    Image(systemName: "play.fill")
                    Text(L10n.text("Weekly story"))
                }
                .font(theme.font(compact ? 12 : 13, .bold)).lineLimit(1).minimumScaleFactor(0.68)
                .foregroundStyle(theme == .classic ? theme.accent : .white)
                .padding(.horizontal, compact ? 10 : 15).frame(minHeight: 44)
                .weeklyMaterial(theme, radius: theme.apple ? 24 : 0, fill: theme.apple ? theme.accent.opacity(0.16) : color, interactive: true)
                .clipShape(WeeklyCut(cut: theme.apple ? 0 : 11))
            }.accessibilityIdentifier("weekly.story")
                .disabled(week.track.isEmpty).opacity(week.track.isEmpty ? 0.55 : 1)
        }
        .padding(.horizontal, landscape ? 10 : compact ? 12 : 16)
        .padding(.vertical, landscape ? 8 : theme.apple ? 13 : 10)
    }
    private func pair(_ n: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(WeeklyText.count(n)).font(theme.font(compact ? 18 : 20, .bold)).tracking(-0.6)
            Text(label).font(theme.font(compact ? 10 : 11, .medium)).opacity(theme.apple ? 0.78 : 1)
        }.lineLimit(1).minimumScaleFactor(0.68).accessibilityElement(children: .combine)
    }
}

private struct WeeklyCut: Shape {
    let cut: CGFloat
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: .zero)
            p.addLine(to: CGPoint(x: r.width, y: 0))
            p.addLine(to: CGPoint(x: r.width, y: r.height - cut))
            p.addLine(to: CGPoint(x: r.width - cut, y: r.height))
            p.addLine(to: CGPoint(x: 0, y: r.height))
            p.closeSubpath()
        }
    }
}
