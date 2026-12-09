#if canImport(CPhonon)
import AVFoundation
import CoreML
import CPhonon
import Foundation

private enum PhononError: LocalizedError {
    case audio, core, prediction
    var errorDescription: String? {
        switch self {
        case .audio:return "Phonon could not decode this recording. The analysis limit is 45 minutes."
        case .core:return "Phonon could not complete its analysis."
        case .prediction:return "Basic Pitch returned an incompatible prediction."
        }
    }
}

enum PhononStage: String {
    case preparing="Preparing audio"
    case spectrum="Spectral analysis"
    case neural="Neural analysis"
    case separation="Separating instruments"
    case instrument="Analyzing instrument parts"
    case fallback="Using Phonon 2.0 fallback"
    case rhythm="Rhythm detection"
    case mapping="Musical event mapping"
    case patterns="Pattern generation"
    case validation="Final validation"
    case cache="Reading Phonon analysis cache"
}

private final class BasicPitchInference {
    static let sourceVersion="basic-pitch-fa5997af"
    private let model: MLModel
    private let input: MLMultiArray
    let window=Int(PH_MODEL_SAMPLES)
    let hop=Int(PH_MODEL_HOP)
    let trim=Int(PH_MODEL_TRIM)*256
    private var start: Int64
    private var pending: [Float]

    init(url:URL) throws {
        let config=MLModelConfiguration()
        config.computeUnits = .cpuOnly
        model=try MLModel(contentsOf:url,configuration:config)
        input=try MLMultiArray(shape:[1,NSNumber(value:Int(PH_MODEL_SAMPLES)),1],dataType:.float32)
        start = -Int64(trim)
        pending = [Float](repeating:0,count:trim)
    }

    func push(_ block: UnsafeBufferPointer<Float>, to core: OpaquePointer, token: PhononCancellation) throws {
        pending.append(contentsOf:block)
        while pending.count>=window {
            try token.check()
            try predict(to:core)
            pending.removeFirst(hop)
            start+=Int64(hop)
        }
    }

    func finish(_ core: OpaquePointer, token: PhononCancellation) throws{
        try token.check()
        if pending.count>trim{
            pending.append(contentsOf:repeatElement(0,count:window-pending.count))
            try predict(to:core)
        }
        pending.removeAll(keepingCapacity:false)
    }

    private func predict(to core: OpaquePointer) throws {
        try autoreleasepool {
            pending.withUnsafeBufferPointer { data in
                if let source=data.baseAddress{
                    input.dataPointer.assumingMemoryBound(to:Float.self).update(from:source,count:window)
                }
            }
            let provider=try MLDictionaryFeatureProvider(dictionary:["input_2":MLFeatureValue(multiArray:input)])
            let prediction=try model.prediction(from:provider)
            let onset=try tensor(prediction,"Identity_2")
            let sustain=try tensor(prediction,"Identity_1")
            let ok=onset.withUnsafeBufferPointer { a in
                sustain.withUnsafeBufferPointer { b in ph_add_prediction(core,start,a.baseAddress,b.baseAddress) }
            }
            guard ok==1 else { throw PhononError.prediction }
        }
    }

    private func tensor(_ result: MLFeatureProvider, _ name: String) throws -> [Float] {
        let rows=Int(PH_MODEL_FRAMES), columns=Int(PH_MODEL_PITCHES)
        guard let values=result.featureValue(for:name)?.multiArrayValue,
              values.shape.map(\.intValue).suffix(2).elementsEqual([rows,columns]) else {
            throw PhononError.prediction
        }
        let strides=values.strides.map(\.intValue), width=strides.last ?? 1
        let stride=strides[strides.count-2]
        guard stride>0,width>0,values.count==rows*columns else { throw PhononError.prediction }
        if values.dataType == .float32 {
            let buffer=values.dataPointer.assumingMemoryBound(to:Float.self)
            return (0..<(rows*columns)).map{buffer[($0/columns)*stride+($0%columns)*width]}
        }
        if values.dataType == .float16 {
            let buffer=values.dataPointer.assumingMemoryBound(to:Float16.self)
            return (0..<(rows*columns)).map{Float(buffer[($0/columns)*stride+($0%columns)*width])}
        }
        throw PhononError.prediction
    }
}

