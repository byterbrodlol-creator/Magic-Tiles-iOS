import Foundation

@main struct WaveExplorationTests {
    private typealias Policy = WaveExploration
    private typealias Arm = Policy.Arm

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = 2_862_933_555_777_941_757 &* state &+ 3_037_000_493
            return state
        }
    }

    private static func simulate(_ policy: Policy, arms: [Arm]) -> [Arm] {
        var rng = Seeded(state: 17)
        var budget = Policy.Budget()
        return (0..<300).map { _ in
            let pick = policy.choose(in: arms, mood: .energy, budget: budget) {
                _, posterior in posterior.draw(using: &rng)
            }!
            precondition(arms[pick.index] == pick.arm)
            budget.commit(pick)
            return pick.arm
        }
    }

    static func main() throws {
        var policy = Policy()
        var budget = Policy.Budget()
        let arms: [Arm] = [.familiar, .familiar, .adjacent, .discovery, .discovery]

        precondition(policy.choose(in: [], mood: .any, budget: budget) == nil)
        precondition(Arm.classify(preferredArtist: true, preferredGenre: true) == .familiar)
        precondition(Arm.classify(preferredArtist: false, preferredGenre: true) == .adjacent)
        precondition(Arm.classify(preferredArtist: false, preferredGenre: false) == .discovery)

        var drawnArms: [Arm] = []
        func chooseDiscovery(_ arm: Arm, _ posterior: Policy.Posterior) -> Double {
            drawnArms.append(arm)
            return arm == .discovery ? 0.9 : 0.2
        }
        let discovery = policy.choose(in: arms, mood: .energy, budget: budget, draw: chooseDiscovery)!
        precondition(drawnArms == [.familiar, .adjacent, .discovery])
        precondition(discovery.index == 3 && discovery.arm == .discovery)
        budget.commit(discovery)
        drawnArms.removeAll()
        let next = policy.choose(in: arms, mood: .energy, budget: budget, draw: chooseDiscovery)!
        precondition(drawnArms == [.familiar, .adjacent] && next.index == 0)
        let sparse = policy.choose(in: [.discovery, .discovery], mood: .energy, budget: budget) { _, _ in
            fatalError("Only one eligible arm")
        }!
        precondition(sparse.index == 0 && sparse.arm == .discovery)
        precondition(policy.choose(in: [.discovery, .familiar], mood: .energy, budget: budget) { _, _ in .nan }?.index == 1)

        let base = policy.posterior(mood: .energy, arm: .discovery)
        var failed = Policy.Exposure(mood: .energy, arm: .discovery)
        failed.note(.qualifiedPlayback)
        precondition(!failed.settle(into: &policy, allowQualifiedPlayback: false))
        var skipped = Policy.Exposure(mood: .energy, arm: .discovery)
        precondition(!skipped.settle(into: &policy))
        precondition(policy.posterior(mood: .energy, arm: .discovery) == base)

        var explicit = Policy.Exposure(mood: .energy, arm: .discovery)
        explicit.note(.qualifiedPlayback)
        explicit.note(.dislike)
        explicit.note(.qualifiedPlayback)
        precondition(explicit.settle(into: &policy, allowQualifiedPlayback: false))
        precondition(!explicit.settle(into: &policy))
        let dislike = policy.posterior(mood: .energy, arm: .discovery)
        precondition(dislike.positive == base.positive && dislike.negative == base.negative + 2)
        precondition(policy.posterior(mood: .calm, arm: .discovery) == base)

        var qualified = Policy.Exposure(mood: .energy, arm: .discovery)
        qualified.note(.qualifiedPlayback)
        qualified.note(.qualifiedPlayback)
        precondition(qualified.settle(into: &policy))
        let afterListen = policy.posterior(mood: .energy, arm: .discovery)
        precondition(afterListen.positive == base.positive + 1 && afterListen.negative == dislike.negative)

        let cold = simulate(policy, arms: arms)
        for _ in 0..<2_000 {
            var liked = Policy.Exposure(mood: .energy, arm: .adjacent)
            liked.note(.like)
            precondition(liked.settle(into: &policy))
        }
        let learned = policy.posterior(mood: .energy, arm: .adjacent)
        precondition(learned.positive > 50 && learned.positive + learned.negative <= 70)
        let warm = simulate(policy, arms: arms)
        precondition(warm == simulate(policy, arms: arms))
        precondition(warm.filter { $0 == .adjacent }.count > cold.filter { $0 == .adjacent }.count + 80)
        precondition(zip(warm, warm.dropFirst()).contains { $0.0 == .adjacent && $0.1 == .adjacent })
        precondition(zip(cold, cold.dropFirst()).allSatisfy { $0.0 != .discovery || $0.1 != .discovery })

        precondition((0...max(0, cold.count - 5)).allSatisfy {
            cold[$0..<min(cold.count, $0 + 5)].filter { $0 == .discovery }.count <= 2
        })
        let beforeSkip = policy.posterior(mood: .calm, arm: .adjacent)
        var early = Policy.Exposure(mood: .calm, arm: .adjacent)
        early.note(.quickSkip)
        precondition(early.settle(into: &policy))
        precondition(policy.posterior(mood: .calm, arm: .adjacent).negative == beforeSkip.negative + 1)
        var network = Policy.Exposure(mood: .calm, arm: .adjacent)
        network.note(.quickSkip)
        precondition(!network.settle(into: &policy, allowQualifiedPlayback: false))
        var seedA = Seeded(state: 18), seedB = Seeded(state: 18)
        let pickA = policy.choose(in: arms, mood: .calm, budget: budget, using: &seedA)
        let pickB = policy.choose(in: arms, mood: .calm, budget: budget, using: &seedB)
        precondition(pickA == pickB)

        let data = try JSONEncoder().encode(policy)
        let restored = try JSONDecoder().decode(Policy.self, from: data)
        precondition(restored == policy && data.count < 512)
        var rng = Seeded(state: 17)
        let draws = (0..<200).map { _ in base.draw(using: &rng) }
        precondition(draws.allSatisfy { 0 < $0 && $0 < 1 })
        let mean = draws.reduce(0, +) / Double(draws.count)
        precondition(abs(mean - 0.2) < 0.06)
        print("Wave exploration tests passed")
    }
}
