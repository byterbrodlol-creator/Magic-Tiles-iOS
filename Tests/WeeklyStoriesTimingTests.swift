import Foundation

@main struct WeeklyStoriesTimingTests {
    static func main() {
        typealias Clock = WeeklyStoryTimeline
        var story = Clock(index: -1)
        precondition(story.index == 0 && story.progress(0) == 0)
        precondition(!story.advance(5) && story.elapsed == 0.18)
        precondition(!story.advance(.nan) && !story.advance(-1) && story.elapsed == 0.18)
        precondition(!story.apply(.stay) && story.elapsed == 0.18)
        precondition(!story.apply(.back) && story.elapsed == 0)
        for index in 0..<5 {
            for _ in 0..<66 { precondition(!story.advance(0.1)) }
            precondition(story.index == index && story.progress(index) > 0.98)
            if index > 0 { precondition(story.progress(index - 1) == 1) }
            precondition(story.progress(index + 1) == 0)
            precondition(story.advance(0.11) == (index == 4))
        }
        precondition(!story.apply(.back) && story.reverse && story.index == 3)
        precondition(story.apply(.dismiss))
        precondition(Clock.gesture(x: 0, y: 0, left: true, held: 0.29) == .back)
        precondition(Clock.gesture(x: 0, y: 0, left: false, held: 0.3) == .stay)
        precondition(Clock.gesture(x: -51, y: 25, left: true, held: 0.5) == .next)
        precondition(Clock.gesture(x: 51, y: 25, left: false, held: 0.5) == .back)
        precondition(Clock.gesture(x: 51, y: 66, left: false, held: 0.4) == .dismiss)
        precondition(Clock.gesture(x: 10, y: 40, left: false, held: 0.05) == .stay)
        precondition(Clock.phase(0, 0.09, 0.54) == 0 && Clock.phase(1, 0.09, 0.54) == 1)
        precondition(Clock.phase(0.6, 0, 1, spring: true) > 1)
        print("Weekly story timing, transitions and gesture thresholds passed")
    }
}
