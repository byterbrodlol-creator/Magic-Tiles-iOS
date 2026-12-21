import SwiftUI
import Foundation
import UIKit
import CryptoKit
import CPhonon

// Development-only entry point. Production chart readers, engine, file importer,
// signer, and map store are compiled unchanged from the exact 0.45.12 iOS checkout.
@main struct NativeChartFixture: App {
    @State private var complete = false
    var body: some Scene {
        WindowGroup {
            Text(complete ? "Chart fixture finished" : "Recording native chart fixtures")
                .task {
                    guard !complete else { return }
                    await Task.detached(priority: .userInitiated) { ChartFixtureRecord.execute() }.value
                    complete = true
                }
        }
    }
}

private enum ChartFixtureRecord {
    static let baseline="e07a2c285e634eeea2bf9cfe3c03776a412dbaa0"
    struct Input:Decodable {
        let name:String, file:String, sha256:String, seed_hex:String
        let frames:Int, sample_rate:Int, channels:Int
        let raw_f32:String?, raw_sha256:String?
        var seconds:Double { Double(frames)/Double(sample_rate) }
    }
    struct Inputs:Decodable {let schema:Int, baseline:String;let cases:[Input]}
    struct Case:Encodable {
        let fixture:String, audioSha256:String, ingress:String, engine:String, difficulty:String, revision:String
        let seed:String?
        let actualBackend:String
        let notes:[Note]
        let onsetUs:[Int64]?
        let holdUs:[Int64]?
    }
    struct DocumentReceipt:Encodable {
        let filename:String, audioSha256:String, author:String, mode:String
        let notes:[Note]
        let tempo:[VionTempoPoint]
        let lyrics:String
    }
    struct Report:Encodable {
        let schema="magic-chart-capture/v1", platform="ios", referenceCommit=ChartFixtureRecord.baseline
        let os:String, abi:Int, analysisRevision:Int, generatorRevision:Int
        let cases:[Case]
        let completedRequiredChartCapture:Bool
        let vionExport:DocumentReceipt?
        let androidImports:[DocumentReceipt]
        let unavailable:[String]
    }

    static func checked(_ condition:Bool,_ message:String) throws {
        if !condition { throw NSError(domain:"MagicTiles.ChartParity",code:1,userInfo:[NSLocalizedDescriptionKey:message]) }
    }

    static func digest(_ data:Data)->String {
        SHA256.hash(data:data).map{String(format:"%02x",Int($0))}.joined()
    }

    static func execute() {
        let documents=URL(fileURLWithPath:NSHomeDirectory()).appendingPathComponent("Documents",isDirectory:true)
        do {
            try run(documents)
            try "ok\n".write(to:documents.appendingPathComponent("chart-ready"),atomically:true,encoding:.utf8)
        } catch {
            try? String(describing:error).write(to:documents.appendingPathComponent("chart-error"),atomically:true,encoding:.utf8)
        }
    }

    static func run(_ documents:URL) throws {
        let inputsURL=documents.appendingPathComponent("inputs",isDirectory:true)
        let out=documents.appendingPathComponent("output",isDirectory:true)
        let imports=documents.appendingPathComponent("android-input",isDirectory:true)
        try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
        let raw=try Data(contentsOf:inputsURL.appendingPathComponent("inputs.json"))
        let inputs=try JSONDecoder().decode(Inputs.self,from:raw)
        try checked(inputs.schema==1 && inputs.baseline==baseline && inputs.cases.count==6,"Wrong reference input manifest")
        try checked(ph_abi_version()==PH_ABI_VERSION && PH_ABI_VERSION==2 && PH_ANALYSIS_VERSION==4 && PH_GENERATOR_VERSION==5,
                    "Unexpected pinned Phonon version")
        let basic=Bundle.main.url(forResource:"PhononBasicPitch",withExtension:"mlmodelc")
        let demucs=Bundle.main.url(forResource:"PhononDemucs",withExtension:"mlmodelc")
        try checked(basic != nil,"Pinned Basic Pitch bundle is missing")
        let prefix="phonon-abi2-analysis4-generator5-"
        let legacy="legacy-analysis2-rules-e07a2c2"
        var cases:[Case]=[]
        var unavailable:[String]=[]
        let token=PhononCancellation()

        // An ordinary signing/Keychain problem must not destroy independently
        // measured chart output. This checkpoint is always explicitly scoped.
        func checkpoint(requiredReady:Bool=false, vion:DocumentReceipt?=nil,
                        received:[DocumentReceipt]=[]) throws {
            let findings = unavailable + (vion == nil ? ["VION receipt not recorded; do not infer acceptance"] : [])
            let result=Report(os:ProcessInfo.processInfo.operatingSystemVersionString,abi:Int(PH_ABI_VERSION),
                              analysisRevision:Int(PH_ANALYSIS_VERSION),generatorRevision:Int(PH_GENERATOR_VERSION),
                              cases:cases,completedRequiredChartCapture:requiredReady,
                              vionExport:vion,androidImports:received,unavailable:findings)
            let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys,.prettyPrinted]
            try encoder.encode(result).write(to:out.appendingPathComponent("ios-chart-capture.json"),options:.atomic)
        }

