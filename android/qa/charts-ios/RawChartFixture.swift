import Foundation
import CryptoKit
import SwiftUI

@main struct RawChartFixture: App {
    var body: some Scene {
        WindowGroup {
            Text("Raw chart capture").task {
                await Task.detached(priority:.userInitiated) { RawChartRecorder.record() }.value
            }
        }
    }
}

private enum RawChartRecorder {
    static let baseline="e07a2c285e634eeea2bf9cfe3c03776a412dbaa0"
    struct Case:Encodable {
        let fixture:String, audioSha256:String, ingress="f32-core", engine:String, difficulty:String
        let revision="legacy-analysis2-rules-e07a2c2", actualBackend:String
        let notes:[Note]
    }
    struct Report:Encodable {
        let schema="magic-chart-capture/v1", platform="ios", referenceCommit=RawChartRecorder.baseline
        let os=ProcessInfo.processInfo.operatingSystemVersionString
        let scope="Raw Float32 Core; actual iOS Simulator production Classic/Adaptive only"
        let cases:[Case]
    }
    struct FileCase:Decodable {
        let name:String, raw_f32:String?, raw_sha256:String?, frames:Int, sample_rate:Int
    }
    struct Inputs:Decodable {let schema:Int,baseline:String;let cases:[FileCase]}

    static func record() {
        let docs=URL(fileURLWithPath:NSHomeDirectory()).appendingPathComponent("Documents",isDirectory:true)
        do {
            let folder=docs.appendingPathComponent("inputs",isDirectory:true)
            let inputs=try JSONDecoder().decode(Inputs.self,from:Data(contentsOf:folder.appendingPathComponent("inputs.json")))
            guard inputs.baseline==baseline,inputs.schema==1 else { throw CocoaError(.fileReadCorruptFile) }
            var cases:[Case]=[]
            for input in inputs.cases {
                guard let src=input.raw_f32,let expected=input.raw_sha256 else {continue}
                let bytes=try Data(contentsOf:folder.appendingPathComponent(src))
                let sha=SHA256.hash(data:bytes).map{String(format:"%02x",Int($0))}.joined()
                guard sha==expected,bytes.count==input.frames*4,input.sample_rate==22050 else{throw CocoaError(.fileReadCorruptFile)}
                let pcm=bytes.withUnsafeBytes { r in
                    (0..<input.frames).map {
                        Float(bitPattern:UInt32(littleEndian:r.loadUnaligned(fromByteOffset:$0*4,as:UInt32.self)))
                    }
                }
                let analysis=MusicAnalyzer.analyze(pcm,sampleRate:22050)
                for engine in [ChartEngine.classic,.adaptive] {
                    for d in Difficulty.allCases {
                        let map=TileRules.chart(analysis,duration:Double(pcm.count)/22050,difficulty:d,engine:engine)
                        cases.append(.init(fixture:input.name,audioSha256:sha,engine:engine.rawValue,difficulty:d.rawValue,
                                           actualBackend:"\(engine.rawValue) native",notes:map))
                    }
                }
            }
            guard cases.count==40 else{throw CocoaError(.fileReadCorruptFile)}
            let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys,.prettyPrinted]
            try encoder.encode(Report(cases:cases)).write(to:docs.appendingPathComponent("ios-raw-chart-capture.json"),options:.atomic)
        } catch {
            try? String(describing:error).write(to:docs.appendingPathComponent("chart-error"),atomically:true,encoding:.utf8)
        }
    }
}
