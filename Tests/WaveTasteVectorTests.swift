import Foundation

@main
struct WaveTasteVectorTests {
    private static let day: TimeInterval = 86_400
    private static let now = Date(timeIntervalSince1970: 1_767_225_600)

    private static func assertNear(_ actual: Double, _ expected: Double, _ reason: String) {
        precondition(abs(actual - expected) < 0.000_001, "\(reason): \(actual), expected \(expected)")
    }

    static func main() throws {
        try libraryAnalysisFixtures()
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
        assertNear(liked.effectiveSeedWeight, 6.5, "like strength")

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
        try behaviorFixtures()
        let suite = "WaveProfileFixture." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { preconditionFailure("Cannot create isolated profile test suite") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let guest = WaveHistory.storageKey(owner: nil)
        let accountA = WaveHistory.storageKey(owner: "alpha")
        let accountB = WaveHistory.storageKey(owner: "beta")
        precondition(Set([guest, accountA, accountB]).count == 3)
        var legacyProfile = WaveHistory()
        legacyProfile.liked.insert("guest-track")
        legacyProfile.write(storageKey: guest, defaults: defaults)
        var aProfile = WaveHistory.load(storageKey: accountA, defaults: defaults)
        precondition(aProfile.liked.isEmpty)
        aProfile.liked.insert("account-a-track")
        aProfile.markPlayed("account-a-track")
        aProfile.write(storageKey: accountA, defaults: defaults)
        precondition(WaveHistory.load(storageKey: accountB, defaults: defaults).liked.isEmpty)
        precondition(WaveHistory.load(storageKey: accountB, defaults: defaults).cooldownKeys().isEmpty)
        precondition(WaveHistory.load(storageKey: guest, defaults: defaults).liked == ["guest-track"])
        precondition(WaveHistory.load(storageKey: accountA, defaults: defaults).liked == ["account-a-track"])
        print("Wave taste vector and behavior tests passed")
    }

    private static func libraryAnalysisFixtures() throws {
        let now = Date()
        let tracks: [WaveHistory.LibraryTrack] = [
            .init(title: "Song", artist: "Sade", favorite: false, playCount: 0),
            .init(title: "song!", artist: "Sadé", favorite: true, playCount: 5),
            .init(title: "Ignored", artist: "Unknown artist", favorite: true, playCount: 99)
        ] + (0..<3_000).map {
            .init(title: "Track " + String($0), artist: "Imported discography", favorite: false, playCount: 0)
        }
        let analysis = WaveHistory.LibraryAnalysis.scan(tracks, now: now)
        let reversed = WaveHistory.LibraryAnalysis.scan(Array(tracks.reversed()), now: now)
        precondition(analysis?.trackCount == 3_001 && analysis?.artists.first == "Sade")
        precondition(analysis?.artists == reversed?.artists)
        var profile = WaveHistory()
        profile.libraryAnalysis = analysis
        let favorite = WaveTasteVector.Features(artist: "Sade")
        let imported = WaveTasteVector.Features(artist: "Imported discography")
        precondition(profile.taste(now: now).affinity(to: favorite)! > profile.taste(now: now).affinity(to: imported)!)
        var session = WaveTasteVector.Session()
        _ = profile.recordBehavior(favorite, key: "blocked", exposure: UUID(), signal: .dislike, session: &session, at: now)
        precondition(profile.taste(now: now).affinity(to: favorite)! < 0.5)
        profile.advanceDiscovery(for: .any, by: 3)
        profile.advanceDiscovery(for: .joy, by: 6)
        let restored = try JSONDecoder().decode(WaveHistory.self, from: JSONEncoder().encode(profile))
        precondition(restored.discoveryOffset(for: .any) == 3 && restored.discoveryOffset(for: .joy) == 6)
        precondition(restored.discoveryOffset(for: .calm) == 0 && restored.libraryAnalysis?.trackCount == 3_001)
    }

    private static func behaviorFixtures() throws {
        typealias Signal = WaveTasteVector.Seed.Signal
        let calm = WaveTasteVector.Features(artist: "Ada", genre: "Rock", mood: .calm, subgenre: "Post-rock")
        let energy = WaveTasteVector.Features(artist: "Ada", genre: "Rock", mood: .energy, subgenre: "Garage rock")
        let drums = WaveTasteVector.Features(artist: "new artist", mood: .energy)
        let metadataMissing = WaveTasteVector.Features()
        var history = WaveHistory()
        var session = WaveTasteVector.Session()
        precondition(history.taste(now: now).affinity(to: metadataMissing) == nil)
        precondition(Signal.playback(listenedSeconds: 54, duration: 60) == .completed)
        precondition(Signal.playback(listenedSeconds: 30, duration: 60) == .halfListened)
        precondition(Signal.playback(listenedSeconds: 30, duration: 60, replayed: true) == .replay)
        precondition(Signal.playback(listenedSeconds: 4, duration: 60) == nil)
        precondition(Signal.playback(listenedSeconds: 4, duration: 60, explicitSkip: true) == .earlySkip)
        precondition(Signal.playback(listenedSeconds: 0, duration: 60, explicitSkip: true) == nil)
        precondition(Signal.playback(listenedSeconds: 4, duration: .nan, explicitSkip: true) == nil)

        let exposure = UUID()
        precondition(history.recordBehavior(energy, key: "first", exposure: exposure, signal: .halfListened, session: &session, at: now))
        precondition(!history.recordBehavior(energy, key: "first", exposure: exposure, signal: .halfListened, session: &session, at: now))
        precondition(history.recordBehavior(energy, key: "first", exposure: exposure, signal: .like, session: &session, at: now))
        precondition(!history.recordBehavior(energy, key: "first", exposure: exposure, signal: .completed, session: &session, at: now))
        assertNear(history.taste(now: now).effectiveSeedWeight, 5, "direct feedback replaces playback for the same exposure")
        assertNear(session.taste(now: now).effectiveSeedWeight, 5, "the current window follows the same precedence")
        for index in 0..<8 {
            precondition(history.recordBehavior(energy, key: "established-\(index)", exposure: UUID(),
                                                signal: .completed, session: &session, at: now.addingTimeInterval(-day)))
        }
        session.reset()
        precondition(session.taste(now: now).isEmpty)
        for index in 0..<4 {
            precondition(history.recordBehavior(calm, key: "calm-\(index)", exposure: UUID(), signal: .completed,
                                                session: &session, at: now))
        }
        let long = history.taste(now: now), short = session.taste(now: now)
        precondition((long.affinity(to: energy) ?? 0) > (long.affinity(to: calm) ?? 1))
        precondition((short.affinity(to: calm) ?? 0) > (short.affinity(to: energy) ?? 1))
        precondition(short.affinity(to: WaveTasteVector.Features(genre: "Rock"))! > 0.5)
        precondition(short.affinity(to: metadataMissing) == nil)
        precondition(short.affinity(to: drums) == 0.5)
        precondition(short.effectiveSeedWeight > session.taste(now: now.addingTimeInterval(3600)).effectiveSeedWeight)

        session.reset()
        var rapid = WaveHistory()
        for index in 0..<3 {
            precondition(rapid.recordBehavior(energy, key: "skip-\(index)", exposure: UUID(), signal: .earlySkip,
                                              session: &session, at: now))
        }
        assertNear(session.taste(now: now).effectiveSeedWeight, 7, "the third similar skip replaces -2 with -3")
        precondition((session.taste(now: now).affinity(to: energy) ?? 1) < 0.5)
        let positiveReplay = UUID()
        precondition(rapid.recordBehavior(calm, key: "favorite", exposure: positiveReplay, signal: .replay,
                                          session: &session, at: now))
        precondition(rapid.hasPositivePlay("favorite", now: now))
        precondition(!rapid.hasPositivePlay("favorite", now: now.addingTimeInterval(61 * day)))
        rapid.markPlayed("cooldown", at: now)
        precondition(rapid.cooldownKeys(now: now.addingTimeInterval(13 * day)).contains("cooldown"))
        precondition(!rapid.cooldownKeys(now: now.addingTimeInterval(14 * day)).contains("cooldown"))
        let old = try JSONDecoder().decode(WaveHistory.self, from: Data(#"{"recent":["legacy"],"liked":["kept"],"behavior":"bad"}"#.utf8))
        precondition(old.liked.contains("kept"))
        precondition(old.cooldownKeys().contains("legacy"))
        let migrated = try JSONDecoder().decode(WaveHistory.self, from: JSONEncoder().encode(old))
        precondition(migrated.cooldownKeys(now: Date().addingTimeInterval(15 * day)).isEmpty)

        var large = WaveHistory()
        session.reset()
        for index in 0..<3_000 {
            precondition(large.recordBehavior(energy, key: "single repeated song", exposure: UUID(),
                                               signal: .completed, session: &session, at: now.addingTimeInterval(Double(index) / 10)))
        }
        let then = now.addingTimeInterval(400)
        let payload = try JSONEncoder().encode(large)
        let restored = try JSONDecoder().decode(WaveHistory.self, from: payload)
        precondition(payload.count < 250_000)
        precondition(restored.taste(now: then).effectiveSeedWeight <= 6, "a repeat loop cannot dominate permanent taste")
        precondition(session.taste(now: then).effectiveSeedWeight <= 72, "24 retained session events")
        assertNear(restored.taste(now: then).effectiveSeedWeight, large.taste(now: then).effectiveSeedWeight, "round-tripped profile")
    }

}
