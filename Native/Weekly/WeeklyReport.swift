import SwiftUI

@MainActor final class WeeklyReportModel: ObservableObject {
    @Published private(set) var week: SpectrumWeek
    @Published private(set) var previous: SpectrumWeek
    @Published private(set) var first: Date
    @Published private(set) var current: Date
    @Published var day = 0
    @Published var error = false
    @Published var direction = 0
    private var requested: Date
    private var loading: Task<Void, Never>?
    private var loaded = false

    init() {
        let start = WeeklyText.monday(Date())
        current = start
        first = start
        requested = start
        week = SpectrumWeek(start: start)
        previous = SpectrumWeek(start: WeeklyText.shift(start, -1))
    }

    func refresh(select: Date? = nil) {
        let now = WeeklyText.monday(Date())
        let follow = current == requested
        current = now
        requested = select ?? (follow ? now : WeeklyText.monday(requested))
        let candidate = requested
        loading?.cancel()
        loading = Task {
            do {
                let db = SpectrumStatistics.shared
                let earliest = min(try await db.firstWeek() ?? now, now)
                let date = max(earliest, min(candidate, now))
                let value = try await db.week(start: date)
                let old = try await db.week(start: WeeklyText.shift(date, -1))
                try Task.checkCancellation()
                self.first = earliest
                self.requested = date
                self.direction = week.start < date ? 1 : -1
                if !loaded || date != week.start { day = value.best }
                loaded = true
                previous = old
                week = value
                error = false
            } catch {
                if !Task.isCancelled { self.error = true }
            }
        }
    }

    #if SPECTRUM_VISUAL_CAPTURE
    private var samples = [Date: SpectrumWeek]()
    func fixture(_ weeks: [SpectrumWeek], index: Int) {
        samples = Dictionary(uniqueKeysWithValues: weeks.map { ($0.start, $0) })
        week = weeks[index]
        previous = weeks[index - 1]
        first = weeks[0].start
        current = weeks[weeks.count - 1].start
        day = week.best
    }
    #endif

    func loadedWeek(_ date: Date) -> SpectrumWeek? {
        #if SPECTRUM_VISUAL_CAPTURE
        if let sample = samples[date] { return sample }
        #endif
        if date == week.start { return week }
        return date == previous.start ? previous : nil
    }
}

enum WeeklyPreference {
    static let compare = "MT.weekly.compare"
    static let hours = "MT.weekly.hours"
    static let motion = "MT.weekly.motion"
}

