import AVFoundation
import CryptoKit
import CPhonon
import Foundation
import SwiftUI

private struct OrthogonalFixtureDiagnostic: Error, CustomStringConvertible {
    let stage: String
    let condition: String
    var description: String { "orthogonal-ingress stage=\(stage) condition=\(condition)" }
}

enum NativeOrthogonalPCMTap {
    struct Format:Encodable {
        let rate:Double, channels:Int, commonFormatRaw:Int, interleaved:Bool, fileEncoding:String
        init(_ value:AVAudioFormat) {
            rate=value.sampleRate;channels=Int(value.channelCount);commonFormatRaw=Int(value.commonFormat.rawValue)
            interleaved=value.isInterleaved;fileEncoding=String(describing:value.commonFormat)
        }
    }
    final class Section {
        var left=Data(), right=Data(), mono=Data()
        var sourceChunks:[Int]=[], acceptedChunks:[Int]=[]
        var sourceFormat:Format?, acceptedFormat:Format?
        var converterQuality:Int?, converterPrimeMethod:Int?
        var drained=false, invalid=false
        var firstFailure:String?
        func fail(_ reason:String) {
            if firstFailure == nil { firstFailure=reason }
            invalid=true
        }
        var counts: String {
            "drained=\(drained) left=\(left.count/4) right=\(right.count/4) accepted=\(mono.count/4) sourceChunks=\(sourceChunks.count) acceptedChunks=\(acceptedChunks.count)"
        }
    }
    private static let lock=NSLock()
    private static var current:Section?
    private static let maxFrames=12*44100

    static func begin() { lock.lock(); defer{lock.unlock()}; current=Section() }

    static func formats(_ source:AVAudioFormat,_ target:AVAudioFormat,_ converter:AVAudioConverter) {
        lock.lock(); defer{lock.unlock()}
        guard let c=current else{return}
        guard c.sourceFormat==nil,c.acceptedFormat==nil,UInt32(littleEndian:1)==1,
              source.commonFormat == .pcmFormatFloat32,!source.isInterleaved,source.channelCount==2,
              source.sampleRate==44100 || source.sampleRate==22050,
              target.commonFormat == .pcmFormatFloat32,!target.isInterleaved,target.channelCount==1,
              target.sampleRate==Double(PH_SAMPLE_RATE),converter.primeMethod == .none else {
            c.fail("format invariant: repeated=\(c.sourceFormat != nil || c.acceptedFormat != nil) littleEndian=\(UInt32(littleEndian:1)==1) source=\(Format(source)) target=\(Format(target)) prime=\(converter.primeMethod.rawValue)")
            return
        }
        c.sourceFormat=Format(source);c.acceptedFormat=Format(target)
        c.converterQuality=converter.sampleRateConverterQuality
        c.converterPrimeMethod=Int(converter.primeMethod.rawValue)
    }

    static func decoded(_ buffer:AVAudioPCMBuffer) {
        lock.lock(); defer{lock.unlock()}
        guard let c=current,!c.invalid else{return}
        let n=Int(buffer.frameLength)
        if n==0 { return }
        guard !c.drained,c.sourceFormat != nil,buffer.format.channelCount==2,n<=8192,
              c.left.count+n*4<=maxFrames*4,let channel=buffer.floatChannelData else {
            c.fail("source read invariant: inputBlock=\(n) format=\(Format(buffer.format)) decoded=\(c.left.count/4) drained=\(c.drained) declaredFormatPresent=\(c.sourceFormat != nil) floatPointers=\(buffer.floatChannelData != nil)")
            return
        }
        let left=UnsafeRawPointer(channel[0]).assumingMemoryBound(to:UInt8.self)
        let right=UnsafeRawPointer(channel[1]).assumingMemoryBound(to:UInt8.self)
        c.left.append(left,count:n*4);c.right.append(right,count:n*4);c.sourceChunks.append(n)
    }

    static func accepted(_ samples: UnsafePointer<Float>, count:Int) {
        lock.lock(); defer{lock.unlock()}
        guard let c=current,!c.invalid else{return}
        guard !c.drained,c.acceptedFormat != nil,count>0,count<=8192,c.mono.count+count*4<=maxFrames*4 else {
            c.fail("accepted buffer invariant: block=\(count) accepted=\(c.mono.count/4) drained=\(c.drained) acceptedFormatPresent=\(c.acceptedFormat != nil)")
            return
        }
        c.mono.append(UnsafeRawPointer(samples).assumingMemoryBound(to:UInt8.self),count:count*4);c.acceptedChunks.append(count)
    }

    static func reachedEndOfStream() {
        lock.lock(); defer{lock.unlock()}
        guard let c=current else{return}
        if c.drained{c.fail("duplicate converter EOS observation")}
        c.drained=true
    }

