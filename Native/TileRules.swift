import Foundation

struct Note: Identifiable {
    let id: Int
    let time: Double
    let lane: Int
    var hold: Double = 0
}

enum TileRules {
    static let tileHeight = 0.225
    static let speed = 0.55
    static let minimumGap = 0.45
    static let hitY = 0.72

    static func center(_ note: Note, at time: Double) -> Double {
        hitY + (time-note.time)*speed
    }
    static func top(_ note: Note, at time: Double) -> Double {
        center(note, at:time)-tileHeight/2-note.hold*speed
    }
    static func bottom(_ note: Note, at time: Double) -> Double {
        center(note, at:time)+tileHeight/2
    }
    static func contains(_ note: Note, at time: Double, y: Double) -> Bool {
        y >= max(0,top(note,at:time)) && y <= min(1,bottom(note,at:time))
    }
    static func expired(_ note: Note, at time: Double) -> Bool {
        top(note,at:time) >= 1
    }
    static func visible(_ notes: [Note], at time: Double) -> ArraySlice<Note> {
        // Chart holds span at most two beats (1.3 s); allow a conservative 3s margin.
        let lower = time - 3.0
        let upper = time + 3.0
        func bound(_ value: Double) -> Int {
            var lo = 0, hi = notes.count
            while lo < hi {
                let mid = (lo+hi)/2
                if notes[mid].time < value { lo = mid+1 } else { hi = mid }
            }
            return lo
        }
        return notes[bound(lower)..<bound(upper)]
    }
    static func chart(_ raw: [Note], duration: Double) -> [Note] {
        guard duration.isFinite, duration > 0 else { return [] }
        // Constant scroll velocity. Quantize to a single beat grid for the
        // entire song, so the distance between rows never fluctuates.
        let sorted = raw.map(\.time).filter { $0.isFinite && $0 >= 0 && $0 < duration }.sorted()
        let intervals = zip(sorted.dropFirst(), sorted).map { $0.0-$0.1 }.filter { $0 >= 0.18 && $0 <= 1.0 }
        let median = intervals.sorted()
        var beat = median.isEmpty ? 0.50 : median[median.count/2]
        while beat < minimumGap { beat *= 2 }
        beat = min(0.65,max(minimumGap,beat))
        let end = max(0.01,duration-0.18)
        let first = min(0.35,end*0.5)
        var result: [Note] = []
        var time = first
        var slot = 0
        while time <= end {
            let recent = result.suffix(2).map(\.lane)
            let choices = (0..<4).filter { !recent.contains($0) }
            let lane = choices.randomElement() ?? 0
            let wantsHold = slot >= 4 && (slot % 9 == 4 || slot % 13 == 8)
            let slots = wantsHold && time+beat*2+0.9 < duration ? (slot%2 == 0 ? 2 : 3) : 1
            let hold = Double(slots-1)*beat
            if time+hold > end { break }
            result.append(Note(id:result.count,time:time,lane:lane,hold:hold))
            time += Double(slots)*beat
            slot += slots
        }
        return result
    }
}