struct WeeklyReport: View {
    @ObservedObject var model: WeeklyReportModel
    let theme: WeeklyTheme
    let name: String
    let avatar: ProfileAvatar
    let width: CGFloat
    let landscape: Bool
    let motion: Bool
    let progress: CGFloat
    @Binding var calendar: Bool
    var initialMode = 1
    var initialCategory = 0
    var initialSection: String?
    var expand = false
    var detail: String?
    var initialSort = WeeklyRankSort.minutes
    var descending = true
    var initialCell: Int?
    @AppStorage(WeeklyPreference.hours) private var hours = false
    @AppStorage(WeeklyPreference.compare) private var compare = true
    @State private var story = false
    @State private var frozen: SpectrumWeek?
    private var week: SpectrumWeek { model.week }
    private var pad: CGFloat { theme.pad(width, landscape: landscape) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    datebar.id("start")
                    if model.error {
                        Button(L10n.text("Retry loading listening history")) { model.refresh() }
                            .frame(minHeight: 44)
                    }
                    report(proxy)
                    if week.track.isEmpty {
                        Text(L10n.text("No listening time this week")).foregroundStyle(theme.muted)
                            .font(.footnote).padding(.top, 16)
                    }
                    WeeklySkipSummary(week: week, theme: theme)
                }
                .padding(.horizontal, pad).padding(.bottom, 76)
            }
            .clipped()
            .onChange(of: week.start) { _ in
                proxy.scrollTo("start", anchor: .top)
                UIAccessibility.post(notification: .announcement, argument: WeeklyText.range(week.start) + ", " + WeeklyText.time(week.total))
            }
            .onAppear {
                if let initialSection { DispatchQueue.main.async { proxy.scrollTo(initialSection, anchor: .top) } }
            }
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.clear, theme.base], startPoint: .top, endPoint: .bottom)
                    .frame(height: 46).allowsHitTesting(false)
            }
        }
        .foregroundStyle(theme.ink).buttonStyle(.plain)
        .environment(\.weeklyAccent, week.accent(for: theme))
        .fullScreenCover(isPresented: $story, onDismiss: { frozen = nil }) {
            WeeklyStories(week: frozen ?? week, previous: model.previous, theme: theme,
                          name: name, avatar: avatar, hours: hours, compare: compare, motion: motion)
        }
    }

    @ViewBuilder private func report(_ proxy: ScrollViewProxy) -> some View {
        let body = VStack(spacing: 0) {
            WeeklyTicket(week: week, previous: model.previous, theme: theme, width: width,
                         landscape: landscape, hours: hours, compare: compare,
                         motion: motion, progress: progress, move: changeWeek) {
                frozen = week
                story = true
            }
            WeeklyDays(week: week, previous: model.previous, theme: theme, day: $model.day,
                       compare: compare, hours: hours, motion: motion, width: width,
                       landscape: landscape, mode: initialMode)
            if !landscape { top(proxy) }
            WeeklyHours(week: week, theme: theme, motion: motion, width: width, landscape: landscape, selected: initialCell)
                .id("heat")
        }
        HStack(alignment: .top, spacing: 21) {
            body.frame(maxWidth: .infinity)
            if landscape { top(proxy).frame(maxWidth: .infinity) }
        }
        .modifier(WeeklyPageShift(date: week.start, direction: model.direction, motion: motion))
    }

    private func top(_ proxy: ScrollViewProxy) -> some View {
        WeeklyTop(week: week, previous: model.previous, theme: theme, compare: compare,
                  hours: hours, motion: motion, width: width, landscape: landscape,
                  proxy: proxy, category: initialCategory, expanded: expand, detailsID: detail,
                  sort: initialSort, descending: descending)
            .id("top")
    }

    private var datebar: some View {
        HStack(spacing: theme.glass ? 8 : 4) {
            step(-1)
            Button { withAnimation(motion ? SpectrumStyle.motion(0.41) : nil) { calendar = true } } label: {
                HStack(spacing: 6) {
                    Text(WeeklyText.range(week.start))
                    Image(systemName: "chevron.down").font(.caption).foregroundStyle(theme.muted)
                }
                .font(theme.font(theme.glass ? 14 : 15, .bold)).lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: theme.glass ? 245 : .infinity, minHeight: 44).contentShape(Rectangle())
                .weeklyMaterial(theme, radius: 24, fill: .clear, interactive: true)
            }.accessibilityHint(L10n.text("Choose week"))
            step(1)
        }.frame(maxWidth: landscape ? 390 : .infinity)
            .padding(.top, landscape ? 0 : theme.glass ? 5 : 2)
            .padding(.bottom, landscape ? 9 : theme.glass ? 14 : 12)
    }

    private func changeWeek(_ n: Int) {
        let target = WeeklyText.shift(week.start, n)
        if target >= model.first && target <= model.current { model.refresh(select: target) }
    }

    private func step(_ n: Int) -> some View {
        let target = WeeklyText.shift(week.start, n)
        let disabled = target < model.first || target > model.current
        return Button { changeWeek(n) } label: {
            Image(systemName: n < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(theme == .classic ? theme.accent : theme.ink)
                .frame(width: 44, height: 44).contentShape(Rectangle())
                .weeklyMaterial(theme, radius: theme.apple ? 22 : 0, fill: theme.apple ? .clear : theme.panel, interactive: true)
        }.disabled(disabled).opacity(disabled ? 0.26 : 1)
            .keyboardShortcut(n < 0 ? .leftArrow : .rightArrow, modifiers: [])
            .accessibilityLabel(n < 0 ? L10n.text("Previous week") : L10n.text("Next week"))
    }
}

