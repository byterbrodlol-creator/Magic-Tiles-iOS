import Foundation

/// A small, per-profile ledger. Persistence is separate from the legacy taste model.
/// An exposure has at most one outcome, even if a like is later changed to a block.
struct WavePersonalization {
    enum Source: String, Codable, CaseIterable {
        case telegram, musicBrainz, listenBrainz, editorial, rediscovery, game
    }
    enum Choice { case artist, sound, lessGenre, later, tired }
    enum Intent: String { case explore, continueMix, recover, familiar }

    struct Item: Codable {
        let artist: String
        let name: String
        let title: String
        let genre: String?
        let style: String?
        let mood: String?
        let mbid: UUID?
        let track: String
        init(_ song: WaveCandidate) {
            artist = WaveTasteFeatureKey.artist(song.artist) ?? ""
            name = song.artist
            title = song.title
            genre = song.genre.flatMap(WaveTasteFeatureKey.genre)
            style = song.subgenre.flatMap(WaveTasteFeatureKey.genre)
            mood = song.mood.flatMap { $0 == .any ? nil : $0.rawValue }
            mbid = song.musicBrainzArtistID.flatMap(UUID.init(uuidString:))
            track = WaveRanking.identity(title: song.title, artist: song.artist)
        }
        var tags: Set<String> {
            var result: Set<String> = []
            if !artist.isEmpty { result.insert("a:" + artist) }
            if let genre { result.insert("g:" + genre) }
            if let style { result.insert("s:" + style) }
            if let mood { result.insert("m:" + mood) }
            return result
        }
    }

    struct Event: Codable {
        let exposure: UUID
        let session: UUID
        let at: Date
        let item: Item
        let source: Source
        let reward: Double
        let chosen: Bool
        let game: Bool
        let audio: WaveAudioFeatures?
        let discovered: Bool
    }

    struct Ledger: Codable {
        var events: [Event] = []
        var directives: [String: Date] = [:]
        var attempts: [String: Int] = [:]
        var ready: [String: Int] = [:]
        var offered: [String: Int] = [:]
    }

    private(set) var ledger = Ledger()
    private(set) var session = UUID()
    private var soundReference: WaveAudioFeatures?
    private var suppressed = Set<String>()
    private var resolvedIDs: [String: UUID] = [:]
    private var graph: [UUID: [String]] = [:]
    private(set) var gameArtists = Set<String>()
    var gaming = false
    var manual = false
    var rewound = false
    private var current: [Event] { ledger.events.suffix(24).filter { $0.session == session } }
    var streak: Int { current.reversed().prefix { $0.reward < 0 }.count }
    var intent: Intent {
        if streak >= 4 { return .familiar }
        if streak >= 2 { return .recover }
        if current.suffix(5).filter({ $0.discovered && $0.reward >= 0.6 }).count >= 2 { return .explore }
        return .continueMix
    }
    var explorationBias: Double {
        switch intent {
        case .familiar: return -0.32
        case .recover: return -0.14
        case .explore: return 0.14
        case .continueMix: return 0
        }
    }

    mutating func load(_ key: String) {
        self = Self()
        if let data = UserDefaults.standard.data(forKey: key + ".radio.v1"),
           data.count <= 2_000_000, let saved = try? JSONDecoder().decode(Ledger.self, from: data) {
            ledger = saved
            ledger.events = Array(saved.events.suffix(256))
        }
    }

    func save(_ key: String) {
        if let data = try? JSONEncoder().encode(ledger) {
            UserDefaults.standard.set(data, forKey: key + ".radio.v1")
        }
    }

    mutating func resetSession() {
        session = UUID()
        suppressed.removeAll()
        soundReference = nil
        manual = false
        rewound = false
    }

    mutating func setGameArtists(_ names: [String]) {
        gameArtists = Set(names.compactMap(WaveTasteFeatureKey.artist))
    }

