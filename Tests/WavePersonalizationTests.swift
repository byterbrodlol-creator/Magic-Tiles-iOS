import Foundation

@main enum WavePersonalizationTests {
    static func main() {
        let a = UUID(), b = UUID()
        func track(_ artist: String, _ genre: String, _ id: UUID? = nil) -> WaveCandidate {
            .init(id: artist, title: "Test", artist: artist, genre: genre,
                  musicBrainzArtistID: id?.uuidString, backend: .telegramQuery, canSave: false)
        }
        let one = track("Alpha", "house", a), two = track("Beta", "rock", b), three = track("Third", "folk")
        let data = Data("""
        {"\(a)":[{"similar_artist_mbid":"\(a)","similar_artist_name":"Alpha"}],
         "\(b)":[{"similar_artist_mbid":"\(b)","similar_artist_name":"Beta"}]}
        """.utf8)
        precondition(ListenBrainzClient.names(data, excluding: a) == ["Beta"])
        precondition(ListenBrainzClient.names(Data(), excluding: a).isEmpty)
        var model = WavePersonalization()
        let old = Date().addingTimeInterval(-32 * 86400)
        func add(_ song: WaveCandidate, _ score: Double, _ exposure: UUID = UUID()) {
            model.record(song, exposure: exposure, source: .telegram, reward: score, audio: nil,
                         discovered: true, now: old)
        }
        add(one, 1)
        add(two, 0.6)
        precondition(model.intent == .explore)
        model.connect(a, names: ["Gamma", "Third"])
        model.connect(b, names: ["Third"])
        precondition(model.neighbors.first == "Third")
        model.resetSession()
        add(one, 1)
        precondition(model.continuations()["a:beta"] == 1)
        precondition(model.rediscover().count == 2)
        var replay = model
        replay.record(two, exposure: UUID(), source: .telegram, reward: 0.6, audio: nil, discovered: false)
        let measured = replay.replay()
        precondition(measured.eligible == 2 && measured.predictions == 1 && measured.hits == 1)
        let exposure = UUID()
        add(three, 1, exposure)
        add(three, -1, exposure)
        precondition(model.ledger.events.count == 4 && model.rediscover().count == 2)
        add(three, -0.4)
        precondition(model.intent == .recover)
        add(three, -0.4)
        add(two, -0.4)
        precondition(model.intent == .familiar)
        model.resetSession()
        precondition(model.streak == 0)
        model.feedback(.tired, for: one)
        precondition(model.evaluate([one], sources: [:])[one.id]!.score < 0)
        let order = model.plan([two, one], sources: [:], features: [:], previous: nil, quality: [:], avoiding: "Beta")
        precondition(order == [1, 0])
        var fallback = WavePersonalization()
        fallback.record(three, exposure: UUID(), source: .telegram, reward: 1, audio: nil, discovered: true)
        precondition(fallback.unresolved == ["Third"])
        fallback.resolve("Third", id: a)
        precondition(fallback.anchors == [a] && fallback.unresolved.isEmpty)
        fallback.forgetGraph()
        precondition(fallback.anchors.isEmpty)
        fallback.resetSession()
        let low = WaveAudioFeatures(bass: 0.0), high = WaveAudioFeatures(bass: 1.0)
        fallback.feedback(.sound, for: three, audio: high)
        let slots = fallback.plan([one, two], sources: [:], features: [one.id: low, two.id: high],
                                  previous: nil, quality: [:], avoiding: nil)
        precondition(slots == [1, 0])
        model.gaming = true
        precondition(model.rediscover().isEmpty && model.anchors.isEmpty)
        model.setGameArtists(["Third"])
        precondition(model.evaluate([three], sources: [:])[three.id]!.score > 0)
        for _ in 0..<270 { add(two, 1) }
        precondition(model.ledger.events.count == 256)
        let key = UUID().uuidString
        model.save(key)
        model.load(key)
        precondition(model.ledger.events.count == 256)
        UserDefaults.standard.removeObject(forKey: key + ".radio.v1")
        model.load(UUID().uuidString)
        precondition(model.ledger.events.isEmpty)
        print("Wave personalization passed")
    }
}
