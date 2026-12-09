import Foundation
import AVFoundation
import CryptoKit
#if canImport(CPhonon)
import CPhonon
#endif

extension ChartService {
    static func recordKey(_ map:[Note],engine:ChartEngine,mode:Difficulty,custom:Bool=false,phononRevision:Int=2)->String{
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        let hash=(try? encoder.encode(map)).map{SHA256.hash(data:$0).map{String(format:"%02x",Int($0))}.joined()} ?? "unavailable"
        return RecordIdentity.key(engine,mode,hash:hash,custom:custom,phononRevision:phononRevision)
    }
    // Independent of chart engine and chart caches. Stream actual stereo PCM
    // once, off the main thread; never normalize quiet songs into loud ones.
    static func colorEnvelope(_ url:URL,fingerprint:String,token:PhononCancellation?=nil)throws->ColorLoudnessEnvelope {
        try token?.check()
        let root=try FileManager.default.url(for:.cachesDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        let folder=root.appendingPathComponent("BeatColor",isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let cache=folder.appendingPathComponent("rms-v1-"+fingerprint+".json")
        if let data=try? Data(contentsOf:cache),let values=try? JSONDecoder().decode([Double].self,from:data),
           !values.isEmpty,values.allSatisfy({$0.isFinite && $0>=0}) {return ColorLoudnessEnvelope(levels:values)}
        let file=try AVAudioFile(forReading:url,commonFormat:.pcmFormatFloat32,interleaved:false)
        let format=file.processingFormat
        guard format.sampleRate.isFinite,format.sampleRate>0,
              let buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:8192) else{throw CocoaError(.fileReadCorruptFile)}
        var rms=ColorRMSAccumulator(sampleRate:format.sampleRate)
        while file.framePosition<file.length {
            try token?.check()
            try file.read(into:buffer,frameCount:8192)
            let n=Int(buffer.frameLength),channels=Int(format.channelCount)
            guard n>0,channels>0,let data=buffer.floatChannelData else{break}
            for i in 0..<n {
                var power=0.0
                for c in 0..<channels {let v=Double(data[c][i]);power+=v*v}
                rms.add(power:power/Double(channels))
            }
        }
        try token?.check()
        let values=rms.finish()
        if let data=try? JSONEncoder().encode(values){try? data.write(to:cache,options:.atomic)}
        return ColorLoudnessEnvelope(levels:values)
    }
    static func cachedAnalysis(_ url: URL, fingerprint: String, token:PhononCancellation?=nil, progress: @escaping (Double)->Void) throws -> MusicAnalysis {
        try token?.check()
        let root = try FileManager.default.url(for:.cachesDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        let folder = root.appendingPathComponent("MusicAnalysis",isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let cache = folder.appendingPathComponent("v\(MusicAnalyzer.cacheVersion)-\(fingerprint).json")
        if let data = try? Data(contentsOf:cache), let analysis = try? JSONDecoder().decode(MusicAnalysis.self,from:data) {
            progress(1)
            return analysis
        }
        if let oldRoot=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first {
            let old=oldRoot.appendingPathComponent("MusicAnalysis").appendingPathComponent(cache.lastPathComponent)
            if let data=try? Data(contentsOf:old),let analysis=try? JSONDecoder().decode(MusicAnalysis.self,from:data) {
                do{try data.write(to:cache,options:.atomic);try? FileManager.default.removeItem(at:old)}catch{}
                progress(1);return analysis
            }
        }
        let analysis = try analyze(url,token:token,progress:progress)
        try token?.check()
        if let data = try? JSONEncoder().encode(analysis) { try? data.write(to:cache,options:.atomic) }
        return analysis
    }

    static func analyze(_ url: URL, token:PhononCancellation?=nil, progress: @escaping (Double)->Void) throws -> MusicAnalysis {
        try token?.check()
        let file = try AVAudioFile(forReading:url,commonFormat:.pcmFormatFloat32,interleaved:false)
        let format = file.processingFormat
        let divisor = max(1,Int((format.sampleRate/22050).rounded()))
        let sampleRate = format.sampleRate/Double(divisor)
        let capacity: AVAudioFrameCount = 8192
        guard let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:capacity) else { throw CocoaError(.fileReadCorruptFile) }
        // Decode and decimate one small chunk at a time; FFT keeps only
        // its active window and compact per-hop spectral features.
        var accumulator:Float=0
        var accumulated=0
        var previous = -1
        let expected=Int((file.length+Int64(divisor)-1)/Int64(divisor))
        return try MusicAnalyzer.analyzeStreaming(sampleCount:expected,sampleRate:sampleRate,nextChunk:{
            var chunk:[Float]=[]
            while chunk.isEmpty && file.framePosition<file.length {
                try token?.check()
                try file.read(into:buffer,frameCount:capacity)
                let count=Int(buffer.frameLength)
                guard count>0,let channels=buffer.floatChannelData else{break}
                let channelsCount=Int(format.channelCount)
                for i in 0..<count {
                    var value:Float=0
                    for c in 0..<channelsCount{value+=channels[c][i]}
                    accumulator+=value/Float(max(1,channelsCount));accumulated+=1
                    if accumulated==divisor{chunk.append(accumulator/Float(divisor));accumulator=0;accumulated=0}
                }
            }
            if file.framePosition>=file.length && accumulated>0 {
                chunk.append(accumulator/Float(accumulated));accumulator=0;accumulated=0
            }
            return chunk
        },checkCancellation:{try token?.check()}) {value in
            let percent=Int(value*100)
            if percent != previous {previous=percent;progress(value)}
        }
    }

    static func prepareMaps(chart:MusicAnalysis,cached:PreparedSong?,engine:ChartEngine,
                            fingerprint:String,duration:Double,validatedCharts:[String:[Note]],token:PhononCancellation,
                            onStage:(String)->Void,onProgress:(Int,Difficulty)->Void)throws->([String:[Note]],[ChartReport]) {
        var maps=cached?.maps ?? [:]
        var reports=cached?.reports ?? []
        if cached==nil {
            for (index,mode) in Difficulty.allCases.enumerated() {
                try token.check()
                let map:[Note]
                #if canImport(CPhonon)
                if let events=chart.phonon,engine == .phonon {
                    onStage(PhononStage.patterns.rawValue)
                    map=validatedCharts[mode.rawValue] ?? PhononAudio.chart(events,fingerprint:fingerprint,duration:duration,difficulty:mode)
                    onStage(PhononStage.validation.rawValue)
                }else{
                    map=TileRules.chart(chart,duration:duration,difficulty:mode,engine:engine)
                }
                #else
                map=TileRules.chart(chart,duration:duration,difficulty:mode,engine:engine)
                #endif
                try token.check()
                let report=ChartReport.inspect(map,duration:duration,mode:mode,analysis:chart)
                maps[mode.rawValue]=report.valid || engine != .phonon ? map:[]
                reports.append(report)
                onProgress(index,mode)
            }
        }
        return (maps,reports)
    }
    static func rebuildMaps(_ rawChart:MusicAnalysis,duration:Double,engine:ChartEngine)->([String:[Note]],[ChartReport]) {
        var maps:[String:[Note]]=[:]
        var reports:[ChartReport]=[]
        for mode in Difficulty.allCases {
            let map=TileRules.chart(rawChart,duration:duration,difficulty:mode,engine:engine)
            maps[mode.rawValue]=map
            reports.append(ChartReport.inspect(map,duration:duration,mode:mode,analysis:rawChart))
        }
        return (maps,reports)
    }
}