private struct WeeklyPageShift: ViewModifier {
    let date: Date
    let direction: Int
    let motion: Bool
    @State private var x: CGFloat = 0
    func body(content: Content) -> some View {
        content.offset(x: x).opacity(1 - Double(abs(x)) / 80)
            .onChange(of: date) { _ in
                guard motion else { return }
                x = CGFloat(direction * 32)
                DispatchQueue.main.async {
                    withAnimation(.timingCurve(0.22, 0.85, 0.23, 1, duration: 0.34)) { x = 0 }
                }
            }
    }
}

struct WeeklyPicker: View {
    @ObservedObject var model: WeeklyReportModel
    let theme: WeeklyTheme
    let close: () -> Void
    private var span: Int { max(0, (SpectrumDates.day(model.current) - SpectrumDates.day(model.first)) / 7) }

    var body: some View {
        let accent = model.week.accent(for: theme)
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.58).ignoresSafeArea().onTapGesture(perform: close)
            VStack(spacing: 12) {
                HStack {
                    Text(L10n.text("Choose week")).font(theme.font(22, .heavy, display: true))
                        .textCase(theme.apple ? nil : .uppercase)
                    Spacer()
                    Button(action: close) { Image(systemName: "xmark").frame(width: 44, height: 44) }
                        .keyboardShortcut(.cancelAction).accessibilityLabel(L10n.text("Close"))
                }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0...span, id: \.self) { i in
                            let date = WeeklyText.shift(model.current, -i)
                            Button {
                                close()
                                if model.week.start != date { model.refresh(select: date) }
                            } label: {
                                WeeklyPickerRow(date: date, checked: date == model.week.start, theme: theme,
                                                accent: accent, known: model.loadedWeek(date))
                            }.accessibilityAddTraits(date == model.week.start ? .isSelected : [])
                            Divider()
                        }
                    }
                }.frame(maxHeight: min(475, CGFloat(span + 1) * 63))
            }.padding(.horizontal, theme.apple ? 18 : 16)
                .padding(.top, 16).padding(.bottom, 22)
                .weeklyMaterial(theme, radius: theme.apple ? 26 : 0,
                                fill: theme.apple ? theme.panel : WeeklyPlot.color(0x1b1e19))
                .overlay(alignment: .top) {
                    if !theme.apple { accent.frame(height: 2) }
                }
                .background(alignment: .bottom) {
                    theme.panel.frame(height: 26).ignoresSafeArea(edges: .bottom)
                }
        }.buttonStyle(.plain).foregroundStyle(theme.ink)
            .accessibilityAction(.escape, close)
    }
}

private struct WeeklyPickerRow: View {
    let date: Date
    let checked: Bool
    let theme: WeeklyTheme
    let accent: Color
    let known: SpectrumWeek?
    @State private var artist = ""
    @State private var id: UUID?
    @State private var time = ""
    var body: some View {
        HStack(spacing: 12) {
            WeeklyArt(id: id).frame(width: 42, height: 42).clipShape(RoundedRectangle(cornerRadius: theme.apple ? 6 : 0))
            VStack(alignment: .leading, spacing: 4) {
                let year = Calendar(identifier: .gregorian).component(.year, from: date)
                let currentYear = Calendar(identifier: .gregorian).component(.year, from: Date())
                Text(WeeklyText.range(date) + (year == currentYear ? "" : " · \(String(year))"))
                    .font(.subheadline.bold())
                    .foregroundStyle(checked ? accent : theme.ink)
                Text(time + (artist.isEmpty ? "" : " · " + artist)).font(.caption).foregroundStyle(theme.muted)
            }.lineLimit(1).minimumScaleFactor(0.75)
            Spacer()
            if checked { Image(systemName: "checkmark").foregroundStyle(accent) }
        }.frame(height: 62).contentShape(Rectangle())
        .task(id: date) {
            let summary: SpectrumWeek?
            if let known { summary = known }
            else { summary = try? await SpectrumStatistics.shared.week(start: date) }
            if let value = summary, !Task.isCancelled {
                time = WeeklyText.time(value.total)
                artist = value.artist.first?.name ?? ""
                id = value.track.first?.trackID
            }
        }
    }
}
