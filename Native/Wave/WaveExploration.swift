import Foundation

/// A selection layer, never a catalogue source. Supply only the candidates
/// already ranked by WaveRanking and filtered for this listening context.
struct WaveExploration: Codable, Equatable, Sendable {
    enum Arm: String, Codable, Hashable, Sendable {
        case familiar, adjacent, discovery

        static func classify(preferredArtist: Bool, preferredGenre: Bool) -> Self {
            if preferredArtist { return .familiar }
            if preferredGenre { return .adjacent }
            return .discovery
        }

        fileprivate var prior: Posterior {
            switch self {
            case .familiar: return Posterior(positive: 5, negative: 2)
            case .adjacent: return Posterior(positive: 3, negative: 3)
            case .discovery: return Posterior(positive: 1, negative: 4)
            }
        }
    }

    struct Pick: Equatable, Sendable {
        let index: Int
        let arm: Arm
    }

    /// A ceiling, not a quota: two pure discovery picks cannot be queued in
    /// succession when a closer match exists. Commit only playable queue slots.
    struct Budget: Sendable {
        private var recent: [Arm] = []
        var previousWasDiscovery: Bool { recent.last == .discovery }
        // At most two discovery successes in a rolling five-slot window when
        // a familiar/adjacent option exists. No minimum or fixed alternation.
        fileprivate var discoveryCapped: Bool {
            previousWasDiscovery || recent.suffix(4).filter { $0 == .discovery }.count >= 2
        }
        mutating func commit(_ pick: Pick) {
            recent.append(pick.arm)
            if recent.count > 4 { recent.removeFirst() }
        }
    }

    enum Feedback: Equatable, Sendable {
        case like, dislike, qualifiedPlayback, quickSkip
    }

    /// Retain the mood and arm that were used to select this exposure.
    struct Exposure: Sendable {
        let mood: WaveMood
        let arm: Arm
        private var feedback: Feedback?
        private var closed = false

        init(mood: WaveMood, arm: Arm) {
            self.mood = mood
            self.arm = arm
        }

        mutating func note(_ outcome: Feedback) {
            guard !closed else { return }
            switch outcome {
            case .like, .dislike: feedback = outcome
            case .qualifiedPlayback, .quickSkip:
                if feedback == nil { feedback = outcome }
            }
        }

        /// Explicit feedback survives a subsequent infrastructure failure;
        /// success inferred from playback can be dropped on that path.
        @discardableResult
        mutating func settle(into policy: inout WaveExploration,
                             allowQualifiedPlayback: Bool = true) -> Bool {
            guard !closed else { return false }
            closed = true
            guard let feedback, allowQualifiedPlayback || (feedback != .qualifiedPlayback && feedback != .quickSkip) else {
                return false
            }
            policy.observe(feedback, mood: mood, arm: arm)
            return true
        }
    }

    struct Posterior: Equatable, Sendable {
        let positive: Int
        let negative: Int

        // Integer-shape Gamma samples are sums of exponential variables.
        // The evidence cap bounds both loops (no rejection sampling).
        func draw<R: RandomNumberGenerator>(using rng: inout R) -> Double {
            guard positive > 0, negative > 0 else { return 0.5 }
            var x = 0.0, y = 0.0
            for _ in 0..<positive { x -= log(Self.uniformOpen(using: &rng)) }
            for _ in 0..<negative { y -= log(Self.uniformOpen(using: &rng)) }
            return x / (x + y)
        }

        private static func uniformOpen<R: RandomNumberGenerator>(using rng: inout R) -> Double {
            (Double(rng.next() >> 11) + 1) / 9_007_199_254_740_994
        }
    }

    private struct Counts: Codable, Equatable, Sendable {
        private static let cap = 64
        var positive = 0
        var negative = 0

        init() {}

        private enum CodingKeys: String, CodingKey { case positive, negative }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            positive = min(Self.cap, max(0, try values.decode(Int.self, forKey: .positive)))
            negative = min(Self.cap, max(0, try values.decode(Int.self, forKey: .negative)))
            if positive + negative > Self.cap {
                positive /= 2
                negative /= 2
            }
        }

        mutating func add(_ feedback: Feedback) {
            let weight = feedback == .qualifiedPlayback || feedback == .quickSkip ? 1 : 2
            if positive + negative + weight > Self.cap {
                positive /= 2
                negative /= 2
            }
            if feedback == .dislike || feedback == .quickSkip { negative += weight }
            else { positive += weight }
        }
    }

    // At most WaveMood.allCases.count × 3 entries. No candidate data is stored.
    private var stats: [WaveMood: [Arm: Counts]] = [:]

    init() {}

    func posterior(mood: WaveMood, arm: Arm) -> Posterior {
        let prior = arm.prior
        let counts = stats[mood]?[arm] ?? Counts()
        return Posterior(positive: prior.positive + counts.positive,
                         negative: prior.negative + counts.negative)
    }

    private mutating func observe(_ feedback: Feedback, mood: WaveMood, arm: Arm) {
        var context = stats[mood] ?? [:]
        context[arm, default: Counts()].add(feedback)
        stats[mood] = context
    }

    func choose(in rankedArms: [Arm], mood: WaveMood, budget: Budget) -> Pick? {
        var rng = SystemRandomNumberGenerator()
        return choose(in: rankedArms, mood: mood, budget: budget, using: &rng)
    }

    func choose<R: RandomNumberGenerator>(in rankedArms: [Arm], mood: WaveMood, budget: Budget, using rng: inout R) -> Pick? {
        choose(in: rankedArms, mood: mood, budget: budget) { _, posterior in
            posterior.draw(using: &rng)
        }
    }

    /// Thompson sampling selects the arm, base order selects its first member.
    /// Stable ranking breaks ties. If only one arm exists, no RNG is used.
    func choose(in rankedArms: [Arm], mood: WaveMood, budget: Budget,
                draw: (Arm, Posterior) -> Double) -> Pick? {
        var seen = Set<Arm>()
        var options = rankedArms.enumerated().filter { seen.insert($0.element).inserted }
        if budget.discoveryCapped, options.contains(where: { $0.element != .discovery }) {
            options.removeAll { $0.element == .discovery }
        }
        guard let first = options.first else { return nil }
        let fallback = Pick(index: first.offset, arm: first.element)
        guard options.count > 1 else { return fallback }

        var winner = fallback
        var best = -Double.infinity
        for (index, arm) in options {
            let sample = draw(arm, posterior(mood: mood, arm: arm))
            guard sample.isFinite, (0.0...1.0).contains(sample), sample > best else { continue }
            winner = Pick(index: index, arm: arm)
            best = sample
        }
        return winner
    }
}
