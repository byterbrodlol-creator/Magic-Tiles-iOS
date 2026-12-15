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
    private var displayed: [Int] {
        if full { return Array(parsed.indices) }
        let i = min(max(0, active ?? 0), parsed.count)
        return Array(i..<min(parsed.count, i + 4))
    }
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
            if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(L10n.text("No lyrics. Find or recognize them in Edit song.")).font(.subheadline).foregroundStyle(.secondary)
            } else if parsed.isEmpty {
                if full {
                    ScrollView {
                        Text(raw).font(vinyl ? .title3.bold() : .title3.bold().italic()).foregroundStyle(.white.opacity(0.9))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    Text(raw).font(vinyl ? .title3.bold() : .title3.bold().italic()).foregroundStyle(.white.opacity(0.9)).lineLimit(8)
                }
            } else {
                ScrollViewReader { proxy in
                    let rows = LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(displayed, id: \.self) { i in
                            Button { seek(parsed[i].time) } label: {
                                Text(parsed[i].text).font(lyricFont(i == active))
                                    .foregroundStyle(i == active ? accent : .white.opacity(0.54))
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            }.buttonStyle(.plain).id(i)
                        }
                    }
                    if full {
                        ScrollView { rows }
                            .onChange(of: active) { i in
                                if let i = i { withAnimation(reduced ? nil : .easeOut(duration: 0.25)) { proxy.scrollTo(i, anchor: .center) } }
                            }
                            .onAppear { if let i = active { proxy.scrollTo(i, anchor: .center) } }
                    } else { rows.animation(reduced ? nil : .easeOut(duration: 0.24), value: active) }
                }
            }
        }.padding(vinyl ? 0 : 16).background(vinyl ? Color.clear : SpectrumStyle.mix(SpectrumStyle.surface, accent, 0.12))
            .task(id: raw) {
                parsed = TimedLyrics.parse(raw)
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
