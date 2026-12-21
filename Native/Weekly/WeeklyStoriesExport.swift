import SwiftUI

/// The reference uses separate fixed portrait compositions for shared PNGs.
/// Render from the frozen card, never from a screenshot or a view hierarchy
/// containing account details, navigation buttons, or the progress bar.
@MainActor enum WeeklyStoryExport {
    static func render(week: SpectrumWeek, theme: WeeklyTheme, index: Int) -> UIImage {
        render(card: WeeklyStoryCard(week: week, index: index), theme: theme)
    }

    static func render(card: WeeklyStoryCard, theme: WeeklyTheme) -> UIImage {
        let poster = WeeklyStoryPoster(card: card, theme: theme)
            .frame(width: 360, height: 640)
            .environment(\.displayScale, 3)
            .environment(\.colorScheme, .dark)
            .environment(\.dynamicTypeSize, .large)
        let renderer = ImageRenderer(content: poster)
        renderer.scale = 3
        renderer.isOpaque = true
        renderer.proposedSize = ProposedViewSize(width: 360, height: 640)
        return renderer.uiImage ?? UIImage()
    }
}

private struct WeeklyStoryPoster: View {
    let card: WeeklyStoryCard
    let theme: WeeklyTheme
    private var spectrum: Bool { theme == .spectrum }
    private var classic: Bool { theme == .classic }
    private var radius: CGFloat { spectrum ? 0 : classic ? 10 : 21 }
    private var ink: Color { .storyRGB(0xfefefe) }
    private var secondary: Color { .storyRGB(0xe9e9ee) }

    var body: some View {
        ZStack {
            Color.storyRGB(0x060609)
            if card.index == 1 { portrait } else { backdrop }
            if card.index != 4 { text(card.range, 43, 13, .semibold, secondary) }
            switch card.index {
            case 0:
                section(114)
                if classic {
                    sleeve(card.back ?? card.cover, 195, 272, 193, 10)
                    sleeve(card.cover, 169, 282, 195, 0)
                } else {
                    sleeve(card.back ?? card.cover, 136, 273, 175, -17)
                    WeeklyRecord(tone: theme.tone, printLayout: true)
                        .frame(width: 188, height: 188).position(x: 238, y: 280)
                    sleeve(card.cover, 155, 282, 182, -9)
                }
                heading(461, 79, 307)
                text(card.caption, 519, 17, .semibold, secondary, 318)
            case 1:
                section(453)
                heading(504, 46, 326)
                text(card.caption, 550, 16, .semibold, secondary)
            case 2:
                section(114)
                sleeve(card.cover, 180, 279, 236, -5)
                heading(469, 45, 322)
                text(card.caption, 515, 16, .semibold, secondary, 316)
            case 3:
                section(112)
                heading(169, 44, 321)
                bars
                text(card.caption, 490, 18, .semibold, ink)
                text(card.extra, 519, 16, .medium, secondary)
            default:
                section(72)
                heading(120, 41, 314)
                ForEach(card.rows) { row in
                    item(row, y: 195 + CGFloat(row.id) * 69)
                }
                text(card.caption, 547, 16, .semibold, secondary)
            }
        }.clipped()
    }

    private var portrait: some View {
        ZStack(alignment: .top) {
            StoryPhoto(image: card.cover, anchor: 0.32).frame(width: 360, height: 640 * 0.84)
            LinearGradient(stops: [
                .init(color: .storyRGB(0x060609).opacity(0.66), location: 0),
                .init(color: .storyRGB(0x060609).opacity(0), location: 0.22),
                .init(color: .storyRGB(0x060609).opacity(0.03), location: 0.4),
                .init(color: .storyRGB(0x060609).opacity(0.78), location: 0.7),
                .init(color: .storyRGB(0x060609), location: 0.838)
            ], startPoint: .top, endPoint: .bottom)
        }
    }

    private var backdrop: some View {
        ZStack {
            if let source = card.cover {
                Image(uiImage: reducedBackdrop(source)).resizable().interpolation(.high)
                    .frame(width: 550, height: 770).opacity(0.73)
                    .frame(width: 360, height: 640)
            }
            LinearGradient(stops: [
                .init(color: .storyRGB(0x060508).opacity(0.6), location: 0),
                .init(color: .storyRGB(0x0a090d).opacity(0.28), location: 0.33),
                .init(color: .storyRGB(0x07070a).opacity(0.63), location: 0.77),
                .init(color: .storyRGB(0x050508).opacity(0.9), location: 1)
            ], startPoint: .top, endPoint: .bottom)
        }
    }

    private func reducedBackdrop(_ source: UIImage) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 5, height: 6)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.interpolationQuality = .high
            source.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private func sleeve(_ image: UIImage?, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ angle: Double) -> some View {
        StoryPhoto(image: image).frame(width: size, height: size)
            .padding(spectrum ? 1.5 : 0)
            .background(spectrum ? Color.white : .storyRGB(0x121215))
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .circular))
            .shadow(color: .black.opacity(0.62), radius: 8.5, y: 17 / 3)
            .rotationEffect(.degrees(angle)).position(x: x, y: y)
    }

    private func section(_ y: CGFloat) -> some View {
        text(card.label.uppercased(), y, 12, .bold, theme.tone, 314)
    }

    private func heading(_ y: CGFloat, _ size: CGFloat, _ width: CGFloat) -> some View {
        text(spectrum ? card.heading.uppercased() : card.heading, y, size,
             card.index == 0 ? .black : .heavy, ink, width, display: true)
    }

    private func text(_ string: String, _ y: CGFloat, _ size: CGFloat, _ weight: Font.Weight,
                      _ color: Color, _ width: CGFloat = 325, x: CGFloat = 180, align: Alignment = .center,
                      display: Bool = false) -> some View {
        let shear: CGFloat = display && spectrum ? -0.135 : 0
        return Text(verbatim: string).font(.system(size: size, weight: weight))
            .foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.1)
            .frame(width: width, height: size * 1.3, alignment: align)
            .transformEffect(CGAffineTransform(a: 1, b: 0, c: shear, d: 1, tx: -shear * size * 0.65, ty: 0))
            .position(x: x, y: y)
    }

    private var bars: some View {
        ForEach(0..<7, id: \.self) { i in
            let x = 50.5 + CGFloat(i) * 43
            let h = CGFloat(card.values[i]) * 164 / CGFloat(max(1, card.values[card.best]))
            let best = i == card.best
            RoundedRectangle(cornerRadius: spectrum ? 0 : classic ? 4 : 9, style: .circular)
                .fill(best ? theme.tone : .white.opacity(0.44))
                .frame(width: 33, height: h).position(x: x, y: 411 - h / 2)
            text(WeeklyText.days[i], 430, 12, .semibold, best ? theme.tone : secondary, 36, x: x)
        }
    }

    @ViewBuilder private func item(_ row: WeeklyStoryCard.Row, y: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius * 0.78, style: .circular)
            .fill(Color.storyRGB(0x08080b).opacity(0.48))
            .frame(width: 324, height: 60).position(x: 180, y: y)
        text(row.position, y, 13, .bold, theme.tone, 25, x: 39)
        StoryPhoto(image: row.image).frame(width: 42, height: 42)
            .clipShape(RoundedRectangle(cornerRadius: radius * 0.39))
            .position(x: 79, y: y)
        text(row.title, y - 9, 14, .bold, ink, 143, x: 183.5, align: .leading)
        text(row.subtitle, y + 10, 12, .medium, secondary, 143, x: 183.5, align: .leading)
        text(row.time, y, 13, .bold, theme.tone, 65, x: 295.5, align: .trailing)
    }
}