struct PhononDiskCache {
    let root: URL?
    let key: String
    let neuralKey: String
    let seed: UInt64
    init(_ fingerprint: String) {
        let valid=fingerprint.utf8.count==64 && fingerprint.utf8.allSatisfy{(48...57).contains($0) || (97...102).contains($0)}
        root=valid ? FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask).first?.appendingPathComponent("Phonon") : nil
        let source="sr\(PH_SAMPLE_RATE)-\(BasicPitchInference.sourceVersion)-\(fingerprint)"
        key="a\(PH_ANALYSIS_VERSION)-"+source
        neuralKey="a1-"+source
        seed=UInt64(fingerprint.prefix(16),radix:16) ?? 0
    }

    private func url(_ kind: String,_ suffix: String) -> URL? {
        root?.appendingPathComponent(kind,isDirectory:true).appendingPathComponent((kind=="neural" ? neuralKey:key)+suffix+".json")
    }
    func read<T:Decodable>(_ kind:String,_ suffix:String)->T?{
        guard let file=url(kind,suffix), let size=try? file.resourceValues(forKeys:[.fileSizeKey]).fileSize,
              size>0,size<=24*1024*1024,let data=try? Data(contentsOf:file),
              let value=try? JSONDecoder().decode(T.self,from:data) else{return nil}
        try? FileManager.default.setAttributes([.modificationDate:Date()],ofItemAtPath:file.path)
        return value
    }
    func write<T:Encodable>(_ object:T,_ kind:String,_ suffix:String,pruneAfter:Bool=true){
        guard let file=url(kind,suffix),let data=try? JSONEncoder().encode(object),data.count<=24*1024*1024 else{return}
        try? FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        try? data.write(to:file,options:.atomic)
        if pruneAfter{prune()}
    }
    func prune(){
        guard let root else{return}
        let keys:Set<URLResourceKey>=[.contentModificationDateKey,.fileSizeKey,.isRegularFileKey]
        guard let files=FileManager.default.enumerator(at:root,includingPropertiesForKeys:Array(keys),options:[.skipsHiddenFiles]) else{return}
        let entries=files.compactMap{ item -> (URL,Date,Int)? in
            guard let url=item as? URL,url.pathExtension=="json",let values=try? url.resourceValues(forKeys:keys),
                  values.isRegularFile==true,let size=values.fileSize else{return nil}
            return (url,values.contentModificationDate ?? .distantPast,size)
        }.sorted{$0.1>$1.1}
        var total=0
        for (index,entry) in entries.enumerated(){
            total+=entry.2
            if index>=96 || total>96*1024*1024{ try? FileManager.default.removeItem(at:entry.0) }
        }
    }
}

enum PhononAudio {
    private static let lock=NSLock()

