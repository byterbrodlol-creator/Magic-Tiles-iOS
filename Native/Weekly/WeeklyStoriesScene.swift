import SwiftUI

/// The order is independent of the sort currently selected in the top list.
/// Freeze these values once per presentation, including the artwork used in PNGs.
struct WeeklyStoryCard {
    struct Row: Identifiable {
        let id: Int
        let image: UIImage?
        let title: String
        let subtitle: String
        let time: String
        var position: String { String(format: "%02d", id + 1) }
    }

    let index: Int
    let tone: Color
    let range: String
    let label: String
    let heading: String
    let caption: String
    var extra = ""
    var cover: UIImage?
    var back: UIImage?
    var rows: [Row] = []
    let values: [Int]
    let best: Int

    @MainActor static func preload(_ week: SpectrumWeek) async {
        let ids = week.track.prefix(5).map(\.trackID) + [
            week.album.first?.trackID, week.artist.first?.trackID, secondCover(week)?.trackID,
            week.track.max { $0.plays < $1.plays }?.trackID
        ].compactMap { $0 }
        for id in Set(ids) {
            guard !Task.isCancelled else { return }
            _ = await WeeklyArtwork.load(id)
        }
    }

    private static func secondCover(_ week: SpectrumWeek) -> SpectrumRank? {
        guard let first = week.track.first else { return nil }
        return week.track.dropFirst().first { $0.album != first.album || $0.sub != first.sub }
            ?? week.track.dropFirst().first
    }

    private static func form(_ n: Int, _ key: String) -> String {
        let singular = n % 10 == 1 && n % 100 != 11
        let few = (2...4).contains(n % 10) && !(12...14).contains(n % 100)
        let ru = L10n.baseLanguage(L10n.locale.identifier) == "ru"
        let suffix = ru ? (singular ? "one" : few ? "few" : "many") : (n == 1 ? "one" : "many")
        let phrase = "story.\(key).\(suffix)"
        return L10n.text(phrase)
    }

    @MainActor init(week: SpectrumWeek, index: Int) {
        self.index = index
        tone = week.tone
        range = WeeklyText.range(week.start)
        values = week.minutes
        best = week.best
        switch index {
        case 0:
            label = L10n.text("story.week")
            heading = WeeklyText.count(week.total)
            caption = Self.form(week.total, "minutes")
            cover = WeeklyArtwork.image(week.track.first?.trackID)
            back = WeeklyArtwork.image(Self.secondCover(week)?.trackID)
        case 1:
            let artist = week.artist.first
            let minutes = artist?.minutes ?? 0
            let total = week.artist.reduce(0.0) { $0 + $1.seconds }
            let share = total > 0 ? Int((100 * (artist?.seconds ?? 0) / total).rounded()) : 0
            label = L10n.text("story.artist")
            heading = artist?.name ?? L10n.text("Unknown artist")
            caption = L10n.format("story.shareOfWeek", WeeklyText.time(minutes), Int64(share))
            cover = WeeklyArtwork.portrait(named: heading) ?? WeeklyArtwork.image(artist?.trackID)
        case 2:
            let song = week.track.max { $0.plays < $1.plays }
            let plays = song?.plays ?? 0
            label = L10n.text("story.repeat")
            heading = song?.name ?? "—"
            caption = "\(song?.sub ?? "") · \(plays) \(Self.form(plays, "plays"))"
            cover = WeeklyArtwork.image(song?.trackID)
        case 3:
            label = L10n.text("story.day")
            heading = WeeklyText.fullDays[week.best]
            caption = L10n.format("story.dailyTime", WeeklyText.time(week.minutes[week.best]))
            if let leader = week.track.max(by: { $0.byDay[week.best] < $1.byDay[week.best] }) {
                extra = L10n.format("story.leader", leader.name)
            }
            cover = WeeklyArtwork.image(week.album.first?.trackID)
        default:
            label = range
            heading = L10n.text("story.five")
            let count = week.track.count
            caption = "\(WeeklyText.time(week.total)) · \(count) \(Self.form(count, "tracks"))"
            rows = week.track.prefix(5).enumerated().map { i, track in
                Row(id: i, image: WeeklyArtwork.image(track.trackID), title: track.name,
                    subtitle: track.sub, time: L10n.format("Offline minutes %lld", Int64(track.minutes)))
            }
            cover = WeeklyArtwork.image(week.album.first?.trackID)
        }
    }
}

struct WeeklyStoryScene: View {
    let card: WeeklyStoryCard
    let theme: WeeklyTheme
    let elapsed: Double
    let reverse: Bool
    let size: CGSize
    let insets: EdgeInsets

