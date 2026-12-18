import Foundation
@main struct WaveRankingTests {
    private static func track(_ id: String, _ title: String, _ artist: String,
                              genre: String? = nil, mood: WaveMood? = nil,
                              playable: Bool = true) -> WaveCandidate {
        return WaveCandidate(id: id, title: title, artist: artist, genre: genre,
                             mood: mood, duration: playable ? 180 : 600,
                             backend: .telegramQuery, canSave: false)
    }

    static func main() async {
        let a = track("a", "Alpha", "Blue", genre: "Hip-Hop/Rap", mood: .energy)
        let b = track("b", "Beta", "Blue feat. Guest", genre: "rap", mood: .calm)
        let c = track("c", "Alpha (feat. Guest)", "BLUE", genre: "Hip-Hop", mood: .energy)
        let d = track("d", "Delta", "Amber", genre: "Ambient", mood: .calm)
        let e = track("e", "Echo", "Slate", genre: "Folk")
        let f = track("f", "Foxtrot", "Slate", genre: "Folk", mood: .energy, playable: false)
        let pool = [a, b, c, d, e, f]
        func rank(_ input: [WaveCandidate]? = nil, mood: WaveMood = .any,
                  known: Set<String> = [], blocked: Set<String> = [],
                  artists: [String] = [], genres: [String] = [], limit: Int = 20) -> [String] {
            WaveRanking.rank(input ?? pool, mood: mood, known: known, blocked: blocked,
                            preferredArtists: artists, preferredGenres: genres, limit: limit).map(\.id)
        }
        precondition(rank(genres: ["hip hop"], limit: 1) == ["a"])
        precondition(rank(artists: ["BLUE"], limit: 1) == ["a"])
        precondition(Set(rank()) == ["a", "b", "d", "e"])
        precondition(rank() == rank(Array(pool.reversed())))
        precondition(rank(mood: .energy) == ["a"] && rank(mood: .joy).isEmpty)
        let alias = WaveRanking.identity(title: "ALPHA!", artist: "Blüé")
        precondition(rank(known: [alias], blocked: ["d"]) == ["b", "e"])
        precondition(rank([a, b], artists: ["Blue"]) == ["a", "b"])
        precondition(rank([a, a]).count == 1)
        precondition(Set(rank([a, track("remix", "Alpha (Remix)", "Blue")])) == ["a", "remix"])
        precondition(WaveCatalog.artistSeeds(["BLUE", "Blüé", "Amber", "Slate", "Red", "Unknown Artist"])
                     == ["BLUE", "Amber", "Slate"])
        precondition(WaveCatalog.artistSeeds(["Blue", "Amber", "Slate", "Red"], startAt: 3)
                     == ["Red", "Blue", "Amber"])
        precondition(WaveCatalog.artistSeeds(["Blue", "Amber"], startAt: 4) == ["Blue", "Amber"])
        for invalid in [0.0, 29, 481, 600, .infinity, .nan] {
            precondition(!WaveCatalog.fitsDuration(invalid))
            precondition(WaveCatalog.suggestion(title: "Signal", artist: "Blue",
                                                duration: invalid, preferredArtist: "BLUE") == nil)
        }
        let suggestion = WaveCatalog.suggestion(title: "Alpha (feat. Guest)", artist: "Blüé",
                                                duration: nil, preferredArtist: "Blue")
        precondition(suggestion.map { WaveCatalog.matches($0, a) } == true)
        precondition(suggestion.map { !WaveCatalog.matches($0, b) } == true)
        precondition(WaveCatalog.suggestion(title: "Alpha", artist: "Scope", duration: 180, preferredArtist: "Blue") == nil)
        precondition(WaveCatalog.suggestion(title: "/start", artist: "Blue", duration: 180, preferredArtist: "Blue") == nil)
        precondition(WaveCatalog.suggestion(title: "Alpha\n/start", artist: "Blue", duration: 180, preferredArtist: "Blue") == nil)
        precondition(WaveCatalog.suggestion(title: "Alpha", artist: "Blue", duration: 180, preferredArtist: "Blue")?.mood == nil)
        let work = WaveSearchWork(sourceCount: 2)
        precondition([0, 1, 2].map { work.fraction(completedSources: $0) } == [0.25, 0.5, 0.75])
        precondition(work.fraction(completedSources: 2, ranked: true) == 1)
        precondition(work.fraction(completedSources: 1, ranked: true) < 1)
        // An unknown provider length, inconsistent accounting, or validation
        // work is never advertised as a determinate file download.
        precondition(WaveTrackProgress.byteFraction(received: 24, total: 96) == 0.25)
        precondition(WaveTrackProgress.byteFraction(received: 0, total: 96) == 0)
        precondition(WaveTrackProgress.byteFraction(received: 96, total: 96) == 1)
        precondition(WaveTrackProgress.byteFraction(received: 10, total: nil) == nil)
        precondition(WaveTrackProgress.byteFraction(received: 10, total: 0) == nil)
        precondition(WaveTrackProgress.byteFraction(received: 97, total: 96) == nil)
        precondition(WaveTrackProgress.byteFraction(received: -1, total: 96) == nil)
        let nonTransferStages: [WaveTrackProgress.Stage] = [.stream, .verify, .importing]
        for stage in nonTransferStages {
            precondition(WaveTrackProgress(trackID: "test", title: "Test", stage: stage, fraction: 1).fraction == nil)
        }
        precondition(WaveTrackProgress(trackID: "test", title: "Test", stage: .download, fraction: .nan).fraction == nil)
        precondition(WaveTrackProgress(trackID: "test", title: "Test", stage: .download, fraction: 0.42).fraction == 0.42)

        let tick = WaveTrackProgress(trackID: "test", title: "Test", stage: .download, fraction: 0.253)
        func downloadTick(_ fraction: Double?) -> WaveTrackProgress {
            WaveTrackProgress(trackID: "test", title: "Test", stage: .download, fraction: fraction)
        }
        precondition(!downloadTick(0.251).shouldReplace(tick))
        precondition(!downloadTick(0.258).shouldReplace(tick))
        precondition(!downloadTick(nil).shouldReplace(tick))
        precondition(downloadTick(0.27).shouldReplace(tick))
        precondition(downloadTick(0).shouldReplace(downloadTick(nil)))
        precondition(WaveTrackProgress(trackID: "test", title: "Test", stage: .verify).shouldReplace(tick))

        // Legacy preferences can only affect affinity/suppression, not supply
        // candidates. The production backend type has no Archive case.
        let tg = TelegramMusicTrack(chatID: 1, messageID: 2, fileID: 3, title: "New TG", artist: "Blue",
                                   duration: 180, size: 96)
        let fromTG = WaveCandidate(id: "telegram:" + tg.id, title: tg.title, artist: tg.artist,
                                   duration: 180, backend: .telegram(tg), canSave: true)
        precondition(rank([fromTG], known: ["archive:legacy"]) == [fromTG.id])
        precondition(rank([fromTG], mood: .energy).isEmpty)
        print("Wave ranking and transfer progress tests passed")
    }
}
