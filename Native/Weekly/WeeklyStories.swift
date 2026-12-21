import SwiftUI

struct WeeklyStories: View {
    let week: SpectrumWeek
    let theme: WeeklyTheme
    let name: String
    let avatar: ProfileAvatar
    let motion: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var cards: [WeeklyStoryCard] = []
    @State private var clock: WeeklyStoryTimeline
    @State private var paused = false
    @State private var sharing = false
    @State private var entered = false
    @State private var pressStart = Date.distantPast
    @State private var stillScene = false
    @GestureState private var held = false

    init(week: SpectrumWeek, previous: SpectrumWeek, theme: WeeklyTheme, name: String,
         avatar: ProfileAvatar, hours: Bool, compare: Bool, motion: Bool, initialScene: Int = 0) {
        // Story copy always uses minutes on the first frame and a compact
        // hours/minutes format elsewhere, independent of dashboard switches.
        self.week = week
        self.theme = theme
        self.name = name
        self.avatar = avatar
        self.motion = motion
        _clock = State(initialValue: WeeklyStoryTimeline(index: initialScene))
    }

    private var moving: Bool { motion && !reduced }
    private var playing: Bool { !cards.isEmpty && !paused && !held && !sharing && phase == .active }

    var body: some View {
        GeometryReader { proxy in
            let safe = proxy.safeAreaInsets
            let size = CGSize(width: proxy.size.width + safe.leading + safe.trailing,
                              height: proxy.size.height + safe.top + safe.bottom)
            ZStack {
                Color.storyRGB(0x08090b)
                if cards.indices.contains(clock.index) {
                    let card = cards[clock.index]
                    WeeklyStoryScene(card: card, theme: theme,
                                     elapsed: !moving || stillScene ? .infinity : clock.elapsed,
                                     reverse: clock.reverse, size: size, insets: safe)
                    controls(card, size: size, safe: safe)
                } else {
                    ProgressView().tint(.white)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(StoryOpening(progress: entered ? 1 : 0))
            .opacity(entered ? 1 : 0.55)
            .ignoresSafeArea()
        }
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .buttonStyle(WeeklyPlotPress(motion: moving))
        .accessibilityAction(.escape) { dismiss() }
        .onAppear {
            if cards.isEmpty {
                paused = !moving || voiceOver
                stillScene = paused
            }
            withAnimation(moving ? WeeklyPlot.enter(0.38) : nil) { entered = true }
        }
        .task {
            guard cards.isEmpty else { return }
            await WeeklyStoryCard.preload(week)
            guard !Task.isCancelled else { return }
            cards = (0..<WeeklyStoryTimeline.count).map { WeeklyStoryCard(week: week, index: $0) }
            announce()
        }
        .task(id: playing) {
            guard playing else { return }
            var last = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 33_333_333) } catch { return }
                guard playing, !Task.isCancelled else { return }
                let now = ProcessInfo.processInfo.systemUptime
                let before = clock.index
                if clock.advance(now - last) { dismiss(); return }
                if before != clock.index { stillScene = false; announce() }
                last = now
            }
        }
        .onChange(of: moving) { if !$0 { paused = true; stillScene = true } }
        .onChange(of: voiceOver) { if $0 { paused = true; stillScene = true } }
        .fullScreenCover(isPresented: $sharing) {
            if cards.indices.contains(clock.index) {
                WeeklyStoryPreview(card: cards[clock.index], theme: theme, motion: moving)
            }
        }
    }

    private func announce() {
        guard voiceOver, cards.indices.contains(clock.index) else { return }
        let card = cards[clock.index]
        let description = L10n.format("story.page", Int64(clock.index + 1))
        UIAccessibility.post(notification: .announcement, argument: "\(description). \(card.label). \(card.heading). \(card.caption)")
    }

    private func perform(_ action: WeeklyStoryTimeline.Action) {
        guard !sharing, action != .stay else { return }
        if clock.apply(action) { dismiss(); return }
        stillScene = paused
        announce()
    }

    private func controls(_ card: WeeklyStoryCard, size: CGSize, safe: EdgeInsets) -> some View {
        let wide = size.height <= 510 && size.width >= 540
        return VStack(spacing: 0) {
            header(card, wide: wide)
            Color.clear.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($held) { _, state, _ in state = true }
                    .onChanged { value in
                        if value.translation == .zero { pressStart = value.time }
                    }
                    .onEnded { value in
                        perform(WeeklyStoryTimeline.gesture(
                            x: value.translation.width, y: value.translation.height,
                            left: value.startLocation.x < (size.width - safe.leading - safe.trailing) * 0.5,
                            held: value.time.timeIntervalSince(pressStart)))
                    })
                .accessibilityHidden(true)
            footer(tone: card.tone, narrow: size.width <= 360)
                .padding(.bottom, wide ? 0 : 12)
        }
        .padding(safe)
        .background(alignment: .top) {
            LinearGradient(colors: [.black.opacity(0.4), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: safe.top + 75).allowsHitTesting(false)
        }
    }

    private func header(_ card: WeeklyStoryCard, wide: Bool) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 5) {
                ForEach(0..<WeeklyStoryTimeline.count, id: \.self) { i in
                    Capsule().fill(.white.opacity(0.27))
                        .overlay(Capsule().fill(.white).scaleEffect(x: clock.progress(i), anchor: .leading))
                }
            }.frame(height: 3).accessibilityHidden(true)
            HStack(spacing: 7) {
                avatar.frame(width: 30, height: 30).clipShape(Circle())
                    .padding(2).background(Color.storyRGB(0x0d0e0e), in: Circle())
                    .overlay(Circle().strokeBorder(.white, lineWidth: 1))
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(theme.font(14, .bold))
                    Text(card.range).font(theme.font(11, .medium)).foregroundStyle(Color(white: 0.92))
                }.lineLimit(1).padding(.leading, 4)
                Spacer(minLength: 0)
                Button { paused.toggle() } label: {
                    StoryCircle(symbol: paused ? "play" : "pause", theme: theme)
                }
                .accessibilityIdentifier("weekly.story.pause")
                .keyboardShortcut(.space, modifiers: [])
                .accessibilityLabel(paused ? L10n.text("story.resume") : L10n.text("Pause"))
                Button { dismiss() } label: { StoryCircle(symbol: "xmark", theme: theme) }
                    .accessibilityIdentifier("weekly.story.close")
                    .keyboardShortcut(.cancelAction).accessibilityLabel(L10n.text("story.close"))
            }
        }.padding(.horizontal, 15).padding(.top, wide ? 7 : 14).padding(.bottom, 6)
    }

    private func footer(tone: Color, narrow: Bool) -> some View {
        HStack(spacing: 0) {
            Button { perform(.back) } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 46).contentShape(Rectangle())
            }
            .keyboardShortcut(.leftArrow, modifiers: [])
            .opacity(clock.index == 0 ? 0.26 : 1).disabled(clock.index == 0)
            .accessibilityLabel(L10n.text("story.back"))
            Text(verbatim: "\(clock.index + 1) / 5").font(theme.font(12)).monospacedDigit()
                .padding(.horizontal, narrow ? 2 : 5)
                .accessibilityLabel(L10n.format("story.page", Int64(clock.index + 1)))
            Button { perform(.next) } label: {
                Group {
                    if clock.index == 4 { Text(L10n.text("story.done")).padding(.horizontal, 6) }
                    else { Image(systemName: "chevron.right") }
                }.frame(minWidth: 44, minHeight: 46).contentShape(Rectangle())
            }
            .keyboardShortcut(.rightArrow, modifiers: [])
            .accessibilityLabel(clock.index == 4 ? L10n.text("story.done") : L10n.text("story.next"))
            Spacer(minLength: 6)
            Button { sharing = true } label: {
                HStack(spacing: 7) {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 17))
                    Text(L10n.text("story.share")).font(theme.font(narrow ? 13 : 14, theme.apple ? .semibold : .bold))
                }
                .padding(.horizontal, narrow ? 11 : 16).frame(minHeight: 44)
                .storyAction(theme, tone: tone, primary: true, onScene: true)
            }
            .disabled(sharing).opacity(sharing ? 0.6 : 1)
            .accessibilityLabel(L10n.text("story.shareCurrent"))
        }
        .font(theme.font(narrow ? 13 : 14, .semibold)).tracking(-0.2)
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, narrow ? 11 : 18)
    }
}

private struct StoryOpening: Shape {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    func path(in rect: CGRect) -> Path {
        let p = 1 - progress
        let box = CGRect(x: rect.width * 0.05 * p, y: rect.height * 0.18 * p,
                         width: rect.width * (1 - 0.1 * p), height: rect.height * (1 - 0.68 * p))
        return Path(roundedRect: box, cornerRadius: 14 * p)
    }
}

struct StoryCircle: View {
    let symbol: String
    let theme: WeeklyTheme
    var body: some View {
        let fill = theme.glass ? Color.storyRGB(0x111117).opacity(0.51)
            : theme.apple ? Color.storyRGB(0x27272c) : Color.storyRGB(0x0b0c0d).opacity(0.33)
        Image(systemName: symbol).font(.system(size: 18, weight: .medium))
            .frame(width: 44, height: 44)
            .weeklyMaterial(theme, radius: theme.apple ? 22 : 0, fill: fill, interactive: true)
            .contentShape(Rectangle())
    }
}
