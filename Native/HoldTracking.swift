/// Input ownership survives a pause independently of the rendered hold state.
struct HoldTracking {
    private var fingers: [ObjectIdentifier: Int] = [:]
    private var suspended: [Int: (hold: ActiveHold, clock: Double)] = [:]

    subscript(finger: ObjectIdentifier) -> Int? { fingers[finger] }

    mutating func attach(_ finger: ObjectIdentifier, to id: Int) {
        fingers[finger] = id
    }

    mutating func release(_ finger: ObjectIdentifier) -> Int? {
        fingers.removeValue(forKey: finger)
    }

    mutating func detach(note id: Int) {
        fingers = fingers.filter { $0.value != id }
    }

    mutating func discard(note id: Int) {
        suspended.removeValue(forKey: id)
        detach(note: id)
    }

    mutating func suspend(_ holds: [Int: ActiveHold], at clock: Double) {
        for (id, hold) in holds { suspended[id] = (hold, clock) }
        fingers.removeAll()
    }

    mutating func resume(note id: Int, at clock: Double, x: Double, y: Double) -> ActiveHold? {
        guard let saved = suspended.removeValue(forKey: id) else { return nil }
        var hold = saved.hold
        hold.start += max(0, clock - saved.clock)
        // The original tail deadline must survive regrabbing.
        hold.x = x
        hold.y = y
        return hold
    }

    func display(_ holds: [Int: ActiveHold]) -> [Int: ActiveHold] {
        guard !suspended.isEmpty else { return holds }
        return holds.merging(suspended.mapValues(\.hold), uniquingKeysWith: { active, _ in active })
    }

    mutating func clearFingers() { fingers.removeAll() }

    static func updateSlide(_ note: Note, _ hold: inout ActiveHold, at clock: Double) -> Int {
        let target = TileRules.xCenter(note, at: clock, y: hold.y)
        guard abs(hold.x - target) <= 0.125,
              TileRules.contains(note, at: clock, y: hold.y) else { return 0 }
        let span = max(0.001, TileRules.bottom(note, at: clock) - TileRules.top(note, at: clock))
        let physical = min(1, max(0, (TileRules.bottom(note, at: clock) - hold.y) / span))
        let progress = min(physical, hold.fillFraction)
        hold.tracked = max(hold.tracked, progress)
        let crossed = SlideCheckpoints.passed(progress, count: note.arrowCount)
        let newPulses = max(0, crossed - hold.arrowCount)
        hold.arrowCount += newPulses
        return newPulses
    }
}
