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
    @State private var timedLines = Set<Int>()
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
            if wordMode && !raw.isEmpty && (timedLines.isEmpty || active.map { !timedLines.contains($0) } == true) {
                Text(L10n.text("Offline no word times")).font(.caption).foregroundStyle(.secondary)
            }
            if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(L10n.text("No lyrics. Find or recognize them in Edit song.")).font(.subheadline).foregroundStyle(.secondary)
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
                                    if i == active && wordMode && timedLines.contains(i) {
                                        OfflineWordLine(line: line, clock: clock, accent: accent)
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
            .task(id: raw) {
                parsed = TimedLyrics.parse(raw)
                timedLines = Set(parsed.indices.filter { i in
                    let words = parsed[i].words
                    return !words.isEmpty && words.allSatisfy { $0.linked && $0.time >= parsed[i].time }
                })
                manualScroll = false
                active = TimedLyrics.index(at: clock.time, in: parsed)
            }
            .onReceive(clock.$time) { time in
                let next = TimedLyrics.index(at: time, in: parsed)
                if next != active { active = next }
            }
    }
    private func lyricFont(_ highlighted: Bool) -> Font {
        let font = Font.system(size: vinyl ? (full ? 31 : 23) : (highlighted ? (full ? 34 : 29) : (full ? 29 : 23)), weight: .bold)
        return vinyl ? font : font.italic()

    }
}

/// Only the currently highlighted row listens for individual word changes.
/// Keep the original spacing, including scripts that do not use spaces.
private struct OfflineWordLine: View {
    let line: TimedLyricLine
    let clock: OfflinePlaybackClock
    let accent: Color
    @State private var current: Int?
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        highlighted
            .accessibilityLabel(line.text)
            .animation(reduced ? nil : .easeOut(duration: 0.18), value: current)
            .onReceive(clock.$time) { time in
                let index = line.words.lastIndex { $0.time <= time }
                if current != index { current = index }
            }
    }

    private var highlighted: Text {
        var result = Text("")
        var cursor = line.text.startIndex
        for (index, word) in line.words.enumerated() {
            guard let range = line.text.range(of: word.text, range: cursor..<line.text.endIndex) else {
                return Text(line.text).foregroundColor(accent)
            }
            let tint = current == index ? Color.white : accent.opacity(index < (current ?? -1) ? 1 : 0.42)
            result = result + Text(String(line.text[cursor..<range.upperBound])).foregroundColor(tint)
            cursor = range.upperBound
        }
        return result + Text(String(line.text[cursor...])).foregroundColor(accent)
    }
}
