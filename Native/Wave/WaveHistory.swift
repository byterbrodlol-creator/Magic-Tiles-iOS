import Foundation

struct WaveHistory: Codable {
    var liked: Set<String> = []
    var blocked: Set<String> = []
    var saved: [String: UUID] = [:]
    var recent: [String] = []
    var artists: [String] = []
    var genres: [String] = []
    var listenedArtists: [String] = []
    // Only artist names already supplied by a public music catalogue are
    // eligible as search queries. Local/Telegram favourites rank locally.
    var catalogueArtists: [String] = []
    var exploration = WaveExploration()
    private var tasteSeeds: [String: WaveTasteVector.Seed] = [:]
    private static let maximumTasteSeeds = 192
    static let key = "MT.wave.history.v1"

    private enum CodingKeys: String, CodingKey {
        case liked, blocked, saved, recent, artists, genres, listenedArtists, catalogueArtists, tasteSeeds, exploration
    }

    init() {}
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        liked = try values.decodeIfPresent(Set<String>.self, forKey: .liked) ?? []
        blocked = try values.decodeIfPresent(Set<String>.self, forKey: .blocked) ?? []
        saved = try values.decodeIfPresent([String: UUID].self, forKey: .saved) ?? [:]
        recent = try values.decodeIfPresent([String].self, forKey: .recent) ?? []
        artists = try values.decodeIfPresent([String].self, forKey: .artists) ?? []
        genres = try values.decodeIfPresent([String].self, forKey: .genres) ?? []
        listenedArtists = try values.decodeIfPresent([String].self, forKey: .listenedArtists) ?? []
        catalogueArtists = try values.decodeIfPresent([String].self, forKey: .catalogueArtists) ?? []
        tasteSeeds = (try? values.decode([String: WaveTasteVector.Seed].self, forKey: .tasteSeeds)) ?? [:]
        // A missing/invalid optional exploration field must not discard saved
        // tracks, likes, dislikes or the taste vector from older app versions.
        exploration = (try? values.decode(WaveExploration.self, forKey: .exploration)) ?? WaveExploration()
        trimTasteSeeds()
    }

    func taste(now: Date = Date()) -> WaveTasteVector {
        WaveTasteVector(seeds: tasteSeeds.sorted { $0.key < $1.key }.map(\.value), now: now)
    }

    mutating func recordTaste(_ song: WaveCandidate, key: String, signal: WaveTasteVector.Seed.Signal, at now: Date = Date()) {
        if signal == .qualifiedListen, tasteSeeds[key]?.signal == .like { return }
        tasteSeeds[key] = .init(at: now, features: song.tasteFeatures, signal: signal)
        trimTasteSeeds()
    }

    mutating func removeTaste(_ key: String) {
        tasteSeeds.removeValue(forKey: key)
    }

    private mutating func trimTasteSeeds() {
        let over = tasteSeeds.count - Self.maximumTasteSeeds
        guard over > 0 else { return }
        let oldest = tasteSeeds.sorted { lhs, rhs in
            lhs.value.at == rhs.value.at ? lhs.key < rhs.key : lhs.value.at < rhs.value.at
        }.prefix(over).map(\.key)
        for key in oldest { tasteSeeds.removeValue(forKey: key) }
    }

    static func load() -> Self {
        guard let data = UserDefaults.standard.data(forKey: key),
              let value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return value
    }
    func write() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}
