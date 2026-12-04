import Foundation
@main struct TileRulesTests {
    static func main() {
        precondition(TileRules.rowPitch > TileRules.tileHeight)
        for duration in [0.2, 1.0, 4.0, 60.0, 240.0, 1800.0] {
            for step in [0.02, 0.18, 0.32, 0.52, 2.0, 20.0] {
                let raw = stride(from:0.0,to:duration,by:step).enumerated().map {
                    Note(id:$0.offset,time:$0.element,lane:0)
                }
                let notes = TileRules.chart(raw,duration:duration)
                precondition(!notes.isEmpty)
                precondition(duration-notes.last!.time <= 0.80)
                for i in notes.indices {
                    precondition(abs(TileRules.row(at:notes[i].time,notes:notes)-Double(i)) < 1e-7)
                    if i > 0 {
                        precondition(notes[i].time-notes[i-1].time+1e-8 >= TileRules.minimumGap)
                        precondition(notes[i].lane != notes[i-1].lane)
                        let y1 = TileRules.y(note:notes[i-1],row:Double(i),progress:0.5)
                        let y2 = TileRules.y(note:notes[i],row:Double(i),progress:0.5)
                        precondition(abs(y1-y2) > TileRules.tileHeight)
                    }
                    if i > 1 { precondition(notes[i].lane != notes[i-2].lane) }
                }
            }
        }
        print("Equal row spacing, audio alignment and lane diversity passed")
    }
}
