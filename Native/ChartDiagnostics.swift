import Foundation

struct ChartReport: Identifiable {
    let mode: String
    let notes: Int
    let taps: Int
    let holds: Int
    let diagonals: Int
    let zigzags: Int
    let pairs: Int
    let doubleHolds: Int
    let doubleZigzags: Int
    let laneCounts:[Int]
    let straightHolds:Int
    let holdRows:Int
    let straightHoldRows:Int
    let diagonalRows:Int
    let zigzagRows:Int
    let averageNPS: Double
    let peakNPS: Int
    let issues: [String]
    let warnings: [String]
    var id: String { mode }
    var valid: Bool { issues.isEmpty }
    static func inspect(_ chart: [Note], duration: Double, mode: Difficulty, analysis: MusicAnalysis) -> ChartReport {
        var issues = Set<String>(), warnings = Set<String>()
        if chart.isEmpty { issues.insert("No playable notes") }
        let rows = Dictionary(grouping:chart,by:{$0.time}).sorted{$0.key<$1.key}
        for (index,n) in chart.enumerated() {
            if n.id != index || !n.time.isFinite || n.time<0 || n.time+n.hold>duration+0.001 || n.hold<0 {
                issues.insert("Invalid note ID or timing")
            }
            if n.lane<0 || n.lane>3 || n.height != TileRules.tileHeight || n.scrollSpeed != mode.scrollSpeed {
                issues.insert("Invalid tile geometry")
            }
            if n.pathOffsets.count<2 || n.pathOffsets.contains(where:{ !$0.isFinite || Double(n.lane)+$0<0 || Double(n.lane)+$0>3 }) {
                issues.insert("Slide exits the board")
            }
            if n.isSlide && n.hold<=0 { issues.insert("Slide without a hold") }
            if index>0 && n.time<chart[index-1].time { issues.insert("Unsorted timestamps") }
            if n.isSlide && n.hold/Double(max(1,n.pathOffsets.count-1))<0.12 { warnings.insert("Very fast slide bends") }
        }
        for row in rows {
            let group = row.value
            if group.count==2 {
                let a = group[0], b = group[1]
                if abs(a.lane-b.lane) != 2 || !a.chord || !b.chord || a.hold != b.hold || a.pathOffsets != b.pathOffsets {
                    issues.insert("Illegal double pattern")
                }
            } else if group.count != 1 || group[0].chord { issues.insert("Invalid simultaneous row") }
        }
        for (a,b) in zip(rows,rows.dropFirst()) {
            if !Set(a.value.map{$0.lane}).isDisjoint(with:b.value.map{$0.lane}) { issues.insert("Repeated lane in adjacent rows") }
            if a.value.contains(where:{prev in b.value.contains(where:{next in TileRules.bottom(next,at:0)>=TileRules.top(prev,at:0)-1e-8})}) {
                issues.insert("Overlapping tile rows")
            }
            if a.value.count==2 && b.value.count==2 && (a.value[0].hold<=0 || b.value[0].hold<=0) { issues.insert("Consecutive short double rows") }
        }
        var left=0, peak=0
        for right in chart.indices {
            while left<right && chart[right].time-chart[left].time>=1 { left+=1 }
            peak=max(peak,right-left+1)
        }
        let holds=chart.filter{$0.hold>0}.count
        let diagonal=chart.filter{$0.isSlide && $0.pathOffsets.count==2}.count
        let zig=chart.filter{$0.isSlide && $0.pathOffsets.count>2}.count
        if analysis.bpm==nil { warnings.insert("Tempo uncertain — using detected attacks") }
        if holds==0 && analysis.events.contains(where:{$0.sustain>=0.48}) { warnings.insert("Sustained sounds detected but no playable holds fit") }
        let laneCounts=(0..<4).map{lane in chart.filter{$0.lane==lane}.count}
        return ChartReport(mode:mode.rawValue,notes:chart.count,taps:chart.count-holds,holds:holds,diagonals:diagonal,zigzags:zig,
            pairs:rows.filter{$0.value.count==2}.count,doubleHolds:rows.filter{$0.value.count==2 && $0.value[0].hold>0}.count,
            doubleZigzags:rows.filter{$0.value.count==2 && $0.value[0].pathOffsets.count>2}.count,
            laneCounts:laneCounts,straightHolds:holds-diagonal-zig,
            holdRows:rows.filter{$0.value[0].hold>0}.count,
            straightHoldRows:rows.filter{$0.value[0].hold>0 && !$0.value[0].isSlide}.count,
            diagonalRows:rows.filter{$0.value[0].isSlide && $0.value[0].pathOffsets.count==2}.count,
            zigzagRows:rows.filter{$0.value[0].isSlide && $0.value[0].pathOffsets.count>2}.count,
            averageNPS:Double(chart.count)/max(0.01,duration),peakNPS:peak,issues:issues.sorted(),warnings:warnings.sorted())
    }
}
enum TimingRules {
    static func correction(_ milliseconds: Double, rate: Double) -> Double {
        min(350,max(-250,milliseconds))/1000*max(0.01,rate)
    }
    static func offsetMilliseconds(clock: Double, noteTime: Double, rate: Double) -> Double {
        (clock-noteTime)/max(0.01,rate)*1000
    }
    static func eventClock(_ clock:Double, delay:Double, rate:Double)->Double {
        clock-min(0.05,max(0,delay))*max(0.01,rate)
    }
    static func points(clock:Double,noteTime:Double)->Int {
        let distance=abs(clock-noteTime)
        return distance<0.11 ? 3 : distance<0.26 ? 2 : 1
    }
    static func label(_ ms: Double) -> String {
        abs(ms)<45 ? "ON BEAT" : ms<0 ? "EARLY" : "LATE"
    }
    static func median(_ values: [Double]) -> Double? {
        let v=values.filter{$0.isFinite}.sorted()
        guard !v.isEmpty else { return nil }
        return (v[(v.count-1)/2]+v[v.count/2])/2
    }
}

enum HoldRules {
    static func fraction(elapsed:Double,required:Double)->Double {
        min(1,max(0,elapsed/max(0.01,required)))
    }
    static func qualifies(_ fraction:Double)->Bool { fraction >= 0.75 }
}
