import SwiftUI

/// Built once per lyric revision, not on the render thread or playback ticks.
/// Player timing is the same as the game; schedules remain display-only.
private struct PreparedPlayerLyrics: Sendable {
    let lines: [TimedLyricLine]
    let words: [[TimedLyricWord]]
    let ends: [Double]
    let hasVisualWords: Bool
    let blank: Bool

    init?(_ raw: String) {
        guard !Task.isCancelled else { return nil }
        let lines = TimedLyrics.parse(raw)
        var ends: [Double] = [], words: [[TimedLyricWord]] = []
        var visual = false
        ends.reserveCapacity(lines.count)
        words.reserveCapacity(lines.count)
        for i in lines.indices {
            guard !Task.isCancelled else { return nil }
            let end = TimedLyrics.displayEnd(i, in: lines)
            let cues = LyricWords.playerAnimationSchedule(lines[i], end: end)
            ends.append(end)
            words.append(cues)
            if !visual && !cues.isEmpty && !cues.contains(where: \.linked) { visual = true }
        }
        self.lines = lines
        self.words = words
        self.ends = ends
        hasVisualWords = visual
        blank = raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Same checks as TimedLyrics.visibleIndex, but duration/word counts
    /// are cached rather than re-tokenized every 100 ms.
    func visibleIndex(at time: Double) -> Int? {
        guard time.isFinite, let i = TimedLyrics.index(at: time, in: lines),
              !lines[i].text.isEmpty, time < ends[i] else { return nil }
        return i
    }
}

/// The original LRC parser remains the source of truth. Untimed lyrics
/// are shown as plain text, never assigned invented timestamps.
struct OfflinePlayerLyrics: View {
    let raw: String
    let accent: Color
    let clock: OfflinePlaybackClock
    let full: Bool
    var vinyl = false
    var appleMotion = false
    var seek: (Double) -> Void
    var expand: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var document: PreparedPlayerLyrics?
    private var parsed: [TimedLyricLine] { document?.lines ?? [] }
    @State private var active: Int?
    @State private var manualScroll = false

