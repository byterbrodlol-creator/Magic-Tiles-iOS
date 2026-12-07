import AVFoundation
import Foundation

@main struct StemNativeTests {
    static func main() throws {
        guard #available(macOS 14.0, *) else {fatalError("Requires macOS 14")}
        guard CommandLine.arguments.count==4 else {fatalError("demucs basicpitch fixture")}
        let model=URL(fileURLWithPath:CommandLine.arguments[1])
        let basic=URL(fileURLWithPath:CommandLine.arguments[2])
        let audio=URL(fileURLWithPath:CommandLine.arguments[3])
        let started=ProcessInfo.processInfo.systemUptime
        let result=try StemAnalysis.prepare(audio,demucsURL:model,basicPitchURL:basic,token:PhononCancellation()){stage,p in
            if p==1 {print(stage,p)}
        }
        precondition(result.parts.map(\.stem)==StemKind.allCases)
        precondition(abs(result.duration-9.8)<0.05)
        let active=result.parts.filter{$0.map != nil}
        precondition(active.count>=2,"Synthetic mixture must give at least two active stems")
        var count=0
        for part in active {
            let map=part.map!
            let notes=result.chart(for:[part.stem],difficulty:.normal,seed:42)
            precondition(notes.allSatisfy{$0.time>=0 && $0.time<result.duration})
            if !notes.isEmpty {
                precondition(ChartReport.inspect(notes,duration:result.duration,mode:.normal,analysis:MusicAnalysis(events:[],bpm:nil)).valid)
                count+=1
            }
            print("stem=\(part.stem.rawValue) rms=\(part.rms) events=\(map.events.count) notes=\(notes.count)")
        }
        precondition(count>=2,"At least two independent playable charts required")
        let all=result.chart(for:Set(StemKind.allCases),difficulty:.normal,seed:42)
        precondition(!all.isEmpty && ChartReport.inspect(all,duration:result.duration,mode:.normal,analysis:MusicAnalysis(events:[],bpm:nil)).valid)
        let cancelled=PhononCancellation()
        cancelled.cancel()
        do {
            _=try StemAnalysis.prepare(audio,demucsURL:model,basicPitchURL:basic,token:cancelled){_,_ in}
            fatalError("Cancellation ignored")
        } catch is CancellationError {}
        print("Native model to charts: \(active.count) active parts, \(count) playable, \(all.count) combined notes; \(ProcessInfo.processInfo.systemUptime-started)s")
    }
}
