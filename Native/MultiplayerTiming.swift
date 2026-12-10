struct MultiplayerTiming {
    private var samples: [(offset: Double, rtt: Double)] = []
    private(set) var lastPong = 0.0

    mutating func reset(at hostTime: Double) {
        samples.removeAll(keepingCapacity: true)
        lastPong = hostTime
    }

    mutating func receive(sent: Double, server: Double, observedAt hostTime: Double) -> Int? {
        let now = hostTime * 1000
        let elapsed = now - sent
        guard (0...60_000).contains(elapsed) else { return nil }
        lastPong = hostTime
        samples.append((server - (now + sent) / 2, elapsed))
        if samples.count > 12 { samples.removeFirst() }
        return Int(elapsed)
    }

    func localStart(serverTime: Double) -> Double? {
        samples.min(by: { $0.rtt < $1.rtt }).map { (serverTime - $0.offset) / 1000 }
    }
}

/// Keeps continue and terminal events pending until acknowledged by the room.
struct MultiplayerStatsOutbox {
    private var events: [MPStats] = []
    private(set) var latest: MPStats?

    mutating func queue(_ event: MPStats) {
        events.append(event)
        latest = event
    }

    mutating func sample(_ stats: MPStats) { latest = stats }

    mutating func next(after acknowledged: MPStats) -> MPStats? {
        let confirmed = events.prefix { event in
            acknowledged.continues > event.continues ||
            (acknowledged.state == event.state && acknowledged.continues == event.continues &&
             acknowledged.perfect >= event.perfect && acknowledged.great >= event.great &&
             acknowledged.cool >= event.cool && acknowledged.miss >= event.miss &&
             acknowledged.progress >= event.progress && acknowledged.score >= event.score)
        }.count
        if confirmed > 0 { events.removeFirst(confirmed) }
        guard let next = events.first ?? latest, next != acknowledged else { return nil }
        return next
    }
}
