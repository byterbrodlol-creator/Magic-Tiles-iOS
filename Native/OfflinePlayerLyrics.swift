import SwiftUI

/// The original LRC parser remains the source of truth. Untimed lyrics
/// are shown as plain text, never assigned invented timestamps.
struct OfflinePlayerLyrics: View {
    let raw: String
    let accent: Color
    @ObservedObject var clock: OfflinePlaybackClock
    let full: Bool
    var seek: (Double) -> Void
    var expand: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var parsed: [TimedLyricLine] = []

    private var active: Int? { TimedLyrics.index(at: clock.time, in: parsed) }
    private var displayed: [Int] {
        if full { return Array(parsed.indices) }
        let i = active ?? 0
        return Array(i..<min(parsed.count, i + 4))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !full {
                HStack {
                    Text(L10n.text("Lyrics")).font(.title3.bold()).italic()
                    Spacer()
                    Button(action: expand) { Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 44, height: 44) }
                        .buttonStyle(.plain).accessibilityLabel(L10n.text("Offline expand lyrics"))
                }
            }
            if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(L10n.text("No lyrics. Find or recognize them in Edit song.")).font(.subheadline).foregroundStyle(.secondary)
            } else if parsed.isEmpty {
                if full {
                    ScrollView {
                        Text(raw).font(.title3.bold()).italic().foregroundStyle(.white.opacity(0.9))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    Text(raw).font(.title3.bold()).italic().foregroundStyle(.white.opacity(0.9)).lineLimit(8)
                }
            } else {
                ScrollViewReader { proxy in
                    let rows = LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(displayed, id: \.self) { i in
                            Button { seek(parsed[i].time) } label: {
                                Text(parsed[i].text).font(.system(size: i == active ? (full ? 34 : 29) : (full ? 29 : 23), weight: .heavy)).italic()
                                    .foregroundStyle(i == active ? accent : .white.opacity(0.54))
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            }.buttonStyle(.plain).id(i)
                                .transition(reduced ? .identity : .offset(y: 9).combined(with: .opacity))
                        }
                    }
                    if full {
                        ScrollView { rows.animation(reduced ? nil : .easeOut(duration: 0.32), value: active) }
                            .onChange(of: active) { i in
                                if let i = i { withAnimation(reduced ? nil : .easeOut(duration: 0.25)) { proxy.scrollTo(i, anchor: .center) } }
                            }
                            .onAppear { if let i = active { proxy.scrollTo(i, anchor: .center) } }
                    } else { rows.animation(reduced ? nil : .easeOut(duration: 0.24), value: active) }
                }
            }
        }.padding(16).background(SpectrumStyle.mix(SpectrumStyle.surface, accent, 0.12))
            .task(id: raw) { parsed = TimedLyrics.parse(raw) }
    }
}
