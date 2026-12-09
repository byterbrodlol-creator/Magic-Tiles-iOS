/// Match preparation runs synchronously on the main actor. An unsuccessful
/// attempt must never consume the round; the existing room/pong callbacks
/// can retry it with bounded backoff until the song ends.
struct MatchStartGate {
    private(set) var startedRound = 0
    private var attemptedRound = 0
    private var nextAttempt = -Double.infinity
    private var delay = 0.75

    mutating func begin(round: Int, now: Double, deadline: Double) -> Bool {
        guard round > startedRound, now.isFinite, deadline.isFinite, now < deadline else { return false }
        if attemptedRound != round {
            attemptedRound = round
            nextAttempt = -.infinity
            delay = 0.75
        }
        guard now >= nextAttempt else { return false }
        nextAttempt = now + delay
        delay = min(6, delay * 2)
        return true
    }

    mutating func succeeded(round: Int) {
        guard round == attemptedRound else { return }
        startedRound = round
    }
}
