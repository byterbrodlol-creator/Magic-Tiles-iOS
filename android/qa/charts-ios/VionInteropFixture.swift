import SwiftUI
import Foundation
import UIKit
import CryptoKit

// Development-only entry point. Production chart readers, engine, file importer,
// signer, and map store are compiled unchanged from the exact 0.45.12 iOS checkout.
@main struct VionInteropFixture: App {
    @State private var complete = false
    var body: some Scene {
        WindowGroup {
            Text(complete ? "Chart fixture finished" : "Processing signed offline fixture")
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
    struct DocumentReceipt:Encodable {
        let filename:String, artifactFileSha256:String, audioSha256:String, author:String, mode:String
        let notes:[Note]
        let tempo:[VionTempoPoint]
        let lyrics:String
    }
    struct Report:Encodable {
        let schema="magic-chart-capture/v1", platform="ios", referenceCommit=ChartFixtureRecord.baseline
        let os:String
        let scope="Ordinary signed VION transport only; no generated chart parity results"
        let vionExport:DocumentReceipt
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
        let source=try inputs.cases.first(where:{$0.name=="polyphonic"}).unwrap()
        let audio=inputsURL.appendingPathComponent(source.file)
        let audioBytes=try Data(contentsOf:audio)
        try checked(digest(audioBytes)==source.sha256,"Wrong pinned audio bytes")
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
        let unavailable = imported.isEmpty ? ["Android-to-iOS VION: Android payload not supplied; not measured"] : []
        let result=Report(os:ProcessInfo.processInfo.operatingSystemVersionString,
                          vionExport:exportReceipt,androidImports:imported,unavailable:unavailable)
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys,.prettyPrinted]
        try encoder.encode(result).write(to:out.appendingPathComponent("ios-vion-capture.json"),options:.atomic)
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
        return .init(filename:file.lastPathComponent,artifactFileSha256:digest(try Data(contentsOf:file)),audioSha256:digest(bytes),author:author,mode:d.rawValue,
                     notes:chart.notes,tempo:chart.tempo ?? [],lyrics:result.manifest.lyrics)
    }
}

private extension Optional {
    func unwrap() throws -> Wrapped {
        guard let value=self else { throw CocoaError(.fileReadCorruptFile) }
        return value
    }
}
