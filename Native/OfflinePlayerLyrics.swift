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
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @ScaledMetric(relativeTo: .title) private var appleLineSize: CGFloat = 31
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
                                guard !manualScroll, !(appleMotion && voiceOver), let i else { return }
                                let motion: Animation = appleMotion ? .easeInOut(duration: 0.36) : .easeOut(duration: 0.25)
                                withAnimation(reduced ? nil : motion) { proxy.scrollTo(i, anchor: .center) }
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
        if appleMotion {
            // Fixed typography keeps line breaks and row heights unchanged.
            // The overlay is paint only and never contributes a second layout.
            Text(line.text)
                .foregroundColor(accent)
                .opacity(showWords ? 0 : selected ? 1 : 0.55)
                .overlay(alignment: .leading) {
                    if showWords {
                        OfflineWordLine(text: line.text, words: words, clock: clock, accent: accent, smooth: true)
                            .transition(.opacity).accessibilityHidden(true)
                    }
                }
                .font(.system(size: appleLineSize, weight: .bold))
                .animation(reduced ? nil : .easeInOut(duration: 0.24), value: selected)
        } else {
            Group {
                if showWords {
                    OfflineWordLine(text: line.text, words: words, clock: clock, accent: accent)
                } else {
                    Text(line.text).foregroundColor(selected ? accent : .white.opacity(0.54))
                }
            }.font(lyricFont(selected))
        }
    }

    private func lyricFont(_ highlighted: Bool) -> Font {
        let font = Font.system(size: full ? 31 : 23, weight: highlighted ? .bold : .semibold)
        return vinyl ? font : font.italic()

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
