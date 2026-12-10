struct MultiplayerRun {
    private(set) var continues = 0
    private(set) var state = "playing"
    var audioInterrupted = false
    var publish: ((MPStats) -> Void)?

    init(publish: ((MPStats) -> Void)? = nil) {
        self.publish = publish
    }

    mutating func awaitContinue() { state = "continue" }

    mutating func resume() {
        continues += 1
        state = "playing"
    }

    mutating func finish(as outcome: String) { state = outcome }

    func stats(score: Int, combo: Int, clock: Double, duration: Double, record: PlayRecord?) -> MPStats {
        MPStats(score: score, combo: combo, perfect: record?.perfect ?? 0, great: record?.great ?? 0,
                cool: record?.cool ?? 0, miss: record?.totalMisses ?? 0,
                progress: min(1, max(0, clock / max(duration, 0.01))), state: state, continues: continues,
                xpSeconds: Int(min(1800, max(0, record?.xpSeconds ?? 0))))
    }
}
