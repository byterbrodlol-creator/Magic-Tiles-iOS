import Foundation

/// Value-only sequencing: no audio, UI, or persistence dependencies.
struct OfflineQueue: Codable {
    enum RepeatMode: Int, CaseIterable, Codable { case off, all, one }
    enum ShuffleMode { case off, regular, smart }
    private(set) var order: [UUID] = []
    private(set) var upcoming: [UUID] = []
    private(set) var history: [UUID] = []
    private(set) var current: UUID?
    private(set) var shuffle = false
    // Optional so bookmarks from before Smart Shuffle still decode.
    private struct SmartMix: Codable {
        var picks = Set<UUID>()
        var extras = Set<UUID>()
        var removed = Set<UUID>()
    }
    private var mix: SmartMix?
    // Disabling a mix stops future picks, but a Wave song in progress keeps
    // its badge and still counts toward spacing if the user cycles back.
    private var recentWave: UUID?
    var smartShuffle: Bool { mix != nil }
    // Keep existing bookmarks compatible and derive the button state from
    // the actual queue, including after a restore or a change of track.
    var shuffleMode: ShuffleMode { smartShuffle ? .smart : shuffle ? .regular : .off }
    func isWavePick(_ id: UUID) -> Bool {
        mix?.picks.contains(id) == true || (current == id && recentWave == id)
    }
    var waveSlots: [UUID] { upcoming.filter(isWavePick) }
    // Store the remaining non-shuffled sequence, not a second playback queue.
    // Consumed tracks and explicit queue edits are mirrored into it.
    private var orderedUpcoming: [UUID] = []
    private var playedInCycle = 0

    var progressIndex: Int? { current == nil ? nil : playedInCycle }
    var progressCount: Int { current == nil ? 0 : playedInCycle + 1 + upcoming.count }
    func progressDestination(_ direction: Int) -> Int {
        guard let index = progressIndex else { return 0 }
        if direction > 0, nextPreview != nil { return upcoming.isEmpty ? 0 : index + 1 }
        if direction < 0, previousPreview != nil { return max(0, index - 1) }
        return index
    }
    var repeatMode: RepeatMode = .off

    static func unique(_ ids: [UUID]) -> [UUID] {
        var seen = Set<UUID>()
        return ids.filter { seen.insert($0).inserted }
    }

    mutating func reconcile(_ ids: [UUID], temporary: Set<UUID> = []) {
        let library = Set(ids)
        let valid = library.union(temporary)
        order = Self.unique(order.filter { library.contains($0) } + ids)
        upcoming = upcoming.filter { valid.contains($0) }
        orderedUpcoming = orderedUpcoming.filter { valid.contains($0) }
        mix?.picks.formIntersection(valid)
        mix?.extras.formIntersection(valid)
        if let recentWave, !valid.contains(recentWave) { self.recentWave = nil }
        playedInCycle = history.suffix(playedInCycle).filter { valid.contains($0) }.count
        history = history.filter { valid.contains($0) }
        if let current = current, !valid.contains(current) { self.current = nil; playedInCycle = 0 }
        repairSpacing()
    }

    mutating func select(_ id: UUID, from source: [UUID]? = nil) {
        guard order.contains(id) || upcoming.contains(id) else { return }
        if let source = source {
            if smartShuffle { mix = SmartMix(picks: isWavePick(id) ? [id] : []) }
            recentWave = nil
            let known = Set(order)
            let ids = Self.unique(source).filter { known.contains($0) }
            history = []
            playedInCycle = 0
            let i = ids.firstIndex(of: id)
            upcoming = i.map { Array(ids.dropFirst($0 + 1)) + Array(ids.prefix($0)) } ?? []
            orderedUpcoming = shuffle ? upcoming : []
            if shuffle { randomizeUpcoming() }
        } else {
            if let old = current, old != id { history.append(old); playedInCycle += 1 }
            upcoming.removeAll { $0 == id }
            orderedUpcoming.removeAll { $0 == id }
        }
        current = id
        repairSpacing()
    }

    private func cycle(after id: UUID) -> [UUID] {
        guard let index = order.firstIndex(of: id) else { return order }
        guard order.count > 1 else { return [] }
        // Wrap normally, including the last song at the end of the new cycle.
        return Array(order.dropFirst(index + 1)) + Array(order.prefix(index + 1))
    }
    var nextPreview: UUID? { upcoming.first ?? current.flatMap { cycle(after: $0).first } }
    var transitionTarget: UUID? {
        guard repeatMode != .one, !upcoming.isEmpty || repeatMode == .all,
              let next = nextPreview, next != current else { return nil }
        return next
    }
    var previousPreview: UUID? { history.last ?? current.flatMap { id in
        guard let i = order.firstIndex(of: id), order.count > 1 else { return nil }
        return order[(i + order.count - 1) % order.count]
    } }

