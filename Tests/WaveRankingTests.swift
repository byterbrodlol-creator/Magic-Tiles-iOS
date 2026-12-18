import Foundation
@main struct WaveRankingTests {
    private static func track(_ id: String, _ title: String, _ artist: String,
                              genre: String? = nil, mood: WaveMood? = nil,
                              playable: Bool = true) -> WaveCandidate {
        let source = OnlineMusicTrack(source: .audius, remoteID: id, title: title, artist: artist,
                                      artwork: nil, page: nil, duration: 180,
                                      canDownload: false, canStream: playable)
        return WaveCandidate(id: id, title: title, artist: artist, genre: genre,
                             mood: mood, duration: 180, backend: .audius(source), canSave: false)
    }

    private actor ProgressLog {
        var ticks: [Int] = []
        func record(_ tick: Int) { ticks.append(tick) }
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
        let calm = WaveCatalog.audiusURL(seed: nil, mood: .calm).flatMap {
            URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems
        }?.filter { $0.name == "mood" }.compactMap(\.value)
        precondition(calm == ["Peaceful", "Easygoing", "Tender"])
        let page1 = WaveCatalog.audiusURL(seed: nil, mood: .any, page: 1).flatMap {
            URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems
        }
        precondition(page1?.contains(.init(name: "offset", value: "16")) == true)
        precondition(WaveCatalog.nextPage(after: nil) == 0 && WaveCatalog.nextPage(after: 0) == 1)
        precondition(WaveCatalog.nextPage(after: 6) == 0 && WaveCatalog.audiusURL(seed: nil, mood: .any, page: -1) == nil)
        let log = ProgressLog()
        let found = await WaveCatalog.search(seeds: ["Blue", "Blue", "Amber"], mood: .any, page: 1, refresh: true,
            load: { seed, mood, page, reload in
                precondition(mood == .any && page == 1 && reload)
                if seed == "Amber" { return nil } // partial provider failure
                if seed == "Blue" { return [a, b] }
                return [a]
            }, completed: { tick in await log.record(tick) })
        let ticks = await log.ticks
        precondition(found.answered && found.tracks.map(\.id) == ["a", "b"] && ticks == [1, 2, 3])
        let unavailable = await WaveCatalog.search(seeds: [], mood: .calm, page: 0, refresh: false,
            load: { _, _, _, _ in nil }, completed: { _ in })
        let noMatches = await WaveCatalog.search(seeds: [], mood: .calm, page: 0, refresh: false,
            load: { _, _, _, _ in [] }, completed: { _ in })
        precondition(!unavailable.answered && noMatches.answered && noMatches.tracks.isEmpty)
        let work = WaveSearchWork(sourceCount: 2)
        precondition([0, 1, 2].map { work.fraction(completedSources: $0) } == [0.25, 0.5, 0.75])
        precondition(work.fraction(completedSources: 2, ranked: true) == 1)
        precondition(work.fraction(completedSources: 1, ranked: true) < 1)
        let cid = "b" + String(repeating: "a", count: 60)
        let trustedCover = WaveCatalog.coverURL(cid: cid)
        precondition(trustedCover?.host == "creatornode.audius.co" && trustedCover?.path == "/content/" + cid + "/480x480.jpg")
        for invalid in [nil, "https://example.org", "short", cid + "/..", cid + "%2f", cid + "?u=1", String(repeating: "a", count: 140)] as [String?] {
            precondition(WaveCatalog.coverURL(cid: invalid) == nil)
        }
        precondition(WaveCatalog.appMood(" Melancholy ") == .sad)
        precondition(WaveCatalog.appMood("BPM 128") == nil)
        precondition(WaveCatalog.releaseYear("1998-08-16T00:00:00Z") == 1998)
        precondition(WaveCatalog.releaseYear("1998 radio") == nil)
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
