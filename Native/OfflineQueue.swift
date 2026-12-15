import Foundation

/// Value-only sequencing: no audio, UI, or persistence dependencies.
struct OfflineQueue {
    enum RepeatMode: Int, CaseIterable { case off, all, one }
    private(set) var order: [UUID] = []
    private(set) var upcoming: [UUID] = []
    private(set) var history: [UUID] = []
    private(set) var current: UUID?
    var shuffle = false
    var repeatMode: RepeatMode = .off

    static func unique(_ ids: [UUID]) -> [UUID] {
        var seen = Set<UUID>()
        return ids.filter { seen.insert($0).inserted }
    }

    mutating func reconcile(_ ids: [UUID]) {
        let valid = Set(ids)
        order = Self.unique(order.filter { valid.contains($0) } + ids)
        upcoming = upcoming.filter { valid.contains($0) }
        history = history.filter { valid.contains($0) }
        if let current = current, !valid.contains(current) { self.current = nil }
    }

    mutating func select(_ id: UUID, from source: [UUID]? = nil) {
        guard order.contains(id) else { return }
        if let source = source {
            let ids = Self.unique(source).filter { order.contains($0) }
            history = []
            let i = ids.firstIndex(of: id)
            upcoming = i.map { Array(ids.dropFirst($0 + 1)) + Array(ids.prefix($0)) } ?? []
        } else {
            if let old = current, old != id { history.append(old) }
            upcoming.removeAll { $0 == id }
        }
        current = id
    }

    var nextPreview: UUID? { upcoming.first ?? order.first(where: { $0 != current }) }
    var previousPreview: UUID? { history.last ?? current.flatMap { id in
        guard let i = order.firstIndex(of: id), order.count > 1 else { return nil }
        return order[(i + order.count - 1) % order.count]
    } }

    mutating func advance(automatic: Bool, randomIndex: (Int) -> Int = { Int.random(in: 0..<$0) }) -> UUID? {
        guard let old = current else { return nil }
        if automatic && repeatMode == .one { return old }
        if upcoming.isEmpty {
            guard !automatic || repeatMode == .all else { return nil }
            upcoming = order.filter { $0 != old }
            // Keep the advertised first item; randomize only the remaining cycle.
            if shuffle, upcoming.count > 2 {
                let first = upcoming.removeFirst()
                upcoming.shuffle()
                upcoming.insert(first, at: 0)
            }
            if upcoming.isEmpty { return repeatMode == .all ? old : nil }
        }
        let index = shuffle ? min(upcoming.count - 1, max(0, randomIndex(upcoming.count))) : 0
        let next = upcoming.remove(at: index)
        history.append(old)
        current = next
        return next
    }

    mutating func previous() -> UUID? {
        guard let old = current, let next = previousPreview else { return nil }
        if !history.isEmpty { history.removeLast() }
        upcoming.removeAll { $0 == old || $0 == next }
        upcoming.insert(old, at: 0)
        current = next
        return next
    }

    mutating func append(_ id: UUID) {
        guard order.contains(id), id != current, !upcoming.contains(id) else { return }
        upcoming.append(id)
    }
    mutating func playNext(_ id: UUID) {
        guard order.contains(id), id != current else { return }
        upcoming.removeAll { $0 == id }
        upcoming.insert(id, at: 0)
    }
    mutating func remove(_ id: UUID) { upcoming.removeAll { $0 == id } }
    mutating func shuffleUpcoming() {
        guard upcoming.count > 1 else { return }
        let old = upcoming
        upcoming.shuffle()
        if upcoming == old { upcoming.append(upcoming.removeFirst()) }
    }
    mutating func moveUpcoming(_ id: UUID, before target: UUID) {
        upcoming = Self.moving(upcoming, id: id, before: target)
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