    static func prepare(_ url: URL, fingerprint: String, token: PhononCancellation,
                        modelURL:URL?=Bundle.main.url(forResource:"PhononBasicPitch",withExtension:"mlmodelc"),
                        progress: (PhononStage,Double)->Void) throws -> MusicAnalysis {
        let cache=PhononDiskCache(fingerprint)
        try token.check()
        while !lock.try(){try token.check();Thread.sleep(forTimeInterval:0.045)}
        defer{lock.unlock()}
        let modelAvailable=modelURL != nil
        let suffix=modelAvailable ? "-hybrid":"-dsp"
        if let stored:MusicAnalysis=cache.read("events",suffix),let map=stored.phonon,
           valid(map),map.mode==(modelAvailable ? "Hybrid":"DSP fallback"){
            progress(.cache,1);return stored
        }
        guard ph_abi_version()==PH_ABI_VERSION,let core=ph_create() else{throw PhononError.core}
        defer{ph_destroy(core)}
        progress(.preparing,0)
        let file=try AVAudioFile(forReading:url,commonFormat:.pcmFormatFloat32,interleaved:false)
        let source=file.processingFormat
        let sampleRate=Double(PH_SAMPLE_RATE)
        guard file.length>0,source.sampleRate.isFinite,source.sampleRate>0,
              Double(file.length)/source.sampleRate<=45*60,
              let target=AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:sampleRate,channels:1,interleaved:false),
              let converter=AVAudioConverter(from:source,to:target),
              let input=AVAudioPCMBuffer(pcmFormat:source,frameCapacity:8192),
              let output=AVAudioPCMBuffer(pcmFormat:target,frameCapacity:8192) else{throw PhononError.audio}
        converter.sampleRateConverterQuality=AVAudioQuality.high.rawValue
        converter.primeMethod = .none
        let cachedNotes:[PhononEvent]?=modelAvailable ? cache.read("neural",""):nil
        var model=cachedNotes==nil ? modelURL.flatMap{try? BasicPitchInference(url:$0)}:nil
        var hybrid=model != nil
        var stage:PhononStage = .spectrum
        var lastBucket = -1
        var fed:Int64=0
        var inputError:Error?
        var drained=false
        var stalled=0
        while !drained{
            try token.check()
            var error:NSError?
            output.frameLength=0
            let result=converter.convert(to:output,error:&error){requested,status in
                guard file.framePosition<file.length,inputError==nil else{status.pointee = .endOfStream;return nil}
                do{
                    try file.read(into:input,frameCount:min(max(1,requested),input.frameCapacity))
                    status.pointee=input.frameLength>0 ? .haveData:.endOfStream
                    return input.frameLength>0 ? input:nil
                }catch{inputError=error;status.pointee = .endOfStream;return nil}
            }
            if let error{throw error}
            if let inputError{throw inputError}
            if result == .error{throw PhononError.audio}
            drained=result == .endOfStream
            if output.frameLength==0{stalled+=1}else{stalled=0}
            if stalled>8{throw PhononError.audio}
            let count=Int(output.frameLength)
            if let samples=output.floatChannelData?[0],count>0{
                guard ph_push(core,samples,Int32(count))==1 else{throw PhononError.core}
                fed+=Int64(count)
                let fraction=min(0.90,Double(file.framePosition)/Double(file.length)*0.90)
                let bucket=Int(fraction*100)
                let nextStage:PhononStage = model != nil && fed>=Int64(PH_MODEL_SAMPLES-PH_MODEL_TRIM*256) ? .neural:.spectrum
                if bucket != lastBucket || stage != nextStage{
                    lastBucket=bucket
                    stage=nextStage
                    progress(stage,fraction)
                }
                if let inference=model{
                    do{try inference.push(UnsafeBufferPointer(start:samples,count:count),to:core,token:token)}
                    catch is CancellationError{throw CancellationError()}
                    catch{model=nil;hybrid=false;ph_discard_predictions(core)}
                }
            }
        }
        if let cachedNotes {
            let native=cachedNotes.map(\.core)
            hybrid=native.withUnsafeBufferPointer{ph_load_predictions(core,$0.baseAddress,Int32($0.count))==1}
        }else if let model{
            do{try model.finish(core,token:token)}
            catch is CancellationError{throw CancellationError()}
            catch{hybrid=false;ph_discard_predictions(core)}
        }
        try token.check()
        progress(.rhythm,0.93)
        guard ph_finish(core)==1 else{throw PhononError.core}
        try token.check()
        progress(.mapping,0.98)
        let events=read(core,ph_copy_events)
        let time=Int64((Double(fed)*1_000_000/sampleRate).rounded())
        guard time>0,!events.isEmpty || fed<8192 else{throw PhononError.core}
        let mode=hybrid ? "Hybrid":"DSP fallback"
        let map=PhononEventMap(duration:time,events:events,mode:mode,seed:cache.seed)
        let bpm=ph_bpm(core)
        let pulse=events.filter{$0.kind<=4}.map{
            MusicEvent(time:Double($0.time)/1_000_000,strength:Double($0.intensity),sustain:Double($0.duration)/1_000_000)
        }
        let result=MusicAnalysis(events:pulse,bpm:bpm>0 ? bpm:nil,phonon:map)
        if hybrid && cachedNotes==nil{cache.write(read(core,ph_copy_predictions),"neural","")}
        if hybrid || !modelAvailable{cache.write(result,"events",suffix)}
        progress(.mapping,1)
        return result
    }

    private static func chartSuffix(_ map:PhononEventMap,duration:Double,difficulty:Difficulty)->String?{
        guard duration.isFinite,duration>0,duration<=2700 else{return nil}
        let time=min(map.duration,Int64((duration*1_000_000).rounded(.down)))
        guard time>0 else{return nil}
        return "-g\(PH_GENERATOR_VERSION)-\(map.seed)-\(map.mode)-\(difficulty.rawValue)-t\(time)"
    }
    static func chart(_ map:PhononEventMap, fingerprint:String, duration:Double, difficulty:Difficulty)->[Note]{
        guard let suffix=chartSuffix(map,duration:duration,difficulty:difficulty) else{return []}
        let cache=PhononDiskCache(fingerprint)
        if let cached:[Note]=cache.read("charts",suffix),!cached.isEmpty,
           ChartReport.inspect(cached,duration:duration,mode:difficulty,analysis:MusicAnalysis(events:[],bpm:nil)).valid {
            return cached
        }
        let notes=PhononCharts.generate(map,duration:duration,difficulty:difficulty)
        if !notes.isEmpty{cache.write(notes,"charts",suffix)}
        return notes
    }
    // Called only after all four generated maps passed the existing guard.
    static func storeValidatedCharts(_ charts:[String:[Note]],map:PhononEventMap,
                                     fingerprint:String,duration:Double){
        let cache=PhononDiskCache(fingerprint)
        for difficulty in Difficulty.allCases {
            guard let notes=charts[difficulty.rawValue],!notes.isEmpty,
                  let suffix=chartSuffix(map,duration:duration,difficulty:difficulty) else{continue}
            cache.write(notes,"charts",suffix,pruneAfter:false)
        }
        cache.prune()
    }

    static func valid(_ map: PhononEventMap) -> Bool{
        guard map.duration>0,map.duration<=2_700_000_000,map.events.count<=450_000 else{return false}
        var last:Int64 = -1
        for e in map.events{
            guard e.time>=0,e.time>=last,e.time<map.duration,e.duration>=0,e.duration<=map.duration-e.time,
                  (0...9).contains(e.kind),e.intensity.isFinite,e.confidence.isFinite,e.importance.isFinite,
                  e.beatPhase.isFinite else{return false}
            last=e.time
        }
        return true
    }

    private static func read(_ core: OpaquePointer,_ copy:(OpaquePointer?,UnsafeMutablePointer<PhEvent>?,Int32)->Int32)->[PhononEvent]{
        let count=copy(core,nil,0)
        guard count>0,count<=450_000 else{return []}
        var data=[PhEvent](repeating:PhEvent(),count:Int(count))
        _=data.withUnsafeMutableBufferPointer{copy(core,$0.baseAddress,count)}
        return data.map(PhononEvent.init)
    }
}
#endif