    static func end() throws -> Section {
        lock.lock(); defer{lock.unlock()};defer{current=nil}
        guard let c=current else {
            throw OrthogonalFixtureDiagnostic(stage:"tap.finalize",condition:"missing observer section")
        }
        guard c.drained,!c.invalid,c.sourceFormat != nil,c.acceptedFormat != nil,
              c.left.count==c.right.count,c.left.count==c.sourceChunks.reduce(0,+)*4,!c.left.isEmpty,
              c.mono.count==c.acceptedChunks.reduce(0,+)*4,!c.mono.isEmpty else {
            throw OrthogonalFixtureDiagnostic(stage:"tap.finalize",condition:"\(c.firstFailure ?? "completion/shape invariant"); \(c.counts)")
        }
        return c
    }
}

@main struct NativeOrthogonalIngressFixture: App {
    var body: some Scene {
        WindowGroup {
            Text("Native offline orthogonal ingress QA").task {
                await Task.detached(priority:.userInitiated){ NativeOrthogonalIngressRecorder.record() }.value
            }
        }
    }
}

private enum NativeOrthogonalIngressRecorder {
    static let baseline="e07a2c285e634eeea2bf9cfe3c03776a412dbaa0"
    static let fixtures=["stereo_44100_train","stereo_44100_holdout","stereo_22050_channels"]
    struct Source:Decodable {
        let name:String, file:String, sha256:String, seed_hex:String, role:String, encoding:String
        let frames:Int, sample_rate:Int, channels:Int
    }
    struct Inputs:Decodable {let schema:Int,baseline:String;let cases:[Source]}
    struct Leaf:Encodable {let name:String,sha256:String;let frames:Int}
    struct Observation:Encodable {
        let fixture:String, role:String, audioSha256:String, seed:String
        let declaredFrames:Int, declaredRate:Int, declaredChannels:Int
        let sourceFormat:NativeOrthogonalPCMTap.Format,fedFormat:NativeOrthogonalPCMTap.Format
        let converterQuality:Int,converterPrimeMethod:Int
        let sourceChunkFrameCounts:[Int],acceptedChunkFrameCounts:[Int]
        let converterFullyDrained:Bool
        let sourceLeft:Leaf, sourceRight:Leaf, acceptedMono:Leaf
        let engineOutcome:String,nativeEngineError:String?
        let nativeEventCount:Int?
    }
    struct Report:Encodable {
        let schema="magic-phonon-orthogonal-native-ingress/v1",platform="ios"
        let referenceCommit=NativeOrthogonalIngressRecorder.baseline
        let os=ProcessInfo.processInfo.operatingSystemVersionString
        let abi:Int,analysisRevision:Int,generatorRevision:Int
        let scope="Ingress only; actual AVAudioFile and AVAudioConverter buffers. No chart parity, Hybrid, CoreML, or model output asserted."
        let endian="little",sampleFormat="Float32"
        let candidates:[Observation]
    }

    static func digest(_ d:Data)->String {SHA256.hash(data:d).map{String(format:"%02x",Int($0))}.joined()}

    static func record() {
        let docs=URL(fileURLWithPath:NSHomeDirectory()).appendingPathComponent("Documents",isDirectory:true)
        do {
            try run(docs)
            try "ok\n".write(to:docs.appendingPathComponent("ingress-ready"),atomically:true,encoding:.utf8)
        } catch {
            let detail=(error as? OrthogonalFixtureDiagnostic)?.description ?? String(reflecting:error)
            let why="\(detail)\n\(error.localizedDescription)\n"
            try? why.write(to:docs.appendingPathComponent("ingress-error"),atomically:true,encoding:.utf8)
        }
    }

    static func writeLeaf(_ bytes:Data,_ name:String,_ directory:URL)throws -> Leaf {
        guard bytes.count%4==0 else {
            throw OrthogonalFixtureDiagnostic(stage:"capture.leaf",condition:"\(name): byte count \(bytes.count) not divisible by 4")
        }
        try bytes.write(to:directory.appendingPathComponent(name),options:.atomic)
        return Leaf(name:name,sha256:digest(bytes),frames:bytes.count/4)
    }

