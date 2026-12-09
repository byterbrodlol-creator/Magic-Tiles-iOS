#if canImport(CoreML) && canImport(AVFoundation) && canImport(CPhonon)
import AVFoundation
import Foundation

enum StemKind: String, Codable, CaseIterable {
    case vocals, drums, bass, other
}
struct InstrumentPart: Codable {
    let stem: StemKind
    let rms: Double
    let peak: Double
    let map: PhononEventMap?
}
struct InstrumentAnalysis: Codable {
    let revision: Int
    let modelRevision: String
    let duration: Double
    let parts: [InstrumentPart]
    var vocalColorAccents: [Double]? = nil
    var vocalColorLevels: [Double]? = nil

    // All notes use the original song timeline. Never concatenate stem audio.
    func chart(for kinds: Set<StemKind>, difficulty: Difficulty, seed: UInt64) -> [Note] {
        let maps=parts.filter { kinds.contains($0.stem) }.compactMap(\.map)
        guard !maps.isEmpty else { return [] }
        let maxTime=Int64((duration*1_000_000).rounded(.down))
        // A silent interval in only one stem must not suppress a different stem.
        let events=parts.filter { kinds.contains($0.stem) }.flatMap { part -> [PhononEvent] in
            guard let map=part.map else {return []}
            let tag: Int32 = part.stem == .vocals ? -2 : part.stem == .bass ? -3 : part.stem == .other ? -4 : -1
            return map.events.filter { part.stem != .drums || $0.kind != 5 }.map { $0.taggedPitchTrack(tag) }
        }.filter{$0.kind != 9 && $0.time < maxTime}
            .sorted { a,b in a.time != b.time ? a.time < b.time : a.importance > b.importance }
        let combined=PhononEventMap(duration:maxTime,events:events,mode:"Separated prototype",seed:seed)
        return PhononCharts.generate(combined,duration:duration,difficulty:difficulty)
    }
}

@available(iOS 17.0, macOS 14.0, *)
enum StemAnalysis {
    enum Failure: Error { case unsupportedLength, invalidStem, timeline, neuralFallback }
    // A conservative beta cap limits temporary disk use (~847 MB at 10 min).
    static let maxDuration=600.0

    static func prepare(_ url: URL, demucsURL: URL, basicPitchURL: URL,
                        token: PhononCancellation,
                        progress: (String, Double)->Void) throws -> InstrumentAnalysis {
        try token.check()
        let input=try AVAudioFile(forReading:url)
        let expected=Double(input.length)/input.processingFormat.sampleRate
        guard expected.isFinite,expected>0,expected<=maxDuration else {throw Failure.unsupportedLength}
        let temp=FileManager.default.temporaryDirectory.appendingPathComponent("Phonon3-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:true)
        if let space=try? temp.resourceValues(forKeys:[.volumeAvailableCapacityKey]).volumeAvailableCapacity,
           Double(space)<expected*44100*8*4+128_000_000 {
            try? FileManager.default.removeItem(at:temp);throw Failure.invalidStem
        }
        defer {try? FileManager.default.removeItem(at:temp)}
        let urls=StemKind.allCases.map{temp.appendingPathComponent($0.rawValue+".caf")}
        guard let format=AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:44100,channels:2,interleaved:false) else {
            throw Failure.invalidStem
        }
        var frames=0
        var energy=[Double](repeating:0,count:4)
        var peak=[Double](repeating:0,count:4)
        var vocalRMS=ColorRMSAccumulator(sampleRate:44100)
        do {
            // Close writers and release model before sequential Basic Pitch analyses.
            let writers=try urls.map{try AVAudioFile(forWriting:$0,settings:format.settings,commonFormat:.pcmFormatFloat32,interleaved:false)}
            let separator=try DemucsInference(compiledModel:demucsURL)
            try separator.separate(url,check:{try token.check()},progress:{progress("Separating instruments",$0*0.68)},emit:{ block in
                let n=block[0].count
                guard n>0,let pcm=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(n)),
                      let data=pcm.floatChannelData else {throw Failure.invalidStem}
                pcm.frameLength=AVAudioFrameCount(n)
                for s in 0..<4 {
                    for channel in 0..<2 {
                        let samples=block[s*2+channel]
                        samples.withUnsafeBufferPointer { ptr in
                            if let base=ptr.baseAddress {data[channel].update(from:base,count:n)}
                        }
                        for value in samples {
                            let d=Double(value)
                            energy[s]+=d*d;peak[s]=max(peak[s],abs(d))
                        }
                    }
                    try writers[s].write(from:pcm)
                }
                // Demucs output order matches StemKind: vocals are the first stereo pair.
                for i in 0..<n {
                    let l=Double(block[0][i]),r=Double(block[1][i])
                    vocalRMS.add(power:(l*l+r*r)*0.5)
                }
                frames+=n
            })
        }
        let duration=Double(frames)/44100
        guard frames>0,abs(duration-expected)<0.05 else {throw Failure.timeline}
        let levels=energy.map{sqrt($0/Double(frames*2))}
        let strongest=levels.max() ?? 0
        var parts=[InstrumentPart]()
        for (i,kind) in StemKind.allCases.enumerated() {
            try token.check()
            let map:PhononEventMap?
            if levels[i]<max(0.00005,strongest*0.005) && peak[i]<max(0.0005,(peak.max() ?? 0)*0.02) {
                map=nil
            } else {
                let analysis=try PhononAudio.prepare(urls[i],fingerprint:"uncached-stem",token:token,modelURL:basicPitchURL){_,value in
                    progress("Analyzing "+kind.rawValue,0.68+(Double(i)+value)*0.08)
                }
                guard let result=analysis.phonon,result.mode=="Hybrid" else {throw Failure.neuralFallback}
                guard abs(Double(result.duration)/1_000_000-duration)<0.05 else {throw Failure.timeline}
                map=result
            }
            parts.append(InstrumentPart(stem:kind,rms:levels[i],peak:peak[i],map:map))
            try FileManager.default.removeItem(at:urls[i])
        }
        progress("Instrument analysis complete",1)
        let vocalLevels=vocalRMS.finish()
        return InstrumentAnalysis(revision:3,modelRevision:"htdemucs-coreml-d6fe735f-fp16-7.8",duration:duration,parts:parts,vocalColorAccents:ColorLoudnessEnvelope(levels:vocalLevels).accents(vocal:true),vocalColorLevels:vocalLevels)
    }
}
#endif
