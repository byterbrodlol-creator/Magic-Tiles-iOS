import AVFoundation
import Foundation

@main struct PhononNativeTests {
    static func check(_ condition: @autoclosure ()->Bool,_ message: String) {
        if !condition(){fputs(message+"\n",stderr);exit(1)}
    }
    static func main() throws {
        check(ChartEngine.previewEnabled,"Phonon must be enabled in the release build")
        check(ChartEngine.selectable == [.classic,.adaptive,.phonon],"All three chart engines must remain selectable")
        let model=URL(fileURLWithPath:CommandLine.arguments[1])
        let fixtures=URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
        let tmp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:tmp,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:tmp)}
        let source=try Data(contentsOf:fixtures.appendingPathComponent("polyphonic.f32"))
        let samples=source.withUnsafeBytes{Array($0.bindMemory(to:Float.self))}
        let format=AVAudioFormat(standardFormatWithSampleRate:44100,channels:2)!
        let wav=tmp.appendingPathComponent("Stereo.wav")
        do {
            let writer=try AVAudioFile(forWriting:wav,settings:format.settings)
            let pcm=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(samples.count*2))!
            pcm.frameLength=pcm.frameCapacity
            for index in samples.indices {
                pcm.floatChannelData![0][2*index]=samples[index]
                pcm.floatChannelData![0][2*index+1]=samples[index]
                pcm.floatChannelData![1][2*index]=samples[index]*0.75
                pcm.floatChannelData![1][2*index+1]=samples[index]*0.75
            }
            try writer.write(from:pcm)
        }
        let noCache="native-smoke"
        let result=try PhononAudio.prepare(wav,fingerprint:noCache,token:PhononCancellation(),modelURL:model){_,_ in}
        let fallback=try PhononAudio.prepare(wav,fingerprint:noCache,token:PhononCancellation(),modelURL:nil){_,_ in}
        check(result.phonon?.mode=="Hybrid","Core ML inference did not complete")
        check(result.phonon?.events.contains(where:{$0.sources & 2 != 0})==true,"No real neural events")
        check(fallback.phonon?.mode=="DSP fallback","Fallback must be explicit")
        check(abs(Double(result.phonon?.duration ?? 0)/1_000_000-Double(samples.count)/22050)<0.012,"Resampling changed timeline")
        let current=PhononCancellation();current.cancel()
        do {
            _=try PhononAudio.prepare(wav,fingerprint:noCache,token:current,modelURL:model){_,_ in}
            check(false,"Cancellation was ignored")
        } catch is CancellationError {}
        do {
            _=try PhononAudio.prepare(tmp.appendingPathComponent("Missing.wav"),fingerprint:noCache,
                                      token:PhononCancellation(),modelURL:model){_,_ in}
            check(false,"Invalid audio was accepted")
        } catch {}
        let duration=Double(samples.count)/22050
        for mode in Difficulty.allCases {
            let chart=TileRules.chart(result,duration:duration,difficulty:mode,engine:.phonon)
            check(ChartReport.inspect(chart,duration:duration,mode:mode,analysis:result).valid,"Phonon output conflicts with iOS geometry")
        }
        let decoder=JSONDecoder()
        let old=try decoder.decode(EditableMap.self,from:Data("""
        {"version":1,"fingerprint":"example","mode":"Easy","duration":12.0,"notes":[]}
        """.utf8))
        check(old.engine==nil,"Legacy maps did not decode")
        print("Native Core ML delivered \(result.phonon?.events.filter{$0.sources & 2 != 0}.count ?? 0) fused neural events.")
        print("Adaptive and Phonon synthetic comparison (same original PCM)")
        for name in ["stable","changing","swing_and_triplets","polyphonic"] {
            let data=try Data(contentsOf:fixtures.appendingPathComponent(name+".f32"))
            let values=data.withUnsafeBytes{Array($0.bindMemory(to:Float.self))}
            let truth=try decoder.decode([Double].self,from:Data(contentsOf:fixtures.appendingPathComponent(name+".json")))
            let start=ProcessInfo.processInfo.systemUptime
            let adaptive=MusicAnalyzer.analyze(values,sampleRate:22050)
            let elapsed=ProcessInfo.processInfo.systemUptime-start
            let time=Double(values.count)/22050
            let map=TileRules.chart(adaptive,duration:time,difficulty:.expert,engine:.adaptive)
            let report=ChartReport.inspect(map,duration:time,mode:.expert,analysis:adaptive)
            var found=Set<Int>(),errors:[Double]=[]
            for expected in truth{
                if let match=adaptive.events.enumerated().filter({!found.contains($0.offset) && abs($0.element.time-expected)<=0.05})
                    .min(by:{abs($0.element.time-expected)<abs($1.element.time-expected)}){
                    found.insert(match.offset);errors.append(abs(match.element.time-expected)*1000)
                }
            }
            errors.sort()
            let f1=Double(found.count*2)/Double(max(1,truth.count+adaptive.events.count))
            print("Adaptive \(name) events=\(adaptive.events.count) f1=\(f1) medianMS=\(errors.isEmpty ? -1:errors[errors.count/2]) bpm=\(adaptive.bpm ?? 0) tiles=\(map.count) holds=\(report.holds) zigzags=\(report.zigzags) lanes=\(report.laneCounts) conflicts=\(report.issues.count) seconds=\(elapsed)")
        }
    }
}