    @AppStorage("offline.wordMode") private var wordMode = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !full {
                HStack {
                    Text(L10n.text("Lyrics")).font(vinyl ? .system(size: 12, weight: .bold, design: .monospaced) : .title3.bold().italic()).foregroundStyle(vinyl ? accent : .white)
                    Spacer()
                    Button(action: expand) { OfflineGlyph("arrow.up.left.and.arrow.down.right", size: 20).frame(width: 44, height: 44) }
                        .buttonStyle(.plain).accessibilityLabel(L10n.text("Offline expand lyrics"))
                }
            }
            if wordMode, let document, !document.blank {
                // Keep the disclosure stable while transitioning across lines.
                if parsed.isEmpty || document.hasVisualWords {
                    Text(L10n.text(parsed.isEmpty ? "Offline no word times" : "Offline visual word animation"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if document == nil {
                // In particular, do not briefly display raw LRC markup as plain text.
                Color.clear.frame(height: 44).accessibilityHidden(true)
            } else if document?.blank == true {
                Text(L10n.text("No lyrics available")).font(.subheadline).foregroundStyle(.secondary)
            } else if parsed.isEmpty {
                if full {
                    ScrollView {
                        Text(raw).font(vinyl ? .title3.bold() : .title3.bold().italic()).foregroundStyle(.white.opacity(0.9))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    Text(raw).font(vinyl ? .title3.bold() : .title3.bold().italic()).foregroundStyle(.white.opacity(0.9)).fixedSize(horizontal: false, vertical: true)
                }
            } else if appleMotion, let document {
                AppleTimedLyrics(document: document, active: active, clock: clock,
                                 accent: accent, wordMode: wordMode, seek: seek)
            } else {
                ScrollViewReader { proxy in
                    let snapshot = document
                    let lines = snapshot?.lines ?? []
                    let rows = LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(lines.indices, id: \.self) { i in
                            let line = lines[i]
                            Button { manualScroll = false; seek(line.time) } label: {
                                lyricRow(line, index: i, words: snapshot?.words[i] ?? [])
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .accessibilityLabel(Text(line.text))
                                .accessibilityAddTraits(i == active ? .isSelected : [])
                                .id(i)
                        }
                    }
                    if full {
                        ScrollView { rows }
                            .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in manualScroll = true })
                            .onChange(of: active) { i in
                                guard !manualScroll, let i else { return }
                                withAnimation(reduced ? nil : .easeOut(duration: 0.25)) { proxy.scrollTo(i, anchor: .center) }
                            }
                            .onAppear { if let i = active { proxy.scrollTo(i, anchor: .center) } }
                    } else { rows.animation(reduced ? nil : .easeOut(duration: 0.22), value: active) }
                }
            }
        }.padding(full ? 0 : 16)
            .frame(minHeight: full ? nil : 200, alignment: .topLeading)
            .background(full ? Color.clear : SpectrumStyle.mix(SpectrumStyle.surface, accent, 0.12))
            .animation(reduced ? nil : OfflineAccentMotion.transition, value: accent)
            .task(id: raw) {
                document = nil
                manualScroll = false
                active = nil
                let input = raw
                let job = Task.detached(priority: .userInitiated) { PreparedPlayerLyrics(input) }
                let next = await withTaskCancellationHandler(operation: { await job.value }, onCancel: { job.cancel() })
                guard !Task.isCancelled, let next else { return }
                document = next
                active = next.visibleIndex(at: clock.time)
            }
            .onReceive(clock.$time) { time in
                let next = document?.visibleIndex(at: time)
                if next != active { active = next }
            }
    }

    @ViewBuilder private func lyricRow(_ line: TimedLyricLine, index: Int, words: [TimedLyricWord]) -> some View {
        let selected = active == index
        let showWords = wordMode && selected && !words.isEmpty
        Group {
            if showWords {
                OfflineWordLine(text: line.text, words: words, clock: clock, accent: accent)
            } else {
                Text(line.text).foregroundColor(selected ? accent : .white.opacity(0.54))
            }
        }.font(lyricFont(selected))
    }

    private func lyricFont(_ highlighted: Bool) -> Font {
        let font = Font.system(size: full ? 31 : 23, weight: highlighted ? .bold : .semibold)
        return vinyl ? font : font.italic()

    }
}

/// Follow the singer above the middle of the viewport, leaving room to read ahead.
/// Only a change of line moves the scroll view. Word updates live in the active row.
private struct AppleTimedLyrics: View {
    let document: PreparedPlayerLyrics
    let active: Int?
    let clock: OfflinePlaybackClock
    let accent: Color
    let wordMode: Bool
    let seek: (Double) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .title) private var lineSize: CGFloat = 31
    @GestureState private var dragging = false
    @State private var browsing = false
    @State private var centered: Int?
    private let anchor = UnitPoint(x: 0.5, y: 0.30)
    private var focus: Int? { browsing || voiceOver ? nil : active }
    private var waiting: Bool { browsing && !dragging && !voiceOver }

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    rows
                        .padding(.top, max(0, geo.size.height - 44) * anchor.y)
                        .padding(.bottom, max(0, geo.size.height - 44) * (1 - anchor.y))
                }
                .mask(edgeFade)
                .simultaneousGesture(DragGesture(minimumDistance: 8)
                    .updating($dragging) { _, value, _ in value = true })
                .onChange(of: dragging) { if $0 { browsing = true } }
                .task(id: waiting) {
                    guard waiting else { return }
                    do { try await Task.sleep(nanoseconds: 3_500_000_000) } catch { return }
                    if !Task.isCancelled { browsing = false }
                }
                .onAppear {
                    centered = focus
                    if let focus { proxy.scrollTo(focus, anchor: anchor) }
                }
                .onChange(of: focus) { next in
                    // Skip the ripple on seeks, interruptions and resume after browsing.
                    let adjacent = centered.map { $0 + 1 } == next && next != nil
                    withAnimation(adjacent && !reduced ? .easeInOut(duration: 0.52) : nil) { centered = next }
                    guard let next else { return }
                    withAnimation(reduced ? nil : .spring(response: adjacent ? 0.57 : 0.43,
                                                           dampingFraction: 0.92)) {
                        proxy.scrollTo(next, anchor: anchor)
                    }
                }
            }
        }
    }

    private var edgeFade: LinearGradient {
        let edge = Color.white.opacity(contrast == .increased || voiceOver || browsing ? 1 : 0.08)
        return LinearGradient(stops: [
            .init(color: edge, location: 0), .init(color: .white, location: 0.08),
            .init(color: .white, location: 0.88), .init(color: edge, location: 1)
        ], startPoint: .top, endPoint: .bottom)
    }

    private var rows: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(document.lines.indices, id: \.self) { i in
                let line = document.lines[i]
                let rank = min(5, max(0, i - (centered ?? i) + 1))
                Button {
                    seek(line.time)
                    browsing = false
                } label: {
                    row(line, at: i)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(line.text))
                .accessibilityAddTraits(i == active ? .isSelected : [])
                .modifier(LyricLag(rank: CGFloat(rank)))
                .id(i)
            }
        }
    }

    private func row(_ line: TimedLyricLine, at i: Int) -> some View {
        let selected = active == i
        let words = document.words[i]
        let showWords = wordMode && selected && !words.isEmpty
        let distance = focus.map { abs($0 - i) } ?? 0
        let dimmed = contrast == .increased || voiceOver || browsing ? 0.78 : distance > 1 ? 0.42 : 0.54
        // Paint the highlight over a constant text layout so neither line wraps
        // nor row heights jump at a boundary, even with Dynamic Type.
        return Text(line.text)
            .opacity(showWords ? 0 : selected ? 1 : dimmed)
            .overlay(alignment: .leading) {
                if showWords {
                    if #available(iOS 18, *), !reduced, !voiceOver {
                        AppleWordSweep(text: line.text, words: words, end: document.ends[i], clock: clock)
                            .accessibilityHidden(true)
                    } else {
                        OfflineWordLine(text: line.text, words: words, clock: clock, accent: accent, smooth: true)
                            .accessibilityHidden(true)
                    }
                }
            }
            .foregroundStyle(accent)
            .font(.system(size: lineSize, weight: .bold))
            .scaleEffect(distance == 0 || reduced ? 1 : 0.955, anchor: .leading)
            .animation(reduced ? nil : .spring(response: 0.44, dampingFraction: 0.9), value: distance)
    }
}

