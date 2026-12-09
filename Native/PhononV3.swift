#if canImport(CPhonon)
import Foundation
import CPhonon

// The existing Phonon 2 analyzer remains the fallback and global rhythm reference.
enum PhononV3 {
    static let mode = "Neural separation 3.0"
    private static let lock = NSLock()
    private static let revision = "-demucs-d6fe735f-fp16-78-fusion2-color3"
    static func withSeparationLock<T>(token:PhononCancellation,_ work:() throws -> T) throws -> T {
        try token.check()
        while !lock.try(){try token.check();Thread.sleep(forTimeInterval:0.05)}
        defer {lock.unlock()}
        try token.check()
        return try work()
    }
    private struct Stored: Codable {
        let instruments: InstrumentAnalysis
        let mix: MusicAnalysis
    }
    static func prepare(_ url: URL, fingerprint: String, token: PhononCancellation,
                        chartDuration:Double?=nil,
                        onValidatedCharts:(([String:[Note]])->Void)?=nil,
                        progress: (PhononStage,Double)->Void) throws -> MusicAnalysis {
        try token.check()
        guard #available(iOS 17.0, macOS 14.0, *),
              let demucs=Bundle.main.url(forResource:"PhononDemucs",withExtension:"mlmodelc"),
              let basic=Bundle.main.url(forResource:"PhononBasicPitch",withExtension:"mlmodelc"),
              ProcessInfo.processInfo.physicalMemory >= 3_000_000_000 else {
            return try fallback(url,fingerprint:fingerprint,token:token,progress:progress)
        }
        while !lock.try(){try token.check();Thread.sleep(forTimeInterval:0.05)}
        defer {lock.unlock()}
        let cache=PhononDiskCache(fingerprint)
        if let stored:Stored=cache.read("instruments",revision),
           stored.mix.phonon?.mode==mode, let map=stored.mix.phonon,
           PhononAudio.valid(map), stored.instruments.revision==3 {
            progress(.cache,1);return stored.mix
        }
        let base=try PhononAudio.prepare(url,fingerprint:fingerprint,token:token,modelURL:basic){stage,p in
            progress(stage,p*0.16)
        }
        do {
            let parts=try StemAnalysis.prepare(url,demucsURL:demucs,basicPitchURL:basic,token:token){stage,p in
                progress(stage.hasPrefix("Separating") ? .separation:.instrument,0.16+p*0.78)
            }
            try token.check()
            guard let map=base.phonon,abs(Double(map.duration)/1_000_000-parts.duration)<0.05,
                  parts.parts.filter({$0.map != nil}).count>=2 else {
                return fallbackResult(base,progress:progress)
            }
            let merged=fuse(map,parts:parts)
            let pulse=merged.events.filter{$0.kind<=4}.map{
                MusicEvent(time:Double($0.time)/1_000_000,strength:Double($0.intensity),sustain:Double($0.duration)/1_000_000)
            }
            let result=MusicAnalysis(events:pulse,bpm:base.bpm,phonon:merged,vocalColorAccents:parts.vocalColorAccents ?? [],vocalColorLevels:parts.vocalColorLevels)
            guard PhononAudio.valid(merged) else {return fallbackResult(base,progress:progress)}
            let duration=chartDuration ?? min(parts.duration,Double(map.duration)/1_000_000)
            var validated:[String:[Note]]=[:]
            for difficulty in Difficulty.allCases {
                try token.check()
                let notes=PhononCharts.generate(merged,duration:duration,difficulty:difficulty)
                if !ChartReport.inspect(notes,duration:duration,mode:difficulty,analysis:result).valid {
                    return fallbackResult(base,progress:progress)
                }
                validated[difficulty.rawValue]=notes
            }
            try token.check()
            PhononAudio.storeValidatedCharts(validated,map:merged,fingerprint:fingerprint,duration:duration)
            cache.write(Stored(instruments:parts,mix:result),"instruments",revision)
            try token.check()
            onValidatedCharts?(validated)
            progress(.mapping,1);return result
        } catch is CancellationError {throw CancellationError()}
        catch {return fallbackResult(base,progress:progress)}
    }

