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

    static func main() {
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
        precondition(WaveCatalog.appMood(" Melancholy ") == .sad)
        precondition(WaveCatalog.appMood("BPM 128") == nil)
        precondition(WaveCatalog.releaseYear("1998-08-16T00:00:00Z") == 1998)
        precondition(WaveCatalog.releaseYear("1998 radio") == nil)
        print("Wave ranking tests passed")
    }
}
