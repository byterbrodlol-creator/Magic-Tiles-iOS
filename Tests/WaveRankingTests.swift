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
        precondition(WaveCatalog.permitsNetwork(online: true, constrained: false, expensive: true, cellular: true))
        precondition(WaveCatalog.permitsNetwork(online: true, constrained: false, expensive: false, cellular: false))
        precondition(!WaveCatalog.permitsNetwork(online: true, constrained: true, expensive: true, cellular: true))
        precondition(!WaveCatalog.permitsNetwork(online: true, constrained: true, expensive: false, cellular: false))
        precondition(!WaveCatalog.permitsNetwork(online: true, constrained: false, expensive: true, cellular: false))
        precondition(!WaveCatalog.permitsNetwork(online: false, constrained: false, expensive: true, cellular: true))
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
        let firstSeeds = WaveCatalog.discoverySeeds(["Ricky Montgomery"], fallback: ["Daft Punk"], startAt: 0)
        precondition(firstSeeds == ["Ricky Montgomery", "Cavetown", "mxmtoon"])
        let nextSeeds = WaveCatalog.discoverySeeds(["Ricky Montgomery", "Rícky Montgomery"], fallback: ["Daft Punk"], startAt: 3)
        precondition(nextSeeds.count == 3 && nextSeeds.first == "Ricky Montgomery" && nextSeeds != firstSeeds)
        precondition(!WaveCatalog.permitsArtist("Rícky Montgomery", active: "Ricky Montgomery", upcoming: []))
        precondition(WaveCatalog.permitsArtist("Cavetown", active: "Ricky Montgomery", upcoming: []))
        precondition(!WaveCatalog.permitsArtist("Ricky Montgomery feat. Guest", active: "Cavetown",
                                                 upcoming: ["Ricky Montgomery", "mxmtoon"]))
        precondition(WaveCatalog.permitsArtist("Wallows", active: "Ricky Montgomery",
                                                upcoming: ["Cavetown", "mxmtoon"]))
        let knownArtists = ["Ricky Montgomery", "Cavetown", "Wallows", "boy pablo"]
        let varied = WaveCatalog.discoverySeeds(knownArtists, related: ["Cavetown", "Dayglow"],
                                               fallback: ["Daft Punk"], startAt: 0)
        precondition(varied == ["Ricky Montgomery", "Cavetown", "Dayglow"])
        let rotatingNeighbors = ["Dayglow", "Fazerdaze", "Soccer Mommy"]
        let firstRelated = WaveCatalog.discoverySeeds(knownArtists, related: rotatingNeighbors, fallback: [], startAt: 0)
        let nextRelated = WaveCatalog.discoverySeeds(knownArtists, related: rotatingNeighbors, fallback: [], startAt: 3)
        precondition(firstRelated.last == "Dayglow" && nextRelated.last == "Fazerdaze")
        let singletonPool = ["Ricky Montgomery", "Rícky Montgomery", "Ricky Montgomery feat. Guest"]
        var simulatedQueue: [String] = []
        for artist in singletonPool + ["mxmtoon", "Cavetown"] {
            if WaveCatalog.permitsArtist(artist, active: nil, upcoming: simulatedQueue) { simulatedQueue.append(artist) }
        }
        precondition(simulatedQueue == ["Ricky Montgomery", "mxmtoon", "Cavetown"])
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
        // In the original cold-start all-tied pool the metadata key chose the first.
        // On the same pool, positive session evidence now tilts it toward calm.
        let loud = track("loud", "A loud song", "Blue", genre: "Rock", mood: .energy)
        let quiet = track("quiet", "Z quiet song", "Blue", genre: "Rock", mood: .calm)
        let tied = [loud, quiet]
        let oldFirst = tied.min {
            WaveRanking.legacyIdentity(title: $0.title, artist: $0.artist)
                < WaveRanking.legacyIdentity(title: $1.title, artist: $1.artist)
        }?.id
        let now = Date(timeIntervalSince1970: 123_456)
        let short = WaveTasteVector(seeds: [.init(at: now, features: .init(mood: .calm), signal: .like)], now: now)
        let context = WaveRanking.Context(sessionTaste: short)
        let sessionPick = WaveRanking.rank(tied, mood: .any, known: [], blocked: [],
                                           preferredArtists: [], preferredGenres: [], limit: 1, context: context).first?.id
        precondition(oldFirst == "loud" && sessionPick == "quiet")
        precondition(WaveRanking.identity(title: "Signal ft. Guest", artist: "Blue")
                     == WaveRanking.identity(title: "Signal (feat. Guest)", artist: "Blüé"))
        precondition(WaveRanking.identity(title: "Signal (Live)", artist: "Blue")
                     != WaveRanking.identity(title: "Signal (Remix)", artist: "Blue"))
        let oldAlias = WaveRanking.legacyIdentity(title: "Signal ft. Guest", artist: "Blue")
        precondition(rank([track("k", "Signal ft. Guest", "Blue")], known: [oldAlias]).isEmpty)
        precondition(rank([track("k", "Signal", "Blue")], blocked: [oldAlias]).isEmpty)
        let following = WaveRanking.Context(recent: [.init(artist: "Blue", genre: "Rock", mood: .energy)])
        let next = WaveRanking.rank([loud, d], mood: .any, known: [], blocked: [], preferredArtists: [],
                                    preferredGenres: [], limit: 1, context: following)
        precondition(next.first?.id == d.id)
        let neutral = WaveRanking.factors(for: e, preferredArtists: [], preferredGenres: [], taste: nil, context: .init())
        precondition(neutral.musicalSimilarity == 0.5 && neutral.session == 0.5)
        var adaptive = WaveRanking.Adaptation()
        let evidence = WaveRanking.Factors(longTerm: 0.5, musicalSimilarity: 1, session: 0.5, novelty: 0.5)
        for _ in 0..<11 { adaptive.observe(1, factors: evidence) }
        precondition(adaptive.weights == [0.40, 0.25, 0.20, 0.15])
        for _ in 0..<500 { adaptive.observe(1, factors: evidence) }
        precondition(adaptive.weights[1] > 0.25 && adaptive.weights[1] < 0.31)
        precondition(abs(adaptive.weights.reduce(0, +) - 1) < 0.000_001)
        let large = (0..<10_000).map { track("perf-\($0)", "Title \($0)", "Artist \($0 % 800)") }
        let begin = ContinuousClock.now
        let largeOutput = rank(large, limit: 28)
        let elapsed = begin.duration(to: .now)
        precondition(largeOutput.count == 28 && Set(largeOutput).count == 28)
        precondition(largeOutput == rank(Array(large.reversed()), limit: 28))
        print("Wave ranking 10k × 28: \(elapsed)")
        let labels = large.map { WaveRanking.LibraryLabel(title: $0.title, artist: $0.artist) }
        let indexed = await WaveRanking.libraryKeys(labels)
        precondition(indexed?.count == 10_000)
        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await WaveRanking.libraryKeys(labels)
        }.value
        precondition(cancelled == nil)
        print("Wave ranking and transfer progress tests passed")
    }
}
