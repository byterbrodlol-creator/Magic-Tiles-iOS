import SwiftUI

struct WeeklyTop: View {
    @Environment(\.weeklyAccent) private var accent
    let week: SpectrumWeek
    let previous: SpectrumWeek
    let theme: WeeklyTheme
    let compare: Bool
    let hours: Bool
    let motion: Bool
    let width: CGFloat
    let landscape: Bool
    let proxy: ScrollViewProxy
    @State var category: Int = 0
    @State var expanded: Bool = false
    @State var detailsID: String? = nil
    @State var sort = WeeklyRankSort.minutes
    @State var descending = true
    @State private var visible = false

    private var compact: Bool { width <= 370 }
    private var rankWidth: CGFloat { compact || landscape ? 23 : 27 }
    private var playsWidth: CGFloat { landscape ? 44 : compact ? 45 : 49 }
    private var timeWidth: CGFloat { landscape ? 47 : compact ? 52 : 61 }
    private var artSide: CGFloat { landscape ? 37 : compact ? 38 : 45 }
    private var tabID: String { "weekly.top.categories" }
    private var tabs: [String] {
        [L10n.text("Tracks"), L10n.text("Weekly artists"), L10n.text("Albums")]
    }
    private var title: String {
        [L10n.text("Weekly track"), L10n.text("Weekly artist"), L10n.text("Album")][category]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WeeklyPlot.heading(L10n.text("Weekly top"), theme: theme, width: width)
                .padding(.bottom, landscape ? 8 : 16)
            WeeklyPlotSegments(labels: tabs, selection: category, theme: theme, icons: false,
                               landscape: landscape, motion: motion) { i in
                category = i
                expanded = false
                detailsID = nil
                sort = .minutes
                descending = true
            }
            .id(tabID)
            .padding(.bottom, 4)
            header.weeklyPlotVisible($visible)
            rankedRows
        }
        .padding(.top, landscape ? 0 : 23)
        .onChange(of: week.start) { _ in
            detailsID = nil
            expanded = false
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text(verbatim: "№").frame(width: rankWidth, alignment: .leading)
            Text(verbatim: title).frame(maxWidth: .infinity, alignment: .leading)
            sortButton(.plays).frame(width: playsWidth, alignment: .trailing)
            sortButton(.minutes).frame(width: timeWidth, alignment: .trailing)
        }
        .font(theme.font(11, .semibold)).foregroundStyle(theme.muted)
        .frame(height: 45).overlay(alignment: .bottom) { theme.line.frame(height: 1) }
    }

    private func sortButton(_ key: WeeklyRankSort) -> some View {
        let active = key == sort
        let label = key == .plays ? L10n.text("Weekly times") : L10n.text("Weekly min")
        let name = key == .plays ? L10n.text("Weekly sort plays") : L10n.text("Weekly sort time")
        let order = descending ? L10n.text("Weekly descending") : L10n.text("Weekly ascending")
        return Button {
            descending = active ? !descending : true
            sort = key
            detailsID = nil
        } label: {
            HStack(spacing: 1) {
                Text(verbatim: label).font(theme.font(12, .semibold))
                    .lineLimit(1).minimumScaleFactor(0.7)
                if active {
                    Image(systemName: descending ? "arrow.down" : "arrow.up")
                        .font(.system(size: 10, weight: .bold)).frame(width: 11)
                }
            }
            .foregroundStyle(active ? accent : theme.muted)
            .frame(minWidth: 44, minHeight: 44, alignment: .trailing).contentShape(Rectangle())
        }
        .buttonStyle(WeeklyPlotPress(motion: motion))
        .accessibilityLabel(name)
        .accessibilityValue(active ? order : "")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func ranked(_ report: SpectrumWeek) -> [SpectrumRank] {
        let rows = category == 0 ? report.track : category == 1 ? report.artist : report.album
        let key = sort, desc = descending
        // The store already orders by exact seconds, then play count and ID.
        if key == .minutes && desc { return rows }
        return rows.sorted {
            key.precedes(($0.id, seconds($0), $0.plays), ($1.id, seconds($1), $1.plays), descending: desc)
        }
    }

    private func seconds(_ rank: SpectrumRank) -> Double {
        rank.seconds > 0 ? rank.seconds : Double(rank.minutes) * 60
    }

    private func metric(_ rank: SpectrumRank) -> Double {
        sort == .minutes ? seconds(rank) : Double(rank.plays)
    }

    @ViewBuilder private var rankedRows: some View {
        let rows = ranked(week)
        let showMovement = compare && descending
        let prior = showMovement ? ranked(previous) : []
        let positions = Dictionary(uniqueKeysWithValues: prior.enumerated().map { ($0.element.id, $0.offset) })
        let maximum = max(0.001, rows.map(metric).max() ?? 0)
        let count = expanded ? rows.count : min(rows.count, 5)
        LazyVStack(spacing: 0) {
            ForEach(Array(rows.prefix(count).enumerated()), id: \.element.id) { index, row in
                rowView(row, index: index, last: index == count - 1, maximum: maximum,
                        old: positions[row.id], marker: showMovement)
            }
        }
        .id("weekly.top.\(week.start.timeIntervalSince1970).\(category).\(sort).\(descending)")
        if rows.count > 5 {
            Button {
                let collapsing = expanded
                detailsID = nil
                expanded.toggle()
                if collapsing {
                    withAnimation(motion ? .easeInOut(duration: 0.3) : nil) {
                        proxy.scrollTo(tabID, anchor: .top)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(verbatim: expanded ? L10n.text("Weekly collapse")
                         : L10n.format("Weekly show all", Int64(rows.count)))
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold)).frame(width: 15)
                }
                .font(theme.font(13, .semibold)).foregroundStyle(accent)
                .frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
            }
            .buttonStyle(WeeklyPlotPress(motion: motion))
            .padding(.top, 4)
        }
    }

    private func rowView(_ row: SpectrumRank, index: Int, last: Bool, maximum: Double,
                         old: Int?, marker: Bool) -> some View {
        let selected = detailsID == row.id
        let subtitle = category == 1 ? L10n.count("%lld tracks", row.unique) : row.displayArtist
        let movement = WeeklyMovement(previous: old, index: index)
        let fraction = CGFloat(metric(row)) / CGFloat(maximum)
        let anchor = "weekly.detail." + row.id
        return VStack(spacing: 0) {
            Button { detailsID = selected ? nil : row.id } label: {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: String(index + 1))
                            .font(theme.font(12, .bold)).foregroundStyle(theme.muted)
                        if marker {
                            Text(verbatim: movement.label)
                                .font(theme.font(10, .bold)).tracking(-0.25)
                                .foregroundStyle(movement.color)
                        }
                    }
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .frame(width: rankWidth, alignment: .leading)
                    trackInfo(row, subtitle: subtitle)
                        .overlay(alignment: .bottomLeading) {
                            WeeklyRankMeter(fraction: fraction, color: accent, index: index,
                                            ready: visible, motion: motion)
                        }
                    number(row.plays, width: playsWidth, active: sort == .plays)
                    number(row.minutes, width: timeWidth, active: sort == .minutes)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(WeeklyRankPress())
            .accessibilityLabel([String(index + 1), row.displayName(category), subtitle, marker ? movement.spoken : "",
                                 L10n.format("Weekly plays value", Int64(row.plays)),
                                 WeeklyPlot.time(row.minutes, hours: hours)]
                .filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityHint(selected ? L10n.text("Weekly collapse") : L10n.text("Weekly details"))
            .accessibilityIdentifier("weekly.rank.\(index)")
            .modifier(WeeklyRowArrival(index: index, ready: visible, motion: motion))
            if selected {
                WeeklyRankDetails(item: row, category: category, week: week, theme: theme, motion: motion)
                    .padding(.bottom, 54)
                    .id(anchor)
                    .padding(.bottom, -54)
                    .onAppear {
                        DispatchQueue.main.async {
                            guard detailsID == row.id else { return }
                            withAnimation(motion ? .easeInOut(duration: 0.28) : nil) {
                                proxy.scrollTo(anchor)
                            }
                        }
                    }
            }
        }
        .overlay(alignment: .bottom) { if !last { theme.line.frame(height: 1) } }
        .weeklyPlotVisible($visible)
    }

    private func trackInfo(_ row: SpectrumRank, subtitle: String) -> some View {
        HStack(spacing: landscape ? 7 : compact ? 8 : 10) {
            WeeklyRankCover(item: row, artist: category == 1)
                .frame(width: artSide, height: artSide)
                .clipShape(RoundedRectangle(cornerRadius: category == 1 ? artSide / 2 : theme.apple ? 7 : 2))
                .shadow(color: .black.opacity(0.25), radius: 3, y: 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: row.displayName(category))
                    .font(theme.font(compact ? 13 : 14, .bold)).foregroundStyle(theme.ink)
                Text(verbatim: subtitle).font(theme.font(compact ? 11 : 12, .regular)).foregroundStyle(theme.muted)
            }
            .lineLimit(1).tracking(-0.23).padding(.trailing, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: landscape ? 54 : 66)
    }

    private func number(_ number: Int, width: CGFloat, active: Bool) -> some View {
        Text(verbatim: String(number)).monospacedDigit()
            .font(theme.font(13, active ? .bold : .regular))
            .foregroundStyle(active ? theme.ink : theme.muted)
            .lineLimit(1).minimumScaleFactor(0.65)
            .frame(width: width, alignment: .trailing)
    }
}