/// Delay the following rows progressively during one forward step. The effect
/// is zero at both endpoints, so it never changes the scroll target or layout.
private struct LyricLag: GeometryEffect {
    var rank: CGFloat
    var animatableData: CGFloat {
        get { rank }
        set { rank = newValue }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        // As each rank decreases by one, later rows peak a little later.
        let step = floor(rank)
        let phase = pow(1 - (rank - step), 1 + step * 0.42)
        let delay = 4 * phase * (1 - phase) * min(14, (step + 1) * 3)
        return ProjectionTransform(CGAffineTransform(translationX: 0, y: delay))
    }
}

@available(iOS 18, *)
private struct LyricCue: TextAttribute {
    let start: Double
    let end: Double
}

@available(iOS 18, *)
private struct AppleWordSweep: View {
    let marked: Text
    let clock: OfflinePlaybackClock
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var time: Double

    init(text: String, words: [TimedLyricWord], end: Double, clock: OfflinePlaybackClock) {
        self.clock = clock
        _time = State(initialValue: clock.time)
        marked = Self.mark(text, words: words, end: end)
    }

    // Keep punctuation, spacing and equal-time groups intact. Build the marked
    // Text once on activation, outside the clock subscription and rendering loop.
    private static func mark(_ text: String, words: [TimedLyricWord], end: Double) -> Text {
        var result = Text("")
        var cursor = text.startIndex
        var index = 0
        while index < words.count {
            let start = words[index].time
            let first = cursor
            repeat {
                guard let range = text.range(of: words[index].text, range: cursor..<text.endIndex) else {
                    return Text(text)
                }
                cursor = range.upperBound
                index += 1
            } while index < words.count && words[index].time == start
            let stop = index < words.count ? words[index].time : end
            let cue = LyricCue(start: start, end: min(start + 1.15, stop))
            result = result + Text(String(text[first..<cursor])).customAttribute(cue)
        }
        return result + Text(String(text[cursor...]))
    }

