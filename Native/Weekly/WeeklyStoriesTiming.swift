import Foundation

/// One playback clock drives the reel, entrances, and progress ticks. Suspended
/// frames never catch up the story when the app returns to the foreground.
struct WeeklyStoryTimeline {
    static let count = 5
    static let duration = 6.7
    private(set) var index: Int
    private(set) var elapsed: TimeInterval = 0
    private(set) var reverse = false

    init(index: Int = 0) {
        self.index = min(Self.count - 1, max(0, index))
    }

    func progress(_ scene: Int) -> Double {
        if scene != index { return scene < index ? 1 : 0 }
        return min(1, elapsed / Self.duration)
    }

    enum Action: Equatable { case back, next, dismiss, stay }

    static func gesture(x: CGFloat, y: CGFloat, left: Bool, held: TimeInterval) -> Action {
        if y > 65, abs(x) < y { return .dismiss }
        if abs(x) > 50 { return x < 0 ? .next : .back }
        return held < 0.3 && abs(y) < 20 ? (left ? .back : .next) : .stay
    }

    /// Returns true if the caller should close the story.
    mutating func apply(_ action: Action) -> Bool {
        switch action {
        case .dismiss: return true
        case .stay: return false
        case .next:
            guard index < Self.count - 1 else { return true }
            reverse = false
            index += 1
        case .back:
            reverse = index > 0
            index = max(0, index - 1)
        }
        elapsed = 0
        return false
    }

    mutating func advance(_ seconds: TimeInterval) -> Bool {
        guard seconds.isFinite, seconds > 0 else { return false }
        elapsed += min(0.18, seconds)
        return elapsed >= Self.duration && apply(.next)
    }

    // Sample the CSS timing curves by x, including the overshoot of the spring.
    // Implicit SwiftUI animations would keep running during a long press.
    static func phase(_ elapsed: Double, _ delay: Double, _ duration: Double, spring: Bool = false) -> CGFloat {
        let x = (elapsed - delay) / duration
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        func bezier(_ t: Double, _ a: Double, _ b: Double) -> Double {
            let u = 1 - t
            return 3 * t * u * (u * a + t * b) + t * t * t
        }
        var lo = 0.0, hi = 1.0
        for _ in 0..<13 {
            let mid = (lo + hi) / 2
            let estimate = bezier(mid, spring ? 0.16 : 0.18, spring ? 0.30 : 0.26)
            if estimate < x { lo = mid } else { hi = mid }
        }
        return CGFloat(bezier((lo + hi) / 2, spring ? 1.22 : 0.86, 1))
    }
}
