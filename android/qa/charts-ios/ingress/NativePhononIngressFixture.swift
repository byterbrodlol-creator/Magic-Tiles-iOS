import CryptoKit
import CPhonon
import Foundation
import SwiftUI

// Instrumented copy of PhononAudio only sees this name when the fixture declares
// MAGIC_QA_PHONON_PCM_TAP. Successful production ph_push sees the original pointer,
// count, and call order. This bounded observer runs afterward and copies bits.
enum NativePhononPCMTap {
    struct Frame {
        var bytes=Data()
        var counts:[Int]=[]
        var rate:Double?
        var invalid=false
    }
    private static let lock=NSLock()
    private static var frame:Frame?

    static func begin() { lock.lock(); defer{lock.unlock()}; frame=Frame() }

    static func observe(_ samples: UnsafePointer<Float>, count:Int, rate:Double) {
        lock.lock(); defer{lock.unlock()}
        guard let current=frame, !current.invalid else { return }
        guard UInt32(littleEndian:1)==1, count>0, count<=8192, rate==Double(PH_SAMPLE_RATE),
              current.rate==nil || current.rate==rate,
              current.bytes.count+count*4<=40*Int(PH_SAMPLE_RATE)*4 else { frame?.invalid=true; return }
        let bytes=UnsafeRawPointer(samples).assumingMemoryBound(to:UInt8.self)
        frame?.bytes.append(bytes,count:count*4)
        frame?.counts.append(count)
        frame?.rate=rate
    }

    static func end() throws -> Frame {
        lock.lock(); defer{lock.unlock()}
        defer { frame=nil }
        guard let result=frame,!result.invalid, !result.bytes.isEmpty,let rate=result.rate,
              rate==Double(PH_SAMPLE_RATE),result.counts.reduce(0,+)*4==result.bytes.count else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return result
    }
}

@main struct NativePhononIngressFixture: App {
    var body: some Scene {
        WindowGroup {
            Text("Native offline Phonon ingress QA").task {
                await Task.detached(priority:.userInitiated){ NativePhononIngressRecorder.record() }.value
            }
        }
    }
}

private enum NativePhononIngressRecorder {
    static let baseline="e07a2c285e634eeea2bf9cfe3c03776a412dbaa0"
    struct Source:Decodable {
        let name:String, file:String, sha256:String, seed_hex:String
        let frames:Int, sample_rate:Int, channels:Int
    }
    struct Inputs:Decodable {let schema:Int,baseline:String;let cases:[Source]}
    struct MapReceipt:Encodable {let difficulty:String;let notes:[Note];let onsetUs:[Int64];let holdUs:[Int64]}
    struct Recording:Encodable {
        let fixture:String,sourceMime:String,audioSha256:String,seed:String
        let sourceRate:Int,sourceChannels:Int,sourceFrames:Int,fedRate:Int,fedFrames:Int
        let pcmFile:String,pcmSha256:String,chunkFrameCounts:[Int]
        let actualBackend:String,engineSeed:String
        let maps:[MapReceipt]
    }
    struct Report:Encodable {
        let schema="magic-phonon-ingress/v1",platform="ios"
        let referenceCommit=NativePhononIngressRecorder.baseline
        let os=ProcessInfo.processInfo.operatingSystemVersionString
        let abi:Int,analysisRevision:Int,generatorRevision:Int
        let scope="Actual decoder/AVAudioConverter stream accepted by native DSP; CoreML is intentionally not invoked or inferred."
        let endian="little",sampleFormat="Float32"
        let candidates:[Recording]
    }

    static func digest(_ d:Data)->String {SHA256.hash(data:d).map{String(format:"%02x",Int($0))}.joined()}

    static func record() {
        let docs=URL(fileURLWithPath:NSHomeDirectory()).appendingPathComponent("Documents",isDirectory:true)
        do {
            try run(docs)
            try "ok\n".write(to:docs.appendingPathComponent("ingress-ready"),atomically:true,encoding:.utf8)
        } catch {
            let why="\(String(reflecting:error))\n\(error.localizedDescription)\n"
            try? why.write(to:docs.appendingPathComponent("ingress-error"),atomically:true,encoding:.utf8)
        }
    }

    static func run(_ docs:URL) throws {
        let dir=docs.appendingPathComponent("inputs",isDirectory:true)
        let out=docs.appendingPathComponent("output",isDirectory:true)
        try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
        let inputs=try JSONDecoder().decode(Inputs.self,from:Data(contentsOf:dir.appendingPathComponent("inputs.json")))
        guard inputs.schema==1,inputs.baseline==baseline,ph_abi_version()==PH_ABI_VERSION else{throw CocoaError(.fileReadCorruptFile)}
        var captures=[Recording]()
        let supported=["polyphonic","polyphonic_stereo_44k"]
        for input in inputs.cases where supported.contains(input.name) {
            let url=dir.appendingPathComponent(input.file)
            let wav=try Data(contentsOf:url)
            guard digest(wav)==input.sha256,input.seed_hex==String(input.sha256.prefix(16)) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let token=PhononCancellation()
            NativePhononPCMTap.begin()
            let analysis=try PhononAudio.prepare(url,fingerprint:input.sha256,token:token,modelURL:nil,progress:{_,_ in})
            let pcm=try NativePhononPCMTap.end()
            guard let native=analysis.phonon,native.mode=="DSP fallback",
                  String(format:"%016llx",native.seed)==input.seed_hex,
                  pcm.bytes.count%4==0,pcm.rate==Double(PH_SAMPLE_RATE) else {throw CocoaError(.fileReadCorruptFile)}
            let path="\(input.name).native-mono.f32le"
            try pcm.bytes.write(to:out.appendingPathComponent(path),options:.atomic)
            let maps=Difficulty.allCases.map { d -> MapReceipt in
                let duration=Double(input.frames)/Double(input.sample_rate)
                let notes=TileRules.chart(analysis,duration:duration,difficulty:d,engine:.phonon)
                return .init(difficulty:d.rawValue,notes:notes,
                             onsetUs:notes.map{Int64(($0.time*1_000_000).rounded())},
                             holdUs:notes.map{Int64(($0.hold*1_000_000).rounded())})
            }
            captures.append(Recording(fixture:input.name,sourceMime:"audio/wav",audioSha256:input.sha256,
                seed:input.seed_hex,sourceRate:input.sample_rate,sourceChannels:input.channels,sourceFrames:input.frames,
                fedRate:Int(PH_SAMPLE_RATE),fedFrames:pcm.bytes.count/4,pcmFile:path,pcmSha256:digest(pcm.bytes),
                chunkFrameCounts:pcm.counts,actualBackend:native.mode,engineSeed:String(format:"%016llx",native.seed),maps:maps))
        }
        guard captures.map(\.fixture).sorted()==supported.sorted(),captures.allSatisfy({$0.maps.count==4}) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let report=Report(abi:Int(PH_ABI_VERSION),analysisRevision:Int(PH_ANALYSIS_VERSION),
                          generatorRevision:Int(PH_GENERATOR_VERSION),candidates:captures)
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys,.prettyPrinted]
        try encoder.encode(report).write(to:out.appendingPathComponent("ios-phonon-ingress.json"),options:.atomic)
    }
}
