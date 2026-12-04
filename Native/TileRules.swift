import Foundation

struct Note: Identifiable {
    let id: Int
    let time: Double
    let lane: Int
}

enum TileRules {
    static let tileHeight = 0.235
    static let rowPitch = 0.245
    static let minimumGap = 0.23

    static func hitY(_ progress: Double) -> Double {
        // The reference moves the luminous timing line upward as the round progresses.
        0.70 - 0.31 * min(1, max(0, progress * 1.35))
    }

    static func chart(_ raw: [Note], duration: Double) -> [Note] {
        let end = duration - 0.08
        guard end.isFinite, end > 0 else { return [] }
        let candidates = raw.map(\.time).filter { $0.isFinite && $0 >= 0.20 && $0 <= end }.sorted()
        var times: [Double] = []
        var previous = 0.0
        for time in candidates {
            while time - previous > 0.83 {
                previous += 0.43
                times.append(previous)
            }
            if time - previous >= minimumGap {
                times.append(time)
                previous = time
            }
        }
        while end - previous > 0.70 {
            previous += 0.43
            times.append(previous)
        }
        if times.isEmpty { times.append(end * 0.5) }
        var result: [Note] = []
        for time in times {
            let recent = result.suffix(2).map(\.lane)
            let choices = (0..<4).filter { !recent.contains($0) }
            let lane = choices.randomElement() ?? 0
            result.append(Note(id: result.count, time: time, lane: lane))
        }
        return result
    }

    // Convert audio time into a continuously interpolated row coordinate.
    // Every adjacent tile has the exact same spatial separation, irrespective of tempo.
    static func row(at time: Double, notes: [Note]) -> Double {
        guard let first = notes.first, let last = notes.last else { return 0 }
        if notes.count == 1 { return (time - first.time) / 0.43 }
        if time <= first.time {
            return (time - first.time) / max(minimumGap, notes[1].time-first.time)
        }
        if time >= last.time {
            return Double(last.id) + (time-last.time)/max(minimumGap,last.time-notes[notes.count-2].time)
        }
        var lo = 0
        var hi = notes.count - 1
        while hi-lo > 1 {
            let mid = (lo+hi)/2
            if notes[mid].time <= time { lo = mid } else { hi = mid }
        }
        return Double(lo) + (time-notes[lo].time)/(notes[hi].time-notes[lo].time)
    }

    static func y(note: Note, row: Double, progress: Double) -> Double {
        hitY(progress) + (row - Double(note.id)) * rowPitch
    }
}