    @available(iOS 17.0, macOS 14.0, *)
    static func instruments(_ url:URL,fingerprint:String,token:PhononCancellation)throws->InstrumentAnalysis {
        try withSeparationLock(token:token){
            let cache=PhononDiskCache(fingerprint)
            if let stored:Stored=cache.read("instruments",revision),stored.instruments.revision==3 {return stored.instruments}
            if let stored:InstrumentAnalysis=cache.read("parts",revision),stored.revision==3 {return stored}
            guard ProcessInfo.processInfo.physicalMemory>=3_000_000_000,
                  let model=Bundle.main.url(forResource:"PhononDemucs",withExtension:"mlmodelc"),
                  let basic=Bundle.main.url(forResource:"PhononBasicPitch",withExtension:"mlmodelc") else{throw MPFileError.instrumentUnavailable}
            let parts=try StemAnalysis.prepare(url,demucsURL:model,basicPitchURL:basic,token:token){_,_ in}
            cache.write(parts,"parts",revision)
            return parts
        }
    }

    private static func fallback(_ url:URL,fingerprint:String,token:PhononCancellation,
                                 progress:(PhononStage,Double)->Void)throws->MusicAnalysis {
        let base=try PhononAudio.prepare(url,fingerprint:fingerprint,token:token,progress:progress)
        return fallbackResult(base,progress:progress)
    }
    private static func fallbackResult(_ base:MusicAnalysis,progress:(PhononStage,Double)->Void)->MusicAnalysis {
        progress(.fallback,1)
        guard let map=base.phonon else{return base}
        return MusicAnalysis(events:base.events,bpm:base.bpm,phonon:PhononEventMap(duration:map.duration,events:map.events,
            mode:map.mode=="Hybrid" ? "2.0 hybrid fallback":"DSP fallback",seed:map.seed))
    }

    // Global timing, sections and rests come from the original mix. Corroborate
    // attacks against separated stems; retain exact acoustic timestamps.
    // Conservative first revision: do not inject unsupported extra attacks.
    static func fuse(_ base:PhononEventMap,parts:InstrumentAnalysis)->PhononEventMap {
        let sources=parts.parts.compactMap{part -> (StemKind,[PhononEvent])? in
            guard let map=part.map else{return nil}
            return (part.stem,map.events.filter{$0.kind<=4 && $0.confidence>=0.55})
        }
        var cursors=[Int](repeating:0,count:sources.count)
        var events=base.events.map { event -> PhononEvent in
            guard event.kind<=4 else{return event}
            var best:PhononEvent?
            var bestWeight:Float = 0
            var evidence=0
            for i in sources.indices {
                let (stem,notes)=sources[i]
                while cursors[i]<notes.count && notes[cursors[i]].time<event.time-35_000 {cursors[i]+=1}
                var j=cursors[i]
                var local:PhononEvent?
                var localWeight:Float=0
                while j<notes.count && notes[j].time<=event.time+35_000 {
                    let n=notes[j];j+=1
                    // Percussion is not evidence for a sustained pitched note.
                    if stem == .drums && event.kind != 1 && event.kind != 0 {continue}
                    let weight=n.confidence*n.importance*(1-Float(abs(n.time-event.time))/70_000)
                    if weight>localWeight {localWeight=weight;local=n}
                }
                if let n=local {
                    evidence+=1
                    if stem != .drums && n.pitch>=0 && n.sources & 2 != 0 && localWeight>bestWeight {
                        bestWeight=localWeight;best=n
                    }
                }
            }
            guard evidence>0 else{return event}
            let pitch=best?.pitch ?? event.pitch
            let sustain=best.map{min(base.duration-event.time,max(event.duration,$0.duration))} ?? event.duration
            let raw=PhEvent(time_us:event.time,duration_us:sustain,intensity:event.intensity,
                confidence:min(1,event.confidence+0.04*Float(evidence)),
                importance:min(1,event.importance+0.035*Float(evidence)),beat_phase:event.beatPhase,
                type:event.kind,pitch:pitch,band:event.band,section:event.section,motif:event.motif,
                sources:event.sources | (best?.sources ?? 0),voices:max(event.voices,best?.voices ?? 0))
            return PhononEvent(raw)
        }
        // Keep separated pitch contours as non-playable observations. Do not
        // interleave different instruments into a fictitious melodic contour.
        for part in parts.parts where part.stem != .drums {
            guard let map=part.map else {continue}
            let tag: Int32 = part.stem == .vocals ? -2 : part.stem == .bass ? -3 : -4
            events += map.events.filter { $0.kind==5 && $0.duration==0 && $0.voices==0 && $0.time<base.duration }
                .map { $0.taggedPitchTrack(tag) }
        }
        events.sort { a,b in
            if a.time != b.time {return a.time<b.time}
            if a.kind != b.kind {return a.kind<b.kind}
            if a.band != b.band {return a.band<b.band}
            return a.pitch<b.pitch
        }
        return PhononEventMap(duration:base.duration,events:events,mode:mode,seed:base.seed)
    }
}
#endif