    mutating func record(_ song: WaveCandidate, exposure: UUID, source: Source, reward: Double,
                         audio: WaveAudioFeatures?, discovered: Bool, now: Date = Date()) {
        ledger.events.removeAll { $0.exposure == exposure }
        ledger.events.append(Event(exposure: exposure, session: session, at: now, item: Item(song),
                                   source: source, reward: reward, chosen: manual || (rewound && reward > 0),
                                   game: gaming, audio: audio, discovered: discovered))
        ledger.events = Array(ledger.events.suffix(256))
    }

    mutating func feedback(_ choice: Choice, for song: WaveCandidate, audio: WaveAudioFeatures? = nil, now: Date = Date()) {
        let item = Item(song)
        switch choice {
        case .artist: ledger.directives["a:" + item.artist] = now
        case .sound:
            soundReference = audio
            for tag in item.tags where !tag.hasPrefix("a:") { ledger.directives[tag] = now }
        case .lessGenre:
            if let genre = item.genre { ledger.directives["less:" + genre] = now }
        case .later: suppressed.formUnion(item.tags)
        case .tired: ledger.directives["rest:" + item.artist] = now
        }
        if ledger.directives.count > 96, let key = ledger.directives.min(by: { $0.value < $1.value })?.key {
            ledger.directives[key] = nil
        }
    }

    // Only positive, identified artists seed public searches. Never query an arbitrary library label.
    var unresolved: [String] {
        var seen = Set<String>()
        return ledger.events.reversed().compactMap { event in
            guard event.game == gaming, seen.insert(event.item.artist).inserted, event.reward >= 0.6,
                  event.item.mbid == nil, resolvedIDs[event.item.artist] == nil else { return nil }
            return event.item.name
        }
    }

    mutating func resolve(_ artist: String, id: UUID) {
        guard let key = WaveTasteFeatureKey.artist(artist), resolvedIDs.count < 24 else { return }
        resolvedIDs[key] = id
    }

    var anchors: [UUID] {
        var seen = Set<UUID>()
        var artists = Set<String>()
        return Array(ledger.events.reversed().compactMap { event -> UUID? in
            guard event.game == gaming, artists.insert(event.item.artist).inserted,
                  event.reward >= 0.6, let id = event.item.mbid ?? resolvedIDs[event.item.artist], seen.insert(id).inserted else { return nil }
            return id
        }.prefix(12))
    }

    mutating func connect(_ seed: UUID, names: [String]) {
        let valid = Set(anchors)
        graph = graph.filter { valid.contains($0.key) }
        graph[seed] = Array(names.prefix(12))
    }
    mutating func forgetGraph() { graph.removeAll(); resolvedIDs.removeAll() }

    var neighbors: [String] {
        let all = anchors.flatMap { graph[$0] ?? [] }
        let counts = Dictionary(grouping: all, by: { WaveTasteFeatureKey.artist($0) ?? "" })
        return counts.values.sorted { a, b in
            a.count == b.count ? a[0] < b[0] : a.count > b.count
        }.map { $0[0] }
    }

    func rediscover(now: Date = Date()) -> [WaveCandidate] {
        var seen = Set<String>()
        var result: [WaveCandidate] = []
        for event in ledger.events.reversed() where event.game == gaming {
            let item = event.item
            guard seen.insert(item.track).inserted, event.reward >= 0.6,
                  now.timeIntervalSince(event.at) > 30 * 86400,
                  let candidate = WaveCatalog.suggestion(title: item.title, artist: item.name, duration: nil,
                                                         preferredArtist: item.name) else { continue }
            result.append(candidate)
            if result.count == 3 { break }
        }
        return result
    }