    mutating func setShuffle(_ enabled: Bool) {
        if smartShuffle {
            recentWave = [current, history.last].compactMap { $0 }.first(where: isWavePick)
            let extras = mix?.extras ?? []
            upcoming.removeAll { extras.contains($0) }
            orderedUpcoming.removeAll { extras.contains($0) }
            mix = nil
        }
        guard shuffle != enabled else { return }
        shuffle = enabled
        if enabled {
            orderedUpcoming = upcoming
            randomizeUpcoming()
        } else {
            let remaining = Set(upcoming)
            let restored = orderedUpcoming.filter { remaining.contains($0) }
            let known = Set(restored)
            upcoming = restored + upcoming.filter { !known.contains($0) }
            orderedUpcoming = []
        }
    }

    mutating func cycleShuffle() {
        switch shuffleMode {
        case .off: setShuffle(true)
        case .regular:
            mix = SmartMix()
            if let recentWave, recentWave == current || recentWave == history.last {
                mix?.picks.insert(recentWave)
            }
            recentWave = nil
        case .smart: setShuffle(false)
        }
    }

    /// Partition the unplayed source before mixing. A local Wave selection
    /// moves to its slot exactly once. Outside picks never enter the source.
    mutating func arrangeWave(_ ranked: [UUID], gap: () -> Int = { Int.random(in: 2...3) }) {
        guard var plan = mix, let current else { return }
        let played = Set(history).union([current])
        let original = upcoming.filter { !plan.extras.contains($0) }
        let members = Set(original)
        let available = Self.unique(ranked).filter { !played.contains($0) && !plan.removed.contains($0) }
        var run = 0
        for id in ([current] + Array(history.suffix(2).reversed())) {
            if plan.picks.contains(id) { break }
            run += 1
        }
        plan.picks.formIntersection(played)
        plan.extras.formIntersection(played)
        var slots: [(Int, UUID)] = []
        var remaining = original.count
        for id in available {
            let local = members.contains(id)
            let goal = min(3, max(2, gap()))
            let fits = remaining - (local ? 1 : 0) + run
            let count = max(0, min(goal, max(2, fits)) - run)
            guard remaining >= count + (local ? 1 : 0) else { break }
            slots.append((count, id))
            plan.picks.insert(id)
            if !local { plan.extras.insert(id) }
            remaining -= count + (local ? 1 : 0)
            run = 0
        }
        var ordinary = original.filter { !plan.picks.contains($0) }.makeIterator()
        var result: [UUID] = []
        for (count, id) in slots {
            for _ in 0..<count { if let next = ordinary.next() { result.append(next) } }
            result.append(id)
        }
        result.append(contentsOf: ordinary)
        upcoming = result
        mix = plan
    }

    /// Keep ephemeral discoveries out of saved and cloud-synced bookmarks.
    func bookmark(excluding temporary: Set<UUID>) -> Self {
        guard !temporary.isEmpty else { return self }
        var copy = self
        if let current, temporary.contains(current) {
            copy.current = copy.history.last { !temporary.contains($0) }
            if let last = copy.current, let i = copy.history.lastIndex(of: last) {
                copy.history.removeSubrange(i...)
                copy.playedInCycle = min(copy.history.count, max(0, playedInCycle - (history.count - i)))
            }
        }
        copy.reconcile(order)
        return copy
    }

    // When the listener edits a queue manually, don't leave two picks
    // adjacent. Respect explicit placement of ordinary songs.
    private mutating func repairSpacing() {
        guard smartShuffle else { return }
        let picks = waveSlots
        var lastWave = current.map(isWavePick) ?? false
        for id in upcoming {
            let wave = isWavePick(id)
            if lastWave && wave { arrangeWave(picks); return }
            lastWave = wave
        }
    }

    mutating func advance(automatic: Bool) -> UUID? {
        guard let old = current else { return nil }
        if automatic && repeatMode == .one { return old }
        let newCycle = upcoming.isEmpty
        if newCycle {
            guard !automatic || repeatMode == .all else { return nil }
            recentWave = nil
            if smartShuffle { mix = SmartMix() }
            upcoming = cycle(after: old)
            if shuffle {
                orderedUpcoming = upcoming
                // Keep the advertised first song and shuffle the remainder once.
                if upcoming.count > 2 {
                    let first = upcoming.removeFirst()
                    upcoming.shuffle()
                    upcoming.insert(first, at: 0)
                }
            }
            if upcoming.isEmpty { return repeatMode == .all ? old : nil }
        }
        let next = upcoming.removeFirst()
        orderedUpcoming.removeAll { $0 == next }
        history.append(old)
        playedInCycle = newCycle ? 0 : playedInCycle + 1
        current = next
        return next
    }