    static func run(_ docs:URL) throws {
        let dir=docs.appendingPathComponent("inputs",isDirectory:true)
        let out=docs.appendingPathComponent("output",isDirectory:true)
        try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
        let progress=docs.appendingPathComponent("ingress-progress")
        func checkpoint(_ value:String) {
            try? (value+"\n").write(to:progress,atomically:true,encoding:.utf8)
        }
        checkpoint("manifest.load")
        let inputs=try JSONDecoder().decode(Inputs.self,from:Data(contentsOf:dir.appendingPathComponent("inputs.json")))
        guard inputs.schema==1,inputs.baseline==baseline,ph_abi_version()==PH_ABI_VERSION,
              inputs.cases.map(\.name).sorted()==fixtures.sorted() else {
            throw OrthogonalFixtureDiagnostic(stage:"manifest.validate",condition:"schema=\(inputs.schema) pinnedRef=\(inputs.baseline==baseline) ABI=\(ph_abi_version()) expected=\(PH_ABI_VERSION) names=\(inputs.cases.map(\.name))")
        }
        var captures=[Observation]()
        for input in inputs.cases {
            checkpoint("case=\(input.name) stage=manifest.fixture")
            guard input.file==input.name+".wav",input.channels==2,(1...12*44100).contains(input.frames),input.encoding=="s16le",
                  input.sample_rate==(input.name=="stereo_22050_channels" ? 22050:44100) else {
                throw OrthogonalFixtureDiagnostic(stage:"manifest.fixture",condition:"\(input.name) file=\(input.file) channels=\(input.channels) frames=\(input.frames) encoding=\(input.encoding) rate=\(input.sample_rate)")
            }
            let url=dir.appendingPathComponent(input.file)
            checkpoint("case=\(input.name) stage=input.load")
            let wav=try Data(contentsOf:url)
            let inputHash=digest(wav)
            guard inputHash==input.sha256,input.seed_hex==String(input.sha256.prefix(16)) else {
                throw OrthogonalFixtureDiagnostic(stage:"input.verify",condition:"\(input.name) expected=\(input.sha256) read=\(inputHash) seedPrefixMatch=\(input.seed_hex==String(input.sha256.prefix(16)))")
            }
            checkpoint("case=\(input.name) stage=analyzer.prepare")
            NativeOrthogonalPCMTap.begin()
            var analysis:MusicAnalysis?
            var analyzerStop:String?
            do {
                analysis=try PhononAudio.prepare(url,fingerprint:input.sha256,token:PhononCancellation(),modelURL:nil,progress:{_,_ in})
            } catch { analyzerStop="\(String(reflecting:error)): \(error.localizedDescription)" }
            checkpoint("case=\(input.name) stage=tap.finalize analyzer=\(analyzerStop ?? "completed")")
            let c=try NativeOrthogonalPCMTap.end()
            guard let source=c.sourceFormat,let fed=c.acceptedFormat,let quality=c.converterQuality,let prime=c.converterPrimeMethod,
                  source.rate==Double(input.sample_rate),c.left.count/4==input.frames else {
                throw OrthogonalFixtureDiagnostic(stage:"trace.verify",condition:"\(input.name) declaredRate=\(input.sample_rate) declaredFrames=\(input.frames) sourceRate=\(String(describing:c.sourceFormat?.rate)) \(c.counts) hasQuality=\(c.converterQuality != nil) hasPrime=\(c.converterPrimeMethod != nil)")
            }
            checkpoint("case=\(input.name) stage=capture.write accepted=\(c.mono.count/4)")
            let left=try writeLeaf(c.left,input.name+".source-left.f32le",out)
            let right=try writeLeaf(c.right,input.name+".source-right.f32le",out)
            let mono=try writeLeaf(c.mono,input.name+".accepted-mono.f32le",out)
            let outcome=analyzerStop==nil ? "ingress-drained; native DSP completed; chart not evaluated" :
                "ingress-drained; native DSP ended without successful chart analysis; no chart claim"
            captures.append(Observation(fixture:input.name,role:input.role,audioSha256:input.sha256,seed:input.seed_hex,
                declaredFrames:input.frames,declaredRate:input.sample_rate,declaredChannels:input.channels,
                sourceFormat:source,fedFormat:fed,converterQuality:quality,converterPrimeMethod:prime,
                sourceChunkFrameCounts:c.sourceChunks,acceptedChunkFrameCounts:c.acceptedChunks,converterFullyDrained:c.drained,
                sourceLeft:left,sourceRight:right,acceptedMono:mono,engineOutcome:outcome,nativeEngineError:analyzerStop,
                nativeEventCount:analysis?.phonon?.events.count))
        }
        checkpoint("stage=manifest.write cases=\(captures.count)")
        let report=Report(abi:Int(PH_ABI_VERSION),analysisRevision:Int(PH_ANALYSIS_VERSION),
                          generatorRevision:Int(PH_GENERATOR_VERSION),candidates:captures)
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys,.prettyPrinted]
        try encoder.encode(report).write(to:out.appendingPathComponent("ios-orthogonal-ingress.json"),options:.atomic)
    }
}
