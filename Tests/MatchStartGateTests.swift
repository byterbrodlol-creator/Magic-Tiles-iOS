@main struct MatchStartGateTests {
    static func main() {
        var gate = MatchStartGate()
        precondition(gate.begin(round: 1, now: 0, deadline: 30))
        precondition(gate.startedRound == 0, "Failed preparation must not consume a round")
        precondition(!gate.begin(round: 1, now: 0.1, deadline: 30), "Throttle duplicate room/pong callbacks")
        precondition(gate.begin(round: 1, now: 1, deadline: 30))
        precondition(!gate.begin(round: 1, now: 2, deadline: 30), "Backoff increases")
        precondition(gate.begin(round: 1, now: 3, deadline: 30))
        gate.succeeded(round: 1)
        precondition(gate.startedRound == 1)
        precondition(!gate.begin(round: 1, now: 10, deadline: 30), "Never start a successful round twice")
        precondition(gate.begin(round: 2, now: 10, deadline: 40), "New round gets a fresh retry budget")
        gate.succeeded(round: 1)
        precondition(gate.startedRound == 1, "Stale acknowledgement must not consume the new round")
        precondition(!gate.begin(round: 2, now: 40, deadline: 40), "Do not start after audio ends")
        precondition(!gate.begin(round: 3, now: .nan, deadline: 60))
        gate = MatchStartGate()
        precondition(gate.begin(round: 1, now: 0, deadline: 30), "New room resets all state")
        print("MatchStartGate: 12 assertions passed")
    }
}