private extension SpectrumRank {
    func displayName(_ category: Int) -> String {
        guard name.isEmpty else { return name }
        return category == 1 ? L10n.text("Unknown artist") : L10n.text("Untitled")
    }

    var displayArtist: String { sub.isEmpty ? L10n.text("Unknown artist") : sub }
}

private struct WeeklyRankMeter: View {
    let fraction: CGFloat
    let color: Color
    let index: Int
    let ready: Bool
    let motion: Bool
    @State private var entered = false

    var body: some View {
        let show = (entered && ready) || !motion || index >= 8
        return GeometryReader { geo in
            color.opacity(0.45)
                .frame(width: geo.size.width * fraction, height: 2)
                .scaleEffect(x: show ? 1 : 0, y: 1, anchor: .leading)
                .animation(motion ? WeeklyPlot.enter(0.53, delay: Double(index) * 0.032) : nil, value: show)
        }
        .frame(height: 2)
        .onAppear { entered = true }
    }
}

private struct WeeklyRankCover: View {
    let item: SpectrumRank
    let artist: Bool
    @State private var portrait: UIImage?

    var body: some View {
        ZStack {
            if artist, let portrait {
                Image(uiImage: portrait).resizable().scaledToFill()
            } else {
                WeeklyArt(id: item.trackID)
            }
        }
        .task(id: item.name) {
            guard artist else { return }
            let name = item.name
            let image = await Task.detached(priority: .utility) { WeeklyArtwork.portrait(named: name) }.value
            if !Task.isCancelled { portrait = image }
        }
        .accessibilityHidden(true)
    }
}