    /// Nearest historical session prefixes, with only the immediately following item as target.
    /// No current-session suffix, cross-mode transition or future observation can vote.
    func continuations() -> [String: Double] {
        let query = Set(current.suffix(4).filter { $0.reward > 0 }.flatMap { $0.item.tags })
        guard !query.isEmpty else { return [:] }
        var best: [UUID: (Double, Item)] = [:]
        var prefix: [Item] = []
        var previous: UUID?
        for e in ledger.events where e.game == gaming && e.session != session {
            if previous != e.session { prefix = []; previous = e.session }
            guard e.reward > 0 else { prefix = []; continue }
            let tags = Set(prefix.suffix(4).flatMap { $0.tags })
            let overlap = Double(query.intersection(tags).count) / Double(query.union(tags).count)
            if overlap > (best[e.session]?.0 ?? 0) { best[e.session] = (overlap, e.item) }
            prefix.append(e.item)
        }
        var votes: [String: Double] = [:]
        for (weight, item) in best.values.sorted(by: { $0.0 == $1.0 ? $0.1.track < $1.1.track : $0.0 > $1.0 }).prefix(5) {
            for tag in item.tags { votes[tag, default: 0] += weight }
        }
        return votes
    }

    struct Adjustment {
        var score: Double = 0
        var reason = "Wave discovery reason"
        var strongest = 0.0
        mutating func add(_ value: Double, _ label: String) {
            score += value
            if value > strongest { strongest = value; reason = label }
        }
    }

