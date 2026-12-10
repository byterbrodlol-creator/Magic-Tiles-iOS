/// Stage transitions and resume countdowns both use monotonic host time.
struct RoundCountdowns {
    private var stageDeadline: Double?
    private var resumeDeadline: Double?

    mutating func beginStage(at now: Double) { stageDeadline = now + 3 }
    mutating func clearStage() { stageDeadline = nil }
    mutating func shiftStage(by elapsed: Double) {
        if let deadline = stageDeadline { stageDeadline = deadline + elapsed }
    }

    mutating func beginResume(at now: Double) -> Bool {
        guard resumeDeadline == nil else { return false }
        resumeDeadline = now + 2
        return true
    }

    mutating func clearResume() { resumeDeadline = nil }

    func stageRemaining(at now: Double) -> Double? {
        stageDeadline.map { max(0, $0 - now) }
    }

    func resumeRemaining(at now: Double) -> Double? {
        resumeDeadline.map { max(0, $0 - now) }
    }
}
