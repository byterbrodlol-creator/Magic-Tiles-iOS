import Foundation

struct WaveHistory: Codable, Sendable {
    var liked: Set<String> = []
    var blocked: Set<String> = []
    var saved: [String: UUID] = [:]
    var recent: [String] = []
    var artists: [String] = []
    var genres: [String] = []
    var listenedArtists: [String] = []
    // Legacy persisted catalogue affinity; maintain compatibility only.
    var catalogueArtists: [String] = []
    var exploration = WaveExploration()
    var libraryAnalysis: LibraryAnalysis?
    private var discoveryOffsets: [String: Int] = [:]

    private struct Behavior: Codable {
        let key: String
        let exposure: UUID
        let seed: WaveTasteVector.Seed
    }

    private var tasteSeeds: [String: WaveTasteVector.Seed] = [:]
    private var feedback: [String: Behavior] = [:]
    private var behavior: [Behavior] = []
    private var recentAt: [String: Date] = [:]
    private static let maximumTasteSeeds = 192
    private static let maximumEvents = 768
    private static let maximumRecent = 512
    private static let cooldown: TimeInterval = 14 * 86_400
    static let key = "MT.wave.history.v1"

    private enum CodingKeys: String, CodingKey {
        case liked, blocked, saved, recent, artists, genres, listenedArtists, catalogueArtists, tasteSeeds, exploration
        case feedback, behavior, recentAt, libraryAnalysis, discoveryOffsets
    }

