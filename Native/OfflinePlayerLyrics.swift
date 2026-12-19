import SwiftUI

/// The original LRC parser remains the source of truth. Untimed lyrics
/// are shown as plain text, never assigned invented timestamps.
struct OfflinePlayerLyrics: View {
    let raw: String
    let accent: Color
    let clock: OfflinePlaybackClock
    let full: Bool
    var vinyl = false
    var seek: (Double) -> Void
    var expand: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var parsed: [TimedLyricLine] = []
    @State private var active: Int?
    @State private var manualScroll = false
    @State private var animatedWords: [[TimedLyricWord]] = []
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
            if wordMode && !raw.isEmpty {
                // Keep the disclosure stable while transitioning across lines.
                if parsed.isEmpty || animatedWords.contains(where: { !$0.isEmpty && !$0.contains(where: \.linked) }) {
                    Text(L10n.text(parsed.isEmpty ? "Offline no word times" : "Offline visual word animation"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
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
                    let rows = LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(parsed.indices, id: \.self) { i in
                            let line = parsed[i]
                            Button { manualScroll = false; seek(line.time) } label: {
                                Group {
                                    if i == active && wordMode && animatedWords.indices.contains(i) && !animatedWords[i].isEmpty {
                                        OfflineWordLine(text: line.text, words: animatedWords[i], clock: clock, accent: accent)
                                    } else {
                                        Text(line.text).foregroundColor(i == active ? accent : .white.opacity(0.54))
                                    }
                                }.font(lyricFont(i == active)).multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).id(i)
                        }
                    }
                    if full {
                        ScrollView { rows }
                            .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in manualScroll = true })
                            .onChange(of: active) { i in
                                if !manualScroll, let i = i { withAnimation(reduced ? nil : .easeOut(duration: 0.25)) { proxy.scrollTo(i, anchor: .center) } }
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
                let lines = TimedLyrics.parse(raw)
                parsed = lines
                animatedWords = lines.indices.map {
                    LyricWords.playerAnimationSchedule(lines[$0], end: TimedLyrics.displayEnd($0, in: lines))
                }
                manualScroll = false
                active = TimedLyrics.visibleIndex(at: clock.time, in: lines)
            }
            .onReceive(clock.$time) { time in
                let next = TimedLyrics.visibleIndex(at: time, in: parsed)
                if next != active { active = next }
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
    @State private var current: Int?
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        highlighted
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