private struct WeeklyMovement {
    let previous: Int?
    let index: Int

    private var delta: Int { (previous ?? index) - index }
    var color: Color { WeeklyPlot.color(delta > 0 ? 0x8ce4ac : delta < 0 ? 0xff9391 : 0x9fa59e) }
    var label: String {
        guard previous != nil else { return L10n.text("Weekly new") }
        return delta == 0 ? "—" : (delta > 0 ? "↑" : "↓") + String(abs(delta))
    }
    var spoken: String {
        guard previous != nil else { return L10n.text("Weekly new value") }
        return L10n.format("Weekly rank change", (delta > 0 ? "+" : "") + String(delta))
    }
}

private struct WeeklyRankPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(.white.opacity(configuration.isPressed ? 0.02 : 0))
    }
}

private struct WeeklyRowArrival: ViewModifier {
    let index: Int
    let ready: Bool
    let motion: Bool
    @State private var entered = false

    func body(content: Content) -> some View {
        let show = (entered && ready) || !motion || index >= 12
        let delay = index >= 5 ? 0.018 * Double(index - 5) : 0.023 * Double(index)
        return content
            .opacity(show ? 1 : 0)
            .offset(y: show ? 0 : 8)
            .animation(motion ? WeeklyPlot.enter(delay: delay) : nil, value: show)
            .onAppear { entered = true }
    }
}

private struct WeeklyRankDetails: View {
    @Environment(\.weeklyAccent) private var accent
    let item: SpectrumRank
    let category: Int
    let week: SpectrumWeek
    let theme: WeeklyTheme
    let motion: Bool
    @State private var entered = false

    private var metadata: String {
        var parts = [category == 1 ? item.sub : item.displayArtist]
        if category == 0 { parts.append(item.album) }
        if category == 2 { parts.append(item.year) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var summary: String {
        let seconds = week.daySeconds.reduce(0, +)
        let ratio = seconds > 0 ? item.seconds / seconds : Double(item.minutes) / Double(max(1, week.total))
        var parts = [L10n.format("Weekly time share", Int64((ratio * 100).rounded())), WeeklyText.time(item.minutes)]
        if category != 0 { parts.insert(L10n.count("%lld tracks", item.unique), at: 0) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let peak = item.byDay.max() ?? 0
        let best = item.byDay.firstIndex(of: peak) ?? 0
        let bestDay = WeeklyText.text("Weekly best \(best)")
        return VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: item.displayName(category)).font(theme.font(15, .bold)).tracking(-0.15)
                .foregroundStyle(theme.ink).frame(minHeight: 20)
            if !metadata.isEmpty { Text(verbatim: metadata).frame(minHeight: 16) }
            Text(verbatim: summary).frame(minHeight: 16)
            Text(verbatim: bestDay + " · " + WeeklyPlot.time(peak)).frame(minHeight: 16)
            HStack(spacing: 4) {
                ForEach(0..<7, id: \.self) { i in
                    VStack(spacing: 5) {
                        Text(verbatim: WeeklyText.days[i]).font(theme.font(10, .medium)).frame(height: 14)
                        GeometryReader { geo in
                            let fraction = CGFloat(item.byDay[i]) / CGFloat(max(1, peak))
                            theme.line.overlay(alignment: .leading) {
                                accent.frame(width: geo.size.width * fraction)
                            }
                        }.frame(height: 4)
                        Text(verbatim: String(item.byDay[i])).font(theme.font(12, .bold))
                            .monospacedDigit().foregroundStyle(theme.ink)
                            .frame(height: 16)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(WeeklyText.fullDays[i] + ", " + WeeklyPlot.time(item.byDay[i]))
                }
            }.padding(.top, 9)
        }
        .font(theme.font(12, .medium)).foregroundStyle(theme.muted)
        .padding(12).padding(.bottom, 4)
        .background(.white.opacity(0.05))
        .opacity(entered || !motion ? 1 : 0)
        .offset(y: entered || !motion ? 0 : 6)
        .animation(motion ? WeeklyPlot.enter() : nil, value: entered)
        .onAppear { entered = true }
    }
}