    init() {}
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // Optional data domains decode independently. A malformed adaptation
        // cache cannot remove another domain's likes, blocks or saved links.
        liked = (try? values.decode(Set<String>.self, forKey: .liked)) ?? []
        blocked = (try? values.decode(Set<String>.self, forKey: .blocked)) ?? []
        saved = (try? values.decode([String: UUID].self, forKey: .saved)) ?? [:]
        recent = Array(((try? values.decode([String].self, forKey: .recent)) ?? []).suffix(160))
        artists = Array(((try? values.decode([String].self, forKey: .artists)) ?? []).suffix(24))
        genres = Array(((try? values.decode([String].self, forKey: .genres)) ?? []).suffix(24))
        listenedArtists = Array(((try? values.decode([String].self, forKey: .listenedArtists)) ?? []).suffix(12))
        catalogueArtists = Array(((try? values.decode([String].self, forKey: .catalogueArtists)) ?? []).suffix(12))
        tasteSeeds = (try? values.decode([String: WaveTasteVector.Seed].self, forKey: .tasteSeeds)) ?? [:]
        exploration = (try? values.decode(WaveExploration.self, forKey: .exploration)) ?? WaveExploration()
        feedback = ((try? values.decode([String: Behavior].self, forKey: .feedback)) ?? [:])
            .filter { $0.key == $0.value.key && Self.valid($0.value) && $0.value.seed.signal.isExplicit }
        var seen = Set<UUID>()
        behavior = ((try? values.decode([Behavior].self, forKey: .behavior)) ?? [])
            .suffix(Self.maximumEvents).filter {
                Self.valid($0) && !$0.seed.signal.isExplicit && seen.insert($0.exposure).inserted
            }
        if let stored = try? values.decode([String: Date].self, forKey: .recentAt) {
            recentAt = stored.filter { Self.validKey($0.key) && $0.value.timeIntervalSinceReferenceDate.isFinite }
        } else if !values.contains(.recentAt) {
            // Previous versions don't contain times. Preserve a brief existing
            // exclusion instead of treating old strings as permanent history.
            let migrationTime = Date()
            recentAt = Dictionary(recent.filter(Self.validKey).map { ($0, migrationTime) },
                                  uniquingKeysWith: { first, _ in first })
        }
        libraryAnalysis = (try? values.decode(LibraryAnalysis.self, forKey: .libraryAnalysis))
            .flatMap { $0.trackCount >= 0 && $0.seeds.count <= 64 && $0.artists.count <= 64 ? $0 : nil }
        let storedOffsets = (try? values.decode([String: Int].self, forKey: .discoveryOffsets)) ?? [:]
        discoveryOffsets = storedOffsets.filter { WaveMood(rawValue: $0.key) != nil && (0..<1_000_000).contains($0.value) }
        trimTasteSeeds()
        trimFeedback()
        trimRecent()
    }

    private static func validKey(_ key: String) -> Bool { !key.isEmpty && key.utf8.count <= 4_096 }

    private static func valid(_ event: Behavior) -> Bool {
        validKey(event.key) && event.seed.at.timeIntervalSinceReferenceDate.isFinite
    }

    func discoveryOffset(for mood: WaveMood) -> Int { discoveryOffsets[mood.rawValue] ?? 0 }

    mutating func advanceDiscovery(for mood: WaveMood, by count: Int) {
        discoveryOffsets[mood.rawValue] = (discoveryOffset(for: mood) + max(0, min(64, count))) % 1_000_000
    }

    struct LibraryTrack: Sendable {
        let title: String
        let artist: String
        let favorite: Bool
        let playCount: Int
    }

    struct LibraryAnalysis: Codable, Sendable {
        let trackCount: Int
        let artists: [String]
        fileprivate let seeds: [WaveTasteVector.Seed]

        /// One weak vote per artist, not per file: an imported discography
        /// can't drown out real listening behavior. No audio or HTTP reads.
        static func scan(_ tracks: [LibraryTrack], now: Date = Date()) -> Self? {
            struct Artist {
                var name: String
                var count = 0
                var favorites = 0
                var plays = 0
            }
            struct DistinctTrack {
                let key: String
                var name: String
                var favorite: Bool
                var plays: Int
            }
            var unique: [String: DistinctTrack] = [:]
            for (index, track) in tracks.enumerated() {
                if index.isMultiple(of: 64), Task.isCancelled { return nil }
                let name = String(track.artist.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
                let title = WaveTasteFeatureKey.normalized(String(track.title.prefix(250)))
                guard let key = WaveTasteFeatureKey.artist(name), !title.isEmpty else { continue }
                let id = key + ":" + title
                let plays = min(5, max(0, track.playCount))
                if var earlier = unique[id] {
                    earlier.name = min(earlier.name, name)
                    earlier.favorite = earlier.favorite || track.favorite
                    earlier.plays = max(earlier.plays, plays)
                    unique[id] = earlier
                } else {
                    unique[id] = DistinctTrack(key: key, name: name, favorite: track.favorite, plays: plays)
                }
            }
            var artists: [String: Artist] = [:]
            for (index, track) in unique.values.enumerated() {
                if index.isMultiple(of: 64), Task.isCancelled { return nil }
                var item = artists[track.key] ?? Artist(name: track.name)
                item.name = min(item.name, track.name)
                item.count += 1
                if track.favorite { item.favorites += 1 }
                item.plays += track.plays
                artists[track.key] = item
            }
            guard !Task.isCancelled else { return nil }
            let sorted = artists.sorted {
                func strength(_ item: Artist) -> Int {
                    8 * min(item.favorites, 3) + 2 * min(item.plays, 8) + min(item.count, 5)
                }
                let left = strength($0.value), right = strength($1.value)
                return left == right ? $0.key < $1.key : left > right
            }.prefix(64).map(\.value)
            return Self(trackCount: unique.count, artists: sorted.map(\.name), seeds: sorted.map {
                .init(at: now, features: .init(artist: $0.name),
                      signal: $0.favorites > 0 || $0.plays >= 3 ? .libraryFavorite : .libraryAffinity)
            })
        }
    }

    /// Keep a mix of recent behavior and the wider library. Normalization
    /// and request validation happen in WaveCatalog before any lookup.
    func discoveryArtists() -> [String] {
        let preferred = Array(artists.reversed()) + Array(listenedArtists.reversed())
        let wider = libraryAnalysis?.artists ?? []
        let split = min(3, preferred.count)
        return Array(preferred.prefix(split)) + wider + Array(preferred.dropFirst(split))
    }

    func taste(now: Date = Date()) -> WaveTasteVector {
        var signals = tasteSeeds.keys.sorted().compactMap { key in feedback[key] == nil ? tasteSeeds[key] : nil }
        signals += feedback.keys.sorted().compactMap { feedback[$0]?.seed }

        // Do not let one track played or skipped in a tight loop overwhelm
        // the permanent profile: at most two implicit votes per track/day.
        var daily: [String: [Int64: Int]] = [:]
        var playback: [WaveTasteVector.Seed] = []
        for event in behavior.reversed() {
            let at = event.seed.at.timeIntervalSince1970
            let age = now.timeIntervalSince(event.seed.at)
            guard at.isFinite, abs(at) < 32_000_000_000, age.isFinite, age >= 0 else { continue }
            let day = Int64(floor(at / 86_400))
            let count = daily[event.key]?[day] ?? 0
            if count >= 2 { continue }
            daily[event.key, default: [:]][day] = count + 1
            playback.append(event.seed)
        }
        signals += playback.reversed()
        signals += libraryAnalysis?.seeds ?? []
        return WaveTasteVector(seeds: signals, now: now)
    }

    @discardableResult
    mutating func recordBehavior(_ features: WaveTasteVector.Features, key: String, exposure: UUID,
                                 signal: WaveTasteVector.Seed.Signal, session: inout WaveTasteVector.Session,
                                 at now: Date = Date()) -> Bool {
        guard Self.validKey(key), now.timeIntervalSinceReferenceDate.isFinite else { return false }
        let existingFeedback = feedback[key]
        if existingFeedback?.exposure == exposure,
           !signal.isExplicit || existingFeedback?.seed.signal == signal { return false }
        if !signal.isExplicit, behavior.contains(where: { $0.exposure == exposure }) { return false }

        let seed = WaveTasteVector.Seed(at: now, features: features, signal: signal)
        guard let resolved = session.append(seed, key: key, exposure: exposure) else { return false }
        let item = Behavior(key: key, exposure: exposure, seed: resolved)
        if signal.isExplicit {
            behavior.removeAll { $0.exposure == exposure }
            tasteSeeds.removeValue(forKey: key)
            feedback[key] = item
            trimFeedback()
        } else {
            behavior.append(item)
            if behavior.count > Self.maximumEvents {
                behavior.removeFirst(behavior.count - Self.maximumEvents)
            }
        }
        return true
    }

    func hasPositivePlay(_ key: String, now: Date = Date()) -> Bool {
        behavior.reversed().contains {
            guard $0.key == key, $0.seed.signal.strength > 0 else { return false }
            return (0...60 * 86_400).contains(now.timeIntervalSince($0.seed.at))
        }
    }

    mutating func markPlayed(_ key: String, at now: Date = Date()) {
        guard Self.validKey(key), now.timeIntervalSinceReferenceDate.isFinite else { return }
        recentAt[key] = now
        trimRecent()
    }

    func cooldownKeys(now: Date = Date()) -> Set<String> {
        Set(recentAt.compactMap { key, at in
            let age = now.timeIntervalSince(at)
            return age.isFinite && age >= 0 && age < Self.cooldown ? key : nil
        })
    }

    // Compatibility for call sites from the previous profile implementation.
    mutating func recordTaste(_ song: WaveCandidate, key: String, signal: WaveTasteVector.Seed.Signal, at now: Date = Date()) {
        guard Self.validKey(key), now.timeIntervalSinceReferenceDate.isFinite else { return }
        if signal == .qualifiedListen, tasteSeeds[key]?.signal == .like { return }
        tasteSeeds[key] = .init(at: now, features: song.tasteFeatures, signal: signal)
        trimTasteSeeds()
    }

    mutating func removeTaste(_ key: String) {
        tasteSeeds.removeValue(forKey: key)
        feedback.removeValue(forKey: key)
    }

    private mutating func trimTasteSeeds() {
        let over = tasteSeeds.count - Self.maximumTasteSeeds
        guard over > 0 else { return }
        let oldest = tasteSeeds.sorted { lhs, rhs in
            lhs.value.at == rhs.value.at ? lhs.key < rhs.key : lhs.value.at < rhs.value.at
        }.prefix(over).map(\.key)
        for key in oldest { tasteSeeds.removeValue(forKey: key) }
    }

    private mutating func trimFeedback() {
        let over = feedback.count - Self.maximumTasteSeeds
        guard over > 0 else { return }
        let oldest = feedback.sorted { lhs, rhs in
            lhs.value.seed.at == rhs.value.seed.at ? lhs.key < rhs.key : lhs.value.seed.at < rhs.value.seed.at
        }.prefix(over).map(\.key)
        for key in oldest { feedback.removeValue(forKey: key) }
    }

    private mutating func trimRecent() {
        let over = recentAt.count - Self.maximumRecent
        guard over > 0 else { return }
        let oldest = recentAt.sorted { lhs, rhs in
            lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value < rhs.value
        }.prefix(over).map(\.key)
        for key in oldest { recentAt.removeValue(forKey: key) }
    }

    static func storageKey(owner: String?) -> String {
        guard let owner, !owner.isEmpty else { return key }
        // Only a local namespace. The account identifier is never sent with a
        // catalogue query and the legacy unscoped profile stays on the device.
        return key + ".account." + Data(owner.utf8).base64EncodedString()
    }

    static func load(storageKey: String = key, defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: storageKey),
              let value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        // Persist the one-time inferred timestamps: repeated launches must
        // not renew old cooldowns merely because no track was played.
        if let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           object[CodingKeys.recentAt.rawValue] == nil, !value.recentAt.isEmpty { value.write(storageKey: storageKey, defaults: defaults) }
        return value
    }

    func write(storageKey: String = key, defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