        func capture(_ i:Input,_ source:String,_ engine:ChartEngine,_ name:String,_ rev:String,
                     _ sha:String,_ analysis:MusicAnalysis,_ duration:Double,_ requiredMode:String?=nil) throws {
            let phonon=engine == .phonon
            let map=analysis.phonon
            if phonon {
                let mode=map?.mode ?? "missing"
                try checked(mode==requiredMode,"\(i.name) \(name) executed unexpected backend \(mode)")
                try checked(map.map{String(format:"%016llx",$0.seed)}==i.seed_hex,"Fingerprint seed was not honored")
            }
            for difficulty in Difficulty.allCases {
                let notes=TileRules.chart(analysis,duration:duration,difficulty:difficulty,engine:engine)
                try checked(notes.allSatisfy{ $0.time.isFinite && $0.hold.isFinite && (0...3).contains($0.lane) },
                            "Non-finite or out-of-range note in \(i.name) \(name)")
                cases.append(.init(fixture:i.name,audioSha256:sha,ingress:source,engine:name,difficulty:difficulty.rawValue,
                                   revision:rev,seed:phonon ? i.seed_hex : nil,
                                   actualBackend:map?.mode ?? (engine == .classic ? "Classic native" : "Adaptive native"),
                                   notes:notes,
                                   onsetUs:phonon ? notes.map{Int64(($0.time*1_000_000).rounded())} : nil,
                                   holdUs:phonon ? notes.map{Int64(($0.hold*1_000_000).rounded())} : nil))
            }
        }

        for i in inputs.cases {
            let wav=inputsURL.appendingPathComponent(i.file)
            let bytes=try Data(contentsOf:wav)
            try checked(digest(bytes)==i.sha256 && i.seed_hex==String(i.sha256.prefix(16)),"Wrong WAV bytes: \(i.name)")
            let a=try ChartService.analyze(wav,token:token,progress:{_ in})
            for e in [ChartEngine.classic,.adaptive] {
                try capture(i,"wav-file",e,e.rawValue,legacy,i.sha256,a,i.seconds)
            }
            if let rawFile=i.raw_f32,let rawHash=i.raw_sha256 {
                let pcm=try Data(contentsOf:inputsURL.appendingPathComponent(rawFile))
                try checked(digest(pcm)==rawHash && pcm.count==i.frames*4,"Wrong raw PCM bytes: \(i.name)")
                let samples=pcm.withUnsafeBytes { bytes in
                    (0..<i.frames).map { j in
                        Float(bitPattern:UInt32(littleEndian:bytes.loadUnaligned(fromByteOffset:j*4,as:UInt32.self)))
                    }
                }
                let direct=MusicAnalyzer.analyze(samples,sampleRate:22050)
                for e in [ChartEngine.classic,.adaptive] {
                    try capture(i,"f32-core",e,e.rawValue,legacy,rawHash,direct,i.seconds)
                }
            }
            try checkpoint()
            let dsp=try PhononAudio.prepare(wav,fingerprint:i.sha256,token:token,modelURL:nil,progress:{_,_ in})
            try capture(i,"wav-file",.phonon,"Phonon DSP",prefix+"dsp",i.sha256,dsp,i.seconds,"DSP fallback")
            try checkpoint()
            let hybrid=try PhononAudio.prepare(wav,fingerprint:i.sha256,token:token,modelURL:basic,progress:{_,_ in})
            try capture(i,"wav-file",.phonon,"Phonon 2",prefix+"basic-pitch-fa5997af",i.sha256,hybrid,i.seconds,"Hybrid")
            try checkpoint()
            if demucs != nil && (i.name=="polyphonic" || i.name=="polyphonic_stereo_44k") {
                let separated=try PhononV3.prepare(wav,fingerprint:i.sha256,token:token,
                    chartDuration:i.seconds,progress:{_,_ in})
                if separated.phonon?.mode==PhononV3.mode {
                    try capture(i,"wav-file",.phonon,"Phonon 3",prefix+"demucs-d6fe735f-fp16-78-fusion2-color3",
                               i.sha256,separated,i.seconds,PhononV3.mode)
                } else {
                    unavailable.append("Phonon 3 \(i.name): \(separated.phonon?.mode ?? "missing"); no parity claim")
                }
            }
        }
        if demucs==nil { unavailable.append("Phonon 3: absent pinned model, not measured") }
        for name in ["Classic","Adaptive","Phonon DSP","Phonon 2"] {
            try checked(cases.contains{$0.engine==name && !$0.notes.isEmpty},"Entire fixture corpus mapped empty for \(name)")
        }

