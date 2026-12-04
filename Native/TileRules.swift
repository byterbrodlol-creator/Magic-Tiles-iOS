import Foundation

struct Note: Identifiable {
    let id: Int
    let time: Double
    let lane: Int
}

enum TileRules {
    static let tileHeight = 0.22
    static let scrollSpeed = 0.56
    static let minimumGap = 0.46
    static let hitY = 0.76

    // All notes share the same vertical grid. At minimum spacing,
    // the space between tile edges is 3.76% of the screen height.
    static func chart(_ raw: [Note], duration: Double) -> [Note] {
        let end = duration - 0.10
        guard end.isFinite, end > 0 else { return [] }
        let candidates = raw.map(\.time).filter { $0.isFinite && $0 >= 0.20 && $0 <= end }.sorted()
        var times: [Double] = []
        var previous = 0.0
        for time in candidates {
            while time - previous > 1.05 {
                previous += 0.55
                times.append(previous)
            }
            if time - previous >= minimumGap {
                times.append(time)
                previous = time
            }
        }
        while end - previous > 0.90 {
            previous += 0.55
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
}