    var body: some View {
        marked.textRenderer(LyricSweepRenderer(time: time, idleOpacity: contrast == .increased ? 0.82 : 0.60))
            .onReceive(clock.$time) { next in
                guard next.isFinite, next != time else { return }
                // Interpolate normal 100 ms ticks. Scrubs jump to the new cue.
                let delta = next - time
                let smooth = delta > 0 && delta < 0.22
                withAnimation(smooth ? .linear(duration: min(delta, 0.1)) : nil) { time = next }
            }
    }
}

@available(iOS 18, *)
private struct LyricSweepRenderer: TextRenderer {
    var time: Double
    let idleOpacity: Double
    var animatableData: Double {
        get { time }
        set { time = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            for run in line {
                guard let cue = run[LyricCue.self], time < cue.end else {
                    context.draw(run)
                    continue
                }
                guard time > cue.start else {
                    var dim = context
                    dim.opacity *= idleOpacity
                    dim.draw(run)
                    continue
                }
                // Only the current cue needs per-glyph work. Native layout
                // preserves ligatures, wrapping and right-to-left shaping.
                let bounds = run.typographicBounds.rect
                let progress = (time - cue.start) / (cue.end - cue.start)
                for glyph in run {
                    let x = glyph.typographicBounds.rect.midX
                    let distance = run.layoutDirection == .rightToLeft ? bounds.maxX - x : x - bounds.minX
                    let fraction = Double(distance / max(1, bounds.width))
                    let fill = min(1, max(0, (progress * 1.6 - fraction) / 0.6))
                    var ink = context
                    ink.opacity *= idleOpacity + (1 - idleOpacity) * fill
                    ink.translateBy(x: 0, y: -1.6 * CGFloat(4 * fill * (1 - fill)))
                    ink.draw(glyph, options: .disablesSubpixelQuantization)
                }
            }
        }
    }
}

/// Only the currently highlighted row listens for individual word changes.
/// Keep the original spacing, including scripts that do not use spaces.
private struct OfflineWordLine: View {
    let text: String
    let words: [TimedLyricWord]
    let clock: OfflinePlaybackClock
    let accent: Color
    var smooth = false
    @State private var current: Int?
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        Group {
            if smooth && !reduced {
                ZStack(alignment: .leading) {
                    highlighted.id(current).transition(.opacity)
                }
            } else { highlighted }
        }
            .accessibilityLabel(text)
            .animation(reduced ? nil : .easeOut(duration: 0.18), value: current)
            .onReceive(clock.$time) { time in
                let index = LyricWords.index(at: time, in: words)
                if current != index { current = index }
            }
    }

    private var highlighted: Text {
        var result = Text("")
        var cursor = text.startIndex
        let currentTime = current.flatMap { words.indices.contains($0) ? words[$0].time : nil }
        for word in words {
            guard let range = text.range(of: word.text, range: cursor..<text.endIndex) else {
                return Text(text).foregroundColor(accent)
            }
            let tint: Color
            if let currentTime {
                tint = currentTime == word.time ? .white : accent.opacity(word.time < currentTime ? 1 : 0.42)
            } else {
                tint = accent.opacity(0.42)
            }
            result = result + Text(String(text[cursor..<range.upperBound])).foregroundColor(tint)
            cursor = range.upperBound
        }
        return result + Text(String(text[cursor...])).foregroundColor(accent)
    }
}