        try checkpoint(requiredReady:true)

        let source=try inputs.cases.first(where:{$0.name=="polyphonic"}).unwrap()
        let audio=inputsURL.appendingPathComponent(source.file)
        var track=SavedTrack(id:UUID(),title:"Synthetic chart interchange",filename:source.file,
                             fingerprint:source.sha256,duration:source.seconds)
        track.userArtist="Offline QA"
        // Canonical saved map intentionally includes one chord, one straight hold and one bent hold.
        let d=Difficulty.normal
        let speed=d.scrollSpeed
        let notes=[Note(id:0,time:0.6,lane:0,scrollSpeed:speed),
                   Note(id:1,time:1.55,lane:2,hold:0.69,scrollSpeed:speed),
                   Note(id:2,time:3.1,lane:1,hold:1.15,scrollSpeed:speed,bends:[0,1,0]),
                   Note(id:3,time:5,lane:0,chord:true,scrollSpeed:speed),
                   Note(id:4,time:5,lane:2,chord:true,scrollSpeed:speed)]
        let tempo=[VionTempoPoint(time:0,bpm:120),VionTempoPoint(time:6,bpm:145)]
        let custom=EditableMap(engine:ChartEngine.adaptive.rawValue,tempo:tempo,fingerprint:source.sha256,
                               mode:d.rawValue,duration:source.seconds,notes:notes)
        let lyrics="[00:00.60]Generated QA only\n[00:03.10]Вторая строка"
        let vion=try VionPackage.export(track:track,audioURL:audio,coverURL:nil,maps:[custom],
                                        lyrics:lyrics,lyricsEdited:true,theme:nil)
        let exportName="ios-export.vion"
        let exported=out.appendingPathComponent(exportName)
        try FileManager.default.copyItem(at:vion,to:exported)
        let exportReceipt=try install(exported,out:out)
        try checked(exportReceipt.audioSha256==source.sha256 && exportReceipt.lyrics==lyrics && exportReceipt.notes.count==notes.count,
                    "Export bytes or chart state lost")
        let androidFiles=(try? FileManager.default.contentsOfDirectory(at:imports,
            includingPropertiesForKeys:nil,options:.skipsHiddenFiles)) ?? []
        let imported=try androidFiles.filter{$0.pathExtension=="vion"}.sorted{$0.lastPathComponent<$1.lastPathComponent}
            .map{try install($0,out:out)}
        if imported.isEmpty {unavailable.append("Android-to-iOS VION: Android payload not supplied; not measured")}
        try checkpoint(requiredReady:true,vion:exportReceipt,received:imported)
    }

    static func install(_ file:URL,out:URL) throws -> DocumentReceipt {
        let result=try VionPackage.read(file)
        let author=try result.signerFingerprint.unwrap()
        let dest=out.appendingPathComponent("install-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:dest,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dest) }
        let installed=try result.install(in:dest)
        let bytes=try Data(contentsOf:dest.appendingPathComponent(installed.filename))
        try checked(digest(bytes)==result.manifest.fingerprint && installed.vionImported == true,"Installed VION bytes changed")
        var store=CustomMapStore(maps:[:],write:{_ in})
        store.importCharts(result.manifest.charts,fingerprint:installed.fingerprint)
        let received=try result.manifest.charts.first.unwrap()
        let d=try Difficulty(rawValue:received.mode).unwrap()
        let chart=try store.map(fingerprint:installed.fingerprint,mode:d,engine:.adaptive).unwrap()
        try checked(VionChartComparison.matches(chart,reference:received.notes,mode:d),"Installed VION note map changed")
        return .init(filename:file.lastPathComponent,audioSha256:digest(bytes),author:author,mode:d.rawValue,
                     notes:chart.notes,tempo:chart.tempo ?? [],lyrics:result.manifest.lyrics)
    }
}

private extension Optional {
    func unwrap() throws -> Wrapped {
        guard let value=self else { throw CocoaError(.fileReadCorruptFile) }
        return value
    }
}
