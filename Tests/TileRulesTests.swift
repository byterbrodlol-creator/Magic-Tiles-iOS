import Foundation
@main struct TileRulesTests {
    static func main() {
        precondition(TileRules.speed*TileRules.minimumGap > TileRules.tileHeight)
        for duration in [0.2,1.0,4.0,60.0,240.0,1800.0] {
            for step in [0.02,0.18,0.32,0.52,2.0,20.0] {
                let raw = stride(from:0.0,to:duration,by:step).enumerated().map { Note(id:$0.offset,time:$0.element,lane:0) }
                let notes = TileRules.chart(raw,duration:duration)
                precondition(!notes.isEmpty)
                precondition(duration-(notes.last!.time+notes.last!.hold) <= 0.85)
                if duration > 30 { precondition(notes.contains { $0.hold > 0 }) }
                for time in [0.0, duration/2, duration] {
                    let visible = Set(TileRules.visible(notes,at:time).map(\.id))
                    for note in notes where TileRules.bottom(note,at:time) >= 0 && TileRules.top(note,at:time) <= 1 {
                        precondition(visible.contains(note.id))
                    }
                }
                for i in notes.indices {
                    let n = notes[i]
                    precondition(abs(TileRules.center(n,at:1.0)-TileRules.center(n,at:0.0)-TileRules.speed)<1e-8)
                    precondition(TileRules.contains(n,at:n.time,y:TileRules.hitY))
                    precondition(!TileRules.contains(n,at:n.time,y:0.99))
                    precondition(TileRules.expired(n,at:n.time+n.hold+2))
                    if i > 0 {
                        let prev = notes[i-1]
                        precondition(n.time-prev.time-prev.hold+1e-8 >= TileRules.minimumGap)
                        precondition(TileRules.bottom(n,at:0) < TileRules.top(prev,at:0))
                        precondition(n.lane != prev.lane)
                    }
                    if i > 1 { precondition(n.lane != notes[i-2].lane) }
                }
            }
        }
        print("Constant velocity, full chart coverage, visible hitboxes, hold spacing and lane diversity passed")
    }
}
