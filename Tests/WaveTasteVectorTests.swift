import Foundation

@main
struct WaveTasteVectorTests {
    private static let day: TimeInterval = 86_400
    private static let now = Date(timeIntervalSince1970: 1_767_225_600)

    private static func assertNear(_ actual: Double, _ expected: Double, _ reason: String) {
        precondition(abs(actual - expected) < 0.000_001, "\(reason): \(actual), expected \(expected)")
    }

    static func main() throws {
        typealias Features = WaveTasteVector.Features
        typealias Seed = WaveTasteVector.Seed
        let axis = SparseVector(["a": 3, "b": 4])
        assertNear(axis.cosine(to: SparseVector(["a": 1])), 0.6, "3-4-5 cosine")
        assertNear(axis.cosine(to: SparseVector(["c": 1])), 0, "disjoint")
        assertNear(SparseVector([:]).cosine(to: axis), 0, "empty")
        let wide = SparseVector(["a": Double.greatestFiniteMagnitude, "invalid": .infinity, "negative": -2])
        assertNear(wide.cosine(to: wide), 1, "safe normalization")

        let newSong = Features(genre: "Ambient")
        let oldSong = Features(genre: "Hip-Hop/Rap")
        let listening = [
            Seed(at: now, features: newSong, signal: .qualifiedListen),
            Seed(at: now.addingTimeInterval(-60 * day), features: oldSong, signal: .qualifiedListen)
        ]
        let profile = WaveTasteVector(seeds: listening, now: now)
        assertNear(profile.similarity(to: newSong), 2 / Double(5).squareRoot(), "recent listen")
        assertNear(profile.similarity(to: Features(genre: "RAP")), 1 / Double(5).squareRoot(), "60-day half-life")
        assertNear(profile.effectiveSeedWeight, 1.5, "retained evidence")

        var likes = listening
        likes.append(Seed(at: now, features: oldSong, signal: .like))
        let liked = WaveTasteVector(seeds: likes, now: now)
        precondition(liked.similarity(to: oldSong) > liked.similarity(to: newSong), "explicit likes weigh more")
        assertNear(liked.effectiveSeedWeight, 4.5, "like strength")

        let empty = WaveTasteVector(seeds: [
            Seed(at: now.addingTimeInterval(1), features: newSong, signal: .like),
            Seed(at: now, features: Features(artist: "Unknown Artist", mood: .any, releaseYear: 0), signal: .like)
        ], now: now)
        precondition(empty.isEmpty)
        assertNear(empty.effectiveSeedWeight, 0, "no invented or future evidence")
        assertNear(empty.similarity(to: newSong), 0, "cold start")

        let artist = WaveTasteVector(seeds: [
            Seed(at: now, features: Features(artist: "Blüé feat. Guest"), signal: .like)
        ], now: now)
        assertNear(artist.similarity(to: Features(artist: "BLUE")), 1, "artist normalization")
        assertNear(artist.similarity(to: Features(genre: "Blue")), 0, "artist and genre namespaces")

        let era = WaveTasteVector(seeds: [
            Seed(at: now, features: Features(releaseYear: 2001), signal: .qualifiedListen)
        ], now: now)
        assertNear(era.similarity(to: Features(releaseYear: 2009)), 1, "same known decade")
        assertNear(era.similarity(to: Features(releaseYear: 2010)), 0, "different known decade")
        let mood = WaveTasteVector(seeds: [
            Seed(at: now, features: Features(mood: .calm), signal: .like)
        ], now: now)
        precondition(mood.paletteMoods == [.calm] && empty.paletteMoods.isEmpty && artist.paletteMoods.isEmpty)
        let palette = WaveTasteVector(seeds: [
            Seed(at: now, features: Features(mood: .calm), signal: .like),
            Seed(at: now.addingTimeInterval(-60 * day), features: Features(mood: .energy), signal: .qualifiedListen)
        ], now: now)
        precondition(palette.paletteMoods == [.calm, .energy])
        assertNear(mood.similarity(to: Features(mood: .calm)), 1, "recorded mood")
        assertNear(mood.similarity(to: Features(mood: .any)), 0, "any is not a mood feature")
        let roundTrip = try JSONDecoder().decode([Seed].self, from: JSONEncoder().encode(listening))
        precondition(roundTrip == listening, "timestamped seed persistence")
        let oldHistory = Data(#"{"liked":["old-id"],"genres":["Ambient"]}"#.utf8)
        let history = try JSONDecoder().decode(WaveHistory.self, from: oldHistory)
        precondition(history.liked == ["old-id"] && history.genres == ["Ambient"] && history.taste(now: now).isEmpty)
        var learned = history
        var event = WaveExploration.Exposure(mood: .calm, arm: .adjacent)
        event.note(.like)
        precondition(event.settle(into: &learned.exploration))
        let restored = try JSONDecoder().decode(WaveHistory.self, from: JSONEncoder().encode(learned))
        precondition(restored.exploration == learned.exploration, "Wave exploration must survive app restarts")
        let badExploration = Data(#"{"liked":["old-id"],"exploration":"malformed"}"#.utf8)
        let recovered = try JSONDecoder().decode(WaveHistory.self, from: badExploration)
        precondition(recovered.liked == ["old-id"])
        print("Wave taste vector tests passed")
    }
}
