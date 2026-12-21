import SwiftUI

struct WeeklyPersonal: View {
    @State private var songs: [SpectrumRank] = []
    @AppStorage(MusicAppearance.key) private var appearance = MusicAppearance.spectrum
    @State private var refresh = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !songs.isEmpty {
                Text(L10n.text("Latest week")).font(.headline)
                ForEach(songs) { song in
                    HStack(spacing: 12) {
                        WeeklyArt(id: song.trackID).frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: appearance.effective.apple ? 7 : 0))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: song.name).font(.subheadline.bold())
                            Text(verbatim: song.sub).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Text(WeeklyPlot.time(song.minutes)).font(.caption.bold())
                    }.lineLimit(1).accessibilityElement(children: .combine)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: SpectrumStatistics.didChange)) { _ in
            refresh += 1
        }
        .task(id: refresh) {
            let result = try? await SpectrumStatistics.shared.week(start: Date())
            if !Task.isCancelled { songs = Array(result?.track.prefix(3) ?? []) }
        }
    }
}