    /// Recompute once per batch. Shrink sparse evidence towards neutral, and cap
    /// repeated implicit votes so autoplay cannot indefinitely amplify itself.
    func evaluate(_ songs: [WaveCandidate], sources: [String: Source], now: Date = Date()) -> [String: Adjustment] {
        let history = ledger.events.filter { $0.game == gaming }
        let votes = continuations()
        let recent = current
        let recovery = streak
        var totals: [String: Double] = [:], counts: [String: Double] = [:]
        var trend: [String: Double] = [:], sourceVotes: [Source: Double] = [:], sourceCount: [Source: Double] = [:]
        var daily: [String: Int] = [:]
        var clusters: [[String: Double]] = []
        var norms: [Double] = []
        var links: [String: Int] = [:]
        for seed in anchors {
            for artist in Set((graph[seed] ?? []).compactMap(WaveTasteFeatureKey.artist)) { links[artist, default: 0] += 1 }
        }
        for event in history.reversed() {
            let age = max(0, now.timeIntervalSince(event.at) / 86400)
            let dayKey = event.item.track + ":" + String(Int(event.at.timeIntervalSince1970 / 86400))
            daily[dayKey, default: 0] += 1
            guard daily[dayKey, default: 0] <= 2 else { continue }
            let weight = exp2(-age / 45) * (event.chosen || abs(event.reward) == 1 ? 1 : 0.65)
            let tags = event.item.tags
            for tag in tags {
                totals[tag, default: 0] += event.reward * weight
                counts[tag, default: 0] += weight
                trend[tag, default: 0] += event.reward * (age < 7 ? 1 : age < 28 ? -1.0 / 3 : 0)
            }
            if !event.chosen {
                sourceVotes[event.source, default: 0] += event.reward * weight
                sourceCount[event.source, default: 0] += weight
            }
            guard event.reward >= 0.6, !tags.isEmpty else { continue }
            // Online spherical clustering over artist, genre, microgenre and mood.
            var index = 0, best = 0.0
            for i in clusters.indices where norms[i] > 0 {
                let dot = tags.reduce(0.0) { $0 + (clusters[i][$1] ?? 0) }
                let cosine = dot / sqrt(norms[i] * Double(tags.count))
                if cosine > best { index = i; best = cosine }
            }
            if best < 0.28 && clusters.count < 8 {
                index = clusters.count
                clusters.append([:])
                norms.append(0)
            }
            guard best > 0 || norms[index] == 0 else { continue }
            for tag in tags {
                let old = clusters[index][tag] ?? 0
                norms[index] += weight * (2 * old + weight)
                clusters[index][tag] = old + weight
            }
        }
        let hour = Calendar.current.component(.hour, from: now)
        let samePeriod = history.suffix(80).filter {
            $0.reward >= 0.6 && Calendar.current.component(.hour, from: $0.at) / 6 == hour / 6
        }
        let periodTags = Dictionary(grouping: samePeriod.flatMap { $0.item.tags }, by: { $0 })
        let activeTags = recent.suffix(4).filter { $0.reward > 0 }.flatMap { $0.item.tags }
        let query = SparseVector(Dictionary(grouping: activeTags, by: { $0 }).mapValues { Double($0.count) })
        let centroids = clusters.map(SparseVector.init)
        let active = centroids.max { query.cosine(to: $0) < query.cosine(to: $1) }
        func fresh(_ key: String, days: Double) -> Bool {
            guard let date = ledger.directives[key] else { return false }
            return now.timeIntervalSince(date) < days * 86400
        }

        var result: [String: Adjustment] = [:]
        for song in songs {
            let item = Item(song), source = sources[song.id] ?? .telegram
            var value = Adjustment()
            let tags = item.tags.sorted()
            let vector = SparseVector(Dictionary(uniqueKeysWithValues: tags.map { ($0, 1.0) }))
            if let active, recovery < 3 {
                value.add(0.10 * active.cosine(to: vector) * query.cosine(to: active), "Wave cluster reason")
            }
            if samePeriod.count >= 4 {
                let hits = tags.map { periodTags[$0]?.count ?? 0 }.max() ?? 0
                value.add(0.03 * Double(hits) / Double(samePeriod.count), "Wave history reason")
            }
            let affinity = tags.reduce(0.0) { $0 + (totals[$1] ?? 0) / (3 + (counts[$1] ?? 0)) }
            value.add((recovery >= 4 ? 0.28 : 0.13) * affinity / Double(max(1, tags.count)), "Wave history reason")
            let motion = tags.reduce(0.0) { $0 + (trend[$1] ?? 0) }
            value.add(0.035 * tanh(motion / 4), "Wave history reason")
            if recovery < 3 {
                value.add(0.09 * min(1, tags.compactMap { votes[$0] }.max() ?? 0), "Wave session reason")
            }
            value.add(0.05 * Double(min(3, links[item.artist] ?? 0)), "Wave neighbor reason")
            value.add(0.08 * (sourceVotes[source] ?? 0) / (6 + (sourceCount[source] ?? 0)), "Wave source reason")
            if gaming && gameArtists.contains(item.artist) { value.add(0.18, "Wave game reason") }
            if source == .rediscovery { value.add(0.06, "Wave rediscovery reason") }
            if tags.contains(where: { fresh($0, days: 30) }) { value.add(0.18, "Wave preference reason") }
            if let genre = item.genre, fresh("less:" + genre, days: 30) { value.score -= 0.22 }
            if fresh("rest:" + item.artist, days: 7) { value.score -= 0.38 }
            if !suppressed.isDisjoint(with: tags) { value.score -= 0.20 }
            for (i, event) in recent.suffix(10).reversed().enumerated() {
                let fade = exp2(-Double(i) / 3 - max(0, now.timeIntervalSince(event.at)) / 900)
                if event.item.artist == item.artist { value.score -= 0.10 * fade }
                if let g = item.genre, event.item.genre == g { value.score -= (event.reward < 0 ? 0.08 : 0.014) * fade }
                if let style = item.style, event.item.style == style { value.score -= 0.022 * fade }
                if let mood = item.mood, event.item.mood == mood { value.score -= 0.009 * fade }
            }
            if song.title.range(of: #"\b(sped up|slowed|nightcore|remix|karaoke)\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
                value.score -= 0.035
            }
            value.score = min(0.32, max(-0.45, value.score))
            result[song.id] = value
        }
        return result
    }
}

extension WavePersonalization {
    mutating func count(_ source: Source, at stage: WritableKeyPath<Ledger, [String: Int]>) {
        ledger[keyPath: stage][source.rawValue, default: 0] += 1
    }

