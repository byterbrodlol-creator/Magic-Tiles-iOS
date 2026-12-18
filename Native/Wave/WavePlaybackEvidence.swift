import Foundation

/// Counts intervals actually heard, not the current playhead position. Keep the
/// smallest unit of learning at one playback exposure, including seek/pause.
struct WavePlaybackEvidence {
    enum End: Equatable { case natural, userSkip, userChange, contextChange, unavailable }
    private struct Sample { let position: Double; let wall: TimeInterval }
    private var last: Sample?
    private var ranges: [ClosedRange<Double>] = []
    private var sought = false
    private(set) var seconds: Double = 0

    mutating func observe(position: Double, wallTime: TimeInterval) {
        guard position.isFinite, (0...86_400).contains(position), wallTime.isFinite else {
            breakContinuity()
            return
        }
        let before = last
        last = Sample(position: position, wall: wallTime)
        guard let before else { return }
        let wall = wallTime - before.wall
        let delta = position - before.position
        guard wall > 0, wall <= 1.8, delta > 0, delta <= wall + 0.16 else { return }
        insert(before.position...position)
    }

    mutating func breakContinuity() { last = nil }

    mutating func markSeek() {
        sought = true
        breakContinuity()
    }

    mutating func reset() { self = Self() }

    func fraction(of duration: Double) -> Double {
        guard duration.isFinite, duration > 0 else { return 0 }
        return max(0, min(1, seconds / duration))
    }

    func signal(reason: End, duration: Double, replay: Bool) -> WaveTasteVector.Seed.Signal? {
        guard reason != .unavailable, duration.isFinite, duration > 0 else { return nil }
        // Scrubbing and unstarted/stalled audio are not evidence of dislike.
        let early = reason == .userSkip && !sought && seconds >= 1
            && (last.map { $0.position / duration < 0.10 } ?? false)
        return .playback(listenedSeconds: seconds, duration: duration, explicitSkip: early, replayed: replay)
    }

    private mutating func insert(_ interval: ClosedRange<Double>) {
        if let end = ranges.last, interval.lowerBound >= end.lowerBound,
           interval.lowerBound <= end.upperBound + 0.001 {
            if interval.upperBound > end.upperBound {
                seconds += interval.upperBound - end.upperBound
                ranges[ranges.count - 1] = end.lowerBound...interval.upperBound
            }
            return
        }
        if ranges.isEmpty || interval.lowerBound > (ranges.last?.upperBound ?? 0) {
            // Pathological scrubbing never grows the recording indefinitely.
            guard ranges.count < 256 else { return }
            ranges.append(interval)
            seconds += interval.upperBound - interval.lowerBound
            return
        }
        var lo = interval.lowerBound, hi = interval.upperBound
        var start = 0
        while start < ranges.count && ranges[start].upperBound + 0.001 < lo { start += 1 }
        var stop = start
        while stop < ranges.count && ranges[stop].lowerBound <= hi + 0.001 {
            lo = min(lo, ranges[stop].lowerBound)
            hi = max(hi, ranges[stop].upperBound)
            seconds -= ranges[stop].upperBound - ranges[stop].lowerBound
            stop += 1
        }
        guard stop != start || ranges.count < 256 else { return }
        ranges.replaceSubrange(start..<stop, with: [lo...hi])
        seconds += hi - lo
    }
}
