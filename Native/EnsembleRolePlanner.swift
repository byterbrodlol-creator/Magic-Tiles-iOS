import Foundation

enum EnsembleRolePlanner {
    struct StemChart {
        let stem: String
        let notes: [Note]
    }

    struct Assignment {
        let player: String
        let stems: [String]
        let part: String?
        let notes: [Note]?
    }

    private struct Shard {
        let stem: String
        var rows: [[Note]]
        var part: String?
        var count: Int { rows.reduce(0) { $0 + $1.count } }
        var firstTime: Double { rows.first?.first?.time ?? .greatestFiniteMagnitude }
    }

    private static let supportedStems: Set<String> = ["vocals", "drums", "bass", "other"]

    static func assign(_ charts: [StemChart], players: [String]) -> [Assignment]? {
        guard (2...4).contains(players.count),
              players.allSatisfy({ !$0.isEmpty }),
              Set(players).count == players.count,
              !charts.isEmpty, charts.count <= 4,
              Set(charts.map(\.stem)).count == charts.count,
              charts.allSatisfy({
                  supportedStems.contains($0.stem) && !$0.notes.isEmpty &&
                  $0.notes.count <= 20_000 && valid($0.notes)
              }) else {
            return nil
        }

        let ordered = charts.sorted {
            if $0.notes.count != $1.notes.count { return $0.notes.count > $1.notes.count }
            return $0.stem < $1.stem
        }

        // Keep complete instrument maps intact whenever enough active stems exist.
        if ordered.count >= players.count {
            var groups = Array(repeating: [StemChart](), count: players.count)
            var weights = Array(repeating: 0, count: players.count)
            for chart in ordered {
                let index = weights.indices.min {
                    weights[$0] == weights[$1] ? $0 < $1 : weights[$0] < weights[$1]
                }!
                groups[index].append(chart)
                weights[index] += chart.notes.count
            }
            return players.indices.map { index in
                Assignment(player: players[index], stems: groups[index].map(\.stem).sorted(),
                           part: nil, notes: nil)
            }
        }

        // If fewer stems are active than players, split the busiest maps into
        // disjoint note-row streams. Simultaneous chord rows always stay together.
        var shards = ordered.map { Shard(stem: $0.stem, rows: rows($0.notes), part: nil) }
        while shards.count < players.count {
            let splitIndex = shards.indices.filter { shards[$0].rows.count >= 2 }.sorted {
                if shards[$0].count != shards[$1].count { return shards[$0].count > shards[$1].count }
                if shards[$0].stem != shards[$1].stem { return shards[$0].stem < shards[$1].stem }
                return shards[$0].firstTime < shards[$1].firstTime
            }.first
            guard let splitIndex else { return nil }

            let source = shards[splitIndex]
            var first = [[Note]](), second = [[Note]]()
            for (index, row) in source.rows.enumerated() {
                if index.isMultiple(of: 2) { first.append(row) }
                else { second.append(row) }
            }
            guard !first.isEmpty, !second.isEmpty else { return nil }
            shards[splitIndex] = Shard(stem: source.stem, rows: first, part: nil)
            shards.insert(Shard(stem: source.stem, rows: second, part: nil), at: splitIndex + 1)
        }

        let byStem = Dictionary(grouping: shards.indices, by: { shards[$0].stem })
        for (_, indices) in byStem where indices.count > 1 {
            let sorted = indices.sorted {
                if shards[$0].firstTime != shards[$1].firstTime {
                    return shards[$0].firstTime < shards[$1].firstTime
                }
                return shards[$0].count > shards[$1].count
            }
            for (index, shardIndex) in sorted.enumerated() {
                shards[shardIndex].part = "\(index + 1)/\(sorted.count)"
            }
        }

        let assigned = shards.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            if $0.stem != $1.stem { return $0.stem < $1.stem }
            return $0.firstTime < $1.firstTime
        }
        return players.indices.map { index in
            let shard = assigned[index]
            let sortedNotes = shard.rows.flatMap { $0 }.sorted {
                $0.time != $1.time ? $0.time < $1.time : $0.lane < $1.lane
            }
            return Assignment(player: players[index], stems: [shard.stem], part: shard.part,
                              notes: reindexed(sortedNotes))
        }
    }

    private static func rows(_ notes: [Note]) -> [[Note]] {
        Dictionary(grouping: notes, by: { $0.time }).sorted { $0.key < $1.key }.map {
            $0.value.sorted { $0.lane < $1.lane }
        }
    }

    private static func reindexed(_ notes: [Note]) -> [Note] {
        notes.enumerated().map { index, note in
            Note(id: index, time: note.time, lane: note.lane, hold: note.hold, chord: note.chord,
                 slide: note.slide, scrollSpeed: note.scrollSpeed, bends: note.bends, height: note.height)
        }
    }

    private static func valid(_ notes: [Note]) -> Bool {
        notes.enumerated().allSatisfy { index, note in
            note.id == index && note.time.isFinite && note.time >= 0 &&
            note.lane >= 0 && note.lane <= 3 && note.hold.isFinite && note.hold >= 0 &&
            note.scrollSpeed.isFinite && note.scrollSpeed > 0 && note.height.isFinite && note.height > 0
        }
    }
}