    private var wide: Bool { size.height <= 510 && size.width >= 540 }
    private var compact: Bool { size.height <= 635 || size.width <= 355 }
    private var portrait: Bool { card.index == 1 }
    private var huge: Bool { card.index == 0 }
    private var gap: CGFloat { wide ? 7 : compact ? 10 : min(26, max(10, size.height * 0.021)) }
    private var radius: CGFloat { theme == .spectrum ? 0 : theme == .classic ? 16 : 27 }
    private var width: CGFloat { min(wide ? 900 : 510, size.width - insets.leading - insets.trailing) }
    private var fade: Double { Double(WeeklyStoryTimeline.phase(elapsed, 0, 0.41)) }

    var body: some View {
        ZStack {
            Color.storyRGB(0x08090b)
            background
            if wide && !portrait {
                HStack(spacing: 18) {
                    graphic.frame(width: (width - 62) / 2.15)
                    VStack(spacing: gap) {
                        label
                        heading
                        captions
                    }.frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 22)
                .padding(.top, 59 + insets.top)
                .padding(.bottom, 51 + insets.bottom)
                .frame(width: width)
            } else {
                VStack(alignment: wide ? .trailing : .center, spacing: gap) {
                    label
                    if huge || card.index == 2 { graphic }
                    heading
                    if card.index > 2 { graphic }
                    captions
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity,
                       alignment: wide ? .trailing : portrait ? .bottom : .center)
                .padding(.horizontal, wide ? width * 0.06 : compact ? 14 : 21)
                .padding(.top, insets.top + 72)
                .padding(.bottom, insets.bottom + (portrait ? (wide ? 67 : 95) : 58))
                .frame(width: width)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .multilineTextAlignment(wide && portrait ? .trailing : .center)
        .foregroundStyle(.white)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var background: some View {
        if portrait {
            StoryPhoto(image: card.cover, anchor: 0.32)
                .frame(width: wide ? size.width * 0.58 : size.width, height: wide ? size.height : size.height * 0.78)
                .mask(LinearGradient(stops: [.init(color: .black, location: wide ? 0.5 : 0.6),
                                            .init(color: .clear, location: 1)],
                                     startPoint: wide ? .leading : .top, endPoint: wide ? .trailing : .bottom))
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .opacity(fade)
            LinearGradient(stops: [
                .init(color: .black.opacity(0.47), location: 0),
                .init(color: .clear, location: 0.26),
                .init(color: .black.opacity(0.13), location: 0.43),
                .init(color: .storyRGB(0x060609), location: 0.8)
            ], startPoint: .top, endPoint: .bottom)
        } else {
            StoryPhoto(image: card.cover).blur(radius: 44).saturation(1.7)
                .scaleEffect(1.32).opacity(0.58 * fade)
            LinearGradient(stops: [
                .init(color: .black.opacity(0.13), location: 0),
                .init(color: .clear, location: 0.32),
                .init(color: .black.opacity(0.47), location: 0.8),
                .init(color: .black.opacity(0.6), location: 1)
            ], startPoint: .top, endPoint: .bottom)
        }
    }

    private var label: some View {
        Text(card.label.uppercased()).font(theme.font(12, .bold)).tracking(1.6)
            .foregroundStyle(card.tone).lineLimit(1).minimumScaleFactor(0.65)
            .storyEntrance(elapsed, 1, reverse)
    }

    private var titleSize: CGFloat {
        if wide {
            if portrait { return min(51, max(28, width * 0.06)) }
            return huge ? min(92, max(52, width * 0.09)) : min(41, max(26, width * 0.045))
        }
        if huge { return size.height <= 560 ? 55 : min(109, max(56, width * 0.22)) }
        if compact && !portrait { return min(width * 0.102, 38) }
        return min(63, max(36, width * 0.12))
    }

    private var heading: some View {
        Text(theme == .spectrum ? card.heading.uppercased() : card.heading)
            .font(theme.font(titleSize, huge ? .black : .heavy, display: true))
            .tracking(titleSize * (huge ? -0.047 : -0.05))
            .lineLimit(huge ? 1 : 2).minimumScaleFactor(0.48)
            .frame(maxWidth: wide && portrait ? width * 0.56 : nil)
            .storyEntrance(elapsed, huge || card.index == 2 ? 3 : 2, reverse)
    }

    @ViewBuilder private var captions: some View {
        caption(card.caption, at: portrait ? 3 : 4)
        if !card.extra.isEmpty { caption(card.extra, at: 5) }
    }

    private func caption(_ value: String, at order: Int) -> some View {
        let fontSize: CGFloat = wide ? 15 : size.height <= 560 ? 14 : min(21, max(15, width * 0.044))
        return Text(value).font(theme.font(fontSize, .semibold))
            .foregroundStyle(Color.storyRGB(0xf2f1f0))
            .lineLimit(2).minimumScaleFactor(0.65).frame(maxWidth: 310, alignment: wide && portrait ? .trailing : .center)
            .storyEntrance(elapsed, order, reverse)
    }

    @ViewBuilder private var graphic: some View {
        switch card.index {
        case 0:
            let side = wide ? min(size.height * 0.43, width * 0.25) : min(width * 0.56, size.height * 0.32)
            WeeklyReel(front: card.cover, back: card.back, theme: theme, tone: card.tone, elapsed: elapsed, story: true)
                .frame(width: side, height: side)
                .padding(.top, wide ? 0 : size.height * 0.05)
                .padding(.bottom, wide ? 0 : size.height * 0.02)
        case 2:
            let side = wide ? min(size.height * 0.49, width * 0.3) : min(width * 0.65, size.height * 0.36)
            StoryPhoto(image: card.cover)
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: radius))
                .shadow(color: .black.opacity(0.47), radius: 24, y: 16)
                .rotationEffect(.degrees(-5)).padding(.vertical, wide ? 0 : 17).opacity(fade)
        case 3:
            bars.storyEntrance(elapsed, 3, reverse)
        case 4:
            VStack(spacing: wide ? 4 : compact ? 5 : 10) {
                ForEach(card.rows) { row in
                    let p = WeeklyStoryTimeline.phase(elapsed, 0.11 + 0.055 * Double(row.id), 0.41)
                    item(row).opacity(Double(p)).offset(y: (1 - p) * 14)
                }
            }.storyEntrance(elapsed, 3, reverse)
        default:
            EmptyView()
        }
    }

    private var bars: some View {
        let height = wide ? size.height * 0.45 : min(size.height * 0.24, width * 0.55)
        let maximum = CGFloat(max(1, card.values[card.best]))
        return HStack(alignment: .bottom, spacing: 8) {
            ForEach(0..<7, id: \.self) { i in
                let p = WeeklyStoryTimeline.phase(elapsed, 0.09 + 0.04 * Double(i), 0.54, spring: true)
                VStack(spacing: 0) {
                    Rectangle().fill(i == card.best ? card.tone : .white.opacity(0.396))
                        .frame(height: max(3, (height - 24) * CGFloat(card.values[i]) / maximum))
                        .scaleEffect(x: 1, y: 0.04 + 0.96 * p, anchor: .bottom)
                    Text(WeeklyText.days[i]).font(theme.font(11, .bold))
                        .frame(height: 24, alignment: .bottom)
                }
                .accessibilityLabel(WeeklyText.fullDays[i])
                .accessibilityValue(WeeklyText.time(card.values[i]))
            }
        }
        .frame(height: height, alignment: .bottom)
        .padding(.horizontal, wide ? 0 : width * 0.045)
        .padding(.vertical, wide ? 0 : size.height * 0.01)
    }

    private func item(_ row: WeeklyStoryCard.Row) -> some View {
        let side: CGFloat = wide ? min(38, max(20, size.height * 0.073)) : compact ? 34 : 45
        return HStack(spacing: wide ? 7 : compact ? 8 : 12) {
            Text(row.position).font(theme.font(15, .bold)).foregroundStyle(card.tone)
            StoryPhoto(image: row.image).frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: theme == .spectrum ? 2 : 7))
                .shadow(color: .black.opacity(0.27), radius: 3, y: 2)
            VStack(alignment: .leading, spacing: wide ? 0 : 3) {
                Text(row.title).font(theme.font(wide || width <= 370 ? 13 : 14, .bold))
                if !wide || size.height > 360 {
                    Text(row.subtitle).font(theme.font(wide ? 10 : width <= 370 ? 11 : 12, .regular))
                        .foregroundStyle(Color.storyRGB(0xdedee0))
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text(row.time).font(theme.font(compact ? 12 : 13, .bold)).foregroundStyle(card.tone)
                .minimumScaleFactor(0.7).layoutPriority(1)
        }
        .tracking(-0.2).lineLimit(1)
        .padding(.horizontal, wide ? 6 : compact ? 7 : 10)
        .padding(.vertical, wide ? 2 : compact ? 5 : 8)
        .background(Color.storyRGB(0x0c0c0e).opacity(0.29), in: RoundedRectangle(cornerRadius: radius))
    }
}

private extension View {
    func storyEntrance(_ time: Double, _ order: Int, _ reverse: Bool) -> some View {
        let p = WeeklyStoryTimeline.phase(time, 0.042 * Double(order), 0.46)
        return opacity(Double(p)).offset(x: (reverse ? -22 : 22) * (1 - p), y: 10 * (1 - p))
    }
}