    mutating func previous() -> UUID? {
        guard let old = current, let next = previousPreview else { return nil }
        if !history.isEmpty { history.removeLast() }
        upcoming.removeAll { $0 == old || $0 == next }
        upcoming.insert(old, at: 0)
        if shuffle {
            orderedUpcoming.removeAll { $0 == old || $0 == next }
            orderedUpcoming.insert(old, at: 0)
        }
        playedInCycle = max(0, playedInCycle - 1)
        current = next
        return next
    }

    mutating func append(_ id: UUID) {
        guard order.contains(id), id != current, !upcoming.contains(id) else { return }
        upcoming.append(id)
        if shuffle { orderedUpcoming.append(id) }
    }
    mutating func playNext(_ id: UUID) {
        guard order.contains(id), id != current else { return }
        mix?.picks.remove(id)
        mix?.extras.remove(id)
        upcoming.removeAll { $0 == id }
        upcoming.insert(id, at: 0)
        if shuffle {
            orderedUpcoming.removeAll { $0 == id }
            orderedUpcoming.insert(id, at: 0)
        }
    }
    mutating func remove(_ id: UUID) {
        mix?.removed.insert(id)
        mix?.picks.remove(id)
        mix?.extras.remove(id)
        upcoming.removeAll { $0 == id }
        orderedUpcoming.removeAll { $0 == id }
        repairSpacing()
    }
    private mutating func randomizeUpcoming() {
        guard upcoming.count > 1 else { return }
        let old = upcoming
        upcoming.shuffle()
        if upcoming == old { upcoming.append(upcoming.removeFirst()) }
    }
    // Explicit "shuffle queue" remains an intentional manual edit.
    mutating func shuffleUpcoming() {
        randomizeUpcoming()
        if smartShuffle { arrangeWave(waveSlots) }
        else if shuffle { orderedUpcoming = upcoming }
    }
    mutating func moveUpcoming(_ id: UUID, before target: UUID) {
        guard id != target, let from = upcoming.firstIndex(of: id), let to = upcoming.firstIndex(of: target) else { return }
        upcoming = Self.moving(upcoming, id: id, before: target)
        repairSpacing()
        if shuffle && orderedUpcoming.contains(id) && orderedUpcoming.contains(target) {
            orderedUpcoming.removeAll { $0 == id }
            if let index = orderedUpcoming.firstIndex(of: target) {
                orderedUpcoming.insert(id, at: index + (from < to ? 1 : 0))
            }
        }
    }
    mutating func setOrder(_ ids: [UUID]) {
        let valid = Set(order)
        order = Self.unique(ids.filter { valid.contains($0) } + order)
    }
    static func moving(_ ids: [UUID], id: UUID, before target: UUID) -> [UUID] {
        guard id != target, let from = ids.firstIndex(of: id), let to = ids.firstIndex(of: target) else { return ids }
        var result = ids
        result.remove(at: from)
        result.insert(id, at: to)
        return result
    }
    static func replacingVisible(_ all: [UUID], with visible: [UUID]) -> [UUID] {
        let subset = Set(visible)
        guard subset.count == visible.count, subset.isSubset(of: Set(all)) else { return all }
        var iterator = visible.makeIterator()
        return all.map { subset.contains($0) ? (iterator.next() ?? $0) : $0 }
    }
}

extension OfflineQueue {
    var safeForRestore: Bool {
        playedInCycle >= 0 && playedInCycle <= history.count &&
        Set(order).count == order.count && Set(upcoming).count == upcoming.count
    }
    mutating func relink(_ mapping: [UUID:UUID], available: [UUID]) {
        func ids(_ input: [UUID]) -> [UUID] { Self.unique(input.map { mapping[$0] ?? $0 }) }
        order = ids(order)
        history = history.map { mapping[$0] ?? $0 }
        upcoming = ids(upcoming)
        orderedUpcoming = ids(orderedUpcoming)
        if var plan = mix {
            plan.picks = Set(ids(Array(plan.picks)))
            plan.extras = Set(ids(Array(plan.extras)))
            plan.removed = Set(ids(Array(plan.removed)))
            mix = plan
        }
        current = current.map { mapping[$0] ?? $0 }
        recentWave = recentWave.map { mapping[$0] ?? $0 }
        reconcile(available)
    }
}
