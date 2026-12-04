import Foundation

@main struct TileRulesTests {
    static func main() {
        precondition(TileRules.scrollSpeed * TileRules.minimumGap > TileRules.tileHeight)
        for duration in [0.2, 1.0, 4.0, 60.0, 240.0, 1800.0] {
            for step in [0.02, 0.18, 0.32, 0.52, 2.0, 20.0] {
                let raw = stride(from: 0.0, to: duration, by: step).enumerated().map {
                    Note(id: $0.offset, time: $0.element, lane: 0)
                }
                let notes = TileRules.chart(raw, duration: duration)
                precondition(!notes.isEmpty)
                precondition(notes.first!.time <= 1.05)
                precondition(duration - notes.last!.time <= 1.0 + 1e-8)
                for i in notes.indices {
                    precondition((0..<4).contains(notes[i].lane))
                    precondition(notes[i].time <= duration)
                    if i > 0 {
                        let gap = notes[i].time - notes[i-1].time
                        precondition(gap + 1e-8 >= TileRules.minimumGap)
                        precondition(gap * TileRules.scrollSpeed > TileRules.tileHeight)
                        precondition(notes[i].lane != notes[i-1].lane)
                    }
                    if i > 1 { precondition(notes[i].lane != notes[i-2].lane) }
                }
            }
        }
        print("Tile spacing, lane diversity and full-song chart coverage passed")
    }
}