    /// Rerank only unplayed, already downloaded slots. Missing acoustic data is neutral.
    func plan(_ songs: [WaveCandidate], sources: [String: Source], features: [String: WaveAudioFeatures],
              previous: WaveAudioFeatures?, quality: [String: Double], avoiding artist: String?) -> [Int] {
        let adjustments = evaluate(songs, sources: sources)
        let liked = ledger.events.reversed().filter { $0.game == gaming && $0.reward >= 0.6 }.compactMap(\.audio).prefix(8)
        var pending = Array(songs.indices), result: [Int] = []
        var last = previous
        while !pending.isEmpty {
            let eligible = pending.filter {
                WaveCatalog.permitsArtist(songs[$0].artist, active: artist, upcoming: result.map { songs[$0].artist })
            }
            func score(_ index: Int) -> Double {
                let id = songs[index].id
                var score = (adjustments[id]?.score ?? 0) + (quality[id] ?? 0) - 0.022 * Double(index)
                if let audio = features[id] {
                    if let reference = soundReference, let similarity = audio.similarity(to: reference) {
                        score += 0.22 * (similarity - 0.5)
                    }
                    let match = liked.compactMap { audio.similarity(to: $0) }.max() ?? 0.5
                    score += 0.12 * (match - 0.5)
                    if let last, let similarity = audio.similarity(to: last) { score += 0.10 * (similarity - 0.5) }
                }
                return score
            }
            guard let index = (eligible.isEmpty ? pending : eligible).max(by: { score($0) < score($1) }) else { break }
            result.append(index)
            last = features[songs[index].id]
            pending.removeAll { $0 == index }
        }
        return result
    }

    /// Walk forward chronologically. Score only observed continuations for which
    /// a prior session supplied votes. This measures coverage, not causal lift.
    func replay() -> (eligible: Int, predictions: Int, hits: Int) {
        var prefix = Self()
        var eligible = 0, predictions = 0, hits = 0
        for event in ledger.events where event.game == gaming {
            prefix.gaming = gaming
            prefix.session = event.session
            if event.reward > 0, prefix.current.contains(where: { $0.reward > 0 }) {
                eligible += 1
                let votes = prefix.continuations().filter { $0.key.hasPrefix("a:") }
                    .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
                if !votes.isEmpty {
                    predictions += 1
                    if votes.prefix(5).contains(where: { $0.key == "a:" + event.item.artist }) { hits += 1 }
                }
            }
            prefix.ledger.events.append(event)
        }
        return (eligible, predictions, hits)
    }

    #if DEBUG
    /// Counterfactual reranking, without modifying the live queue or recording synthetic likes.
    func simulate(_ candidates: [WaveCandidate], sources: [String: Source], skips: Int) -> String {
        var copy = self
        for song in candidates.prefix(skips) {
            copy.record(song, exposure: UUID(), source: sources[song.id] ?? .telegram, reward: -0.4,
                        audio: nil, discovered: false)
        }
        let rows = copy.evaluate(candidates, sources: sources)
        let ordered = candidates.sorted { (rows[$0.id]?.score ?? 0) > (rows[$1.id]?.score ?? 0) }
        let names = ordered.prefix(5).map { $0.artist + " " + String(format: "%+.2f", rows[$0.id]?.score ?? 0) }
        return copy.intent.rawValue + " · " + names.joined(separator: ", ")
    }

    var report: String {
        Source.allCases.map { source in
            let rows = ledger.events.filter { $0.source == source }
            let key = source.rawValue
            return "\(key)   \(ledger.offered[key] ?? 0) → \(ledger.attempts[key] ?? 0) → \(ledger.ready[key] ?? 0)" +
                "   outcomes \(rows.count)   skips \(rows.filter { $0.reward == -0.4 }.count)" +
                "   ≥90%* \(rows.filter { $0.reward == 0.6 }.count)   likes \(rows.filter { $0.reward == 1 }.count)"
        }.joined(separator: "\n")
    }
    #endif
}
