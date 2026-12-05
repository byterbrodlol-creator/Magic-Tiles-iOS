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
                if duration > 60 {
                    precondition(notes.contains { $0.hold > 0 })
                    precondition(notes.contains { $0.chord })
                }
                for time in [0.0,duration/2,duration] {
                    let visible = Set(TileRules.visible(notes,at:time).map(\.id))
                    for note in notes where TileRules.bottom(note,at:time) >= 0 && TileRules.top(note,at:time) <= 1 {
                        precondition(visible.contains(note.id))
                    }
                }
                var previousRow = [Note]()
                var row = [Note]()
                for i in notes.indices {
                    let n = notes[i]
                    precondition(n.id == i)
                    precondition(abs(TileRules.center(n,at:1)-TileRules.center(n,at:0)-TileRules.speed)<1e-8)
                    precondition(TileRules.contains(n,at:n.time,y:TileRules.hitY))
                    if n.slide != 0 {
                        precondition(n.hold > 0)
                        precondition((0..<4).contains(n.lane+n.slide))
                        let y = TileRules.top(n,at:n.time)+0.01
                        let x = TileRules.xCenter(n,at:n.time,y:y)
                        if y >= 0 { precondition(TileRules.contains(n,at:n.time,x:x,y:y)) }
                    }
                    if n.chord {
                        let partner = TileRules.partner(of:n,in:notes)
                        precondition(partner != nil)
                        precondition(partner!.hold == n.hold)
                        precondition(n.pathOffsets == partner!.pathOffsets)
                        for f in stride(from:0.0,through:1.0,by:0.05) {
                            let a = Double(n.lane)+TileRules.pathOffset(n,fraction:f)
                            let b = Double(partner!.lane)+TileRules.pathOffset(partner!,fraction:f)
                            precondition(abs(a-b)>=1)
                        }
                    }
                    if let last = row.last, n.time != last.time {
                        previousRow = row
                        row = []
                        precondition(n.time-last.time-last.hold+1e-8 >= TileRules.minimumGap)
                        precondition(TileRules.bottom(n,at:0) < TileRules.top(last,at:0))
                    }
                    precondition(!row.contains { $0.lane == n.lane })
                    precondition(!previousRow.contains { $0.lane == n.lane })
                    row.append(n)
                    precondition(row.count <= 2)
                }
            }
        }
        let raw = stride(from:0.0,to:120.0,by:0.5).enumerated().map { Note(id:$0.offset,time:$0.element,lane:0) }
        var previousCount = 0
        for mode in Difficulty.allCases {
            let notes = TileRules.chart(raw,duration:120,difficulty:mode)
            precondition(notes.count > previousCount)
            let short = notes.filter { $0.hold == 0 }.count
            precondition(Double(short)/Double(notes.count) >= 0.80)
            let doubleZig = notes.filter { $0.chord && $0.isSlide }.count
            precondition(Double(doubleZig)/Double(notes.count) <= 0.04)
            print("\(mode.rawValue): \(short)/\(notes.count) short, \(doubleZig) double-zigzag tiles")
            if mode != .easy {
                precondition(notes.contains { $0.bends.count > 2 && $0.chord })
            }
            precondition(notes.contains { $0.chord && $0.hold > 0 && TileRules.partner(of:$0,in:notes)?.hold == $0.hold })
            previousCount = notes.count
            for n in notes {
                precondition(n.scrollSpeed == mode.scrollSpeed)
                for f in stride(from:0.0,through:1.0,by:0.05) {
                    let x = Double(n.lane)+TileRules.pathOffset(n,fraction:f)
                    precondition(x >= 0 && x <= 3)
                }
                precondition(abs(TileRules.center(n,at:1)-TileRules.center(n,at:0)-mode.scrollSpeed)<1e-8)
                precondition(TileRules.contains(n,at:n.time,y:TileRules.hitY))
            }
            for (prev,next) in zip(notes,notes.dropFirst()) where next.time > prev.time {
                precondition(TileRules.bottom(next,at:0) < TileRules.top(prev,at:0))
            }
        }
        precondition(ShieldRules.remaining(2,elapsed:0.5) == 1.5)
        precondition(ShieldRules.remaining(0.1,elapsed:0.2) == 0)
        var clock = SmoothSongClock()
        clock.reset(audio:0,host:0)
        var previous = 0.0
        for frame in 1...1200 {
            let time = Double(frame)/120
            let measured = floor(time*60)/60
            let next = clock.advance(audio:measured,host:time)
            precondition(next >= previous && abs(next-time)<0.04)
            previous = next
        }
        precondition(RunTempo.medalProgress(lap:0,progress:1) == 0.5)
        precondition(RunTempo.medalProgress(lap:1,progress:0) == 0.5)
        precondition(RunTempo.medalProgress(lap:1,progress:1) == 1)
        precondition(RunTempo.medalProgress(lap:12,progress:0) == 1)
        precondition(RunTempo.rate(lap:0) == 1)
        precondition(RunTempo.rate(lap:1) == 1.25)
        precondition(RunTempo.rate(lap:2,progress:0.5) > RunTempo.rate(lap:2))
        precondition(RunTempo.rate(lap:3) >= RunTempo.rate(lap:2,progress:1))
        precondition(RunTempo.rate(lap:100) == 2)
        for i in 1...SlideCheckpoints.count {
            let at = SlideCheckpoints.position(i)
            precondition(SlideCheckpoints.passed(at-0.001) == i-1)
            precondition(SlideCheckpoints.passed(at) == i)
        }
        for rate in [1.25,1.5,2.0] {
            var fastClock = SmoothSongClock()
            fastClock.reset(audio:0,host:0)
            for frame in 1...1200 {
                let host = Double(frame)/120
                let time = host*rate
                let measured = floor(time*60)/60
                let next = fastClock.advance(audio:measured,host:host,rate:rate)
                precondition(abs(next-time)<0.04)
            }
        }
        let zig = Note(id:0,time:3,lane:0,hold:2,slide:1,bends:[0,1,0,1,0])
        precondition(TileRules.pathOffset(zig,fraction:0.25)==1)
        precondition(TileRules.pathOffset(zig,fraction:0.5)==0)
        precondition(SlideCheckpoints.passed(1,count:zig.arrowCount)==8)
        print("Chart spacing, zigzag bounds, paired paths, slide checkpoints and audio clock passed")
    }
}
