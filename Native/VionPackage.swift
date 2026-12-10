import Foundation
import AVFoundation
import CryptoKit

// MARK: - Vion single-file interchange
// V1: payload + SHA-256. V2: payload + SEC1 public key + raw P-256
// signature + SHA-256. Signature covers the exact payload and public key.
// No decompression or untrusted filesystem paths.
enum VionError:LocalizedError {
    case invalid(String)
    var errorDescription:String? {switch self {case .invalid(let reason):return reason}}
}
struct VionManifest:Codable {
    var version=2
    var title:String
    var artist:String
    var fingerprint:String
    var duration:Double
    var bpm:Double?
    var audioExtension:String
    var audioBytes:Int
    var coverBytes:Int
    var lyrics:String
    var charts:[EditableMap]
    var theme:SavedGameTheme?
    var lyricsEdited:Bool?
}
struct VionPackage {
    let manifest:VionManifest
    let audio:Data
    let cover:Data?
    var signerFingerprint:String?=nil
    static let maxAudio=100*1024*1024, maxCover=8*1024*1024, maxManifest=24*1024*1024
    static let maxFile=maxAudio+maxCover+maxManifest+12+VionSignatureWire.publicKeyBytes+VionSignatureWire.signatureBytes+VionSignatureWire.checksumBytes
    static func hex<D:DataProtocol>(_ data:D)->String {
        SHA256.hash(data:data).map{String(format:"%02x",Int($0))}.joined()
    }
    static func boundedRead(_ url:URL,limit:Int)throws->Data {
        let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? -1
        guard size>=0,size<=limit else{throw VionError.invalid("File is too large.")}
        let bytes=try Data(contentsOf:url,options:.mappedIfSafe)
        guard bytes.count<=limit else{throw VionError.invalid("File is too large.")}
        return bytes
    }
    static func validMap(_ map:EditableMap,duration:Double,fingerprint:String)->Bool {
        guard map.version==1,map.fingerprint==fingerprint,
            map.duration.isFinite,abs(map.duration-duration)<0.1,
            let mode=Difficulty(rawValue:map.mode),
            (1...30000).contains(map.notes.count),
            map.provenance?.valid != false,
            VionTempoGrid.valid(map.tempo ?? [],duration:duration) else{return false}
        guard map.notes.allSatisfy({n in
            n.time.isFinite && n.hold.isFinite && n.time>=0 && n.hold>=0 &&
            n.time+n.hold<=duration+0.001 && (0...3).contains(n.lane) &&
            n.bends.count<=64 && n.pathOffsets.count>=2 &&
            n.pathOffsets.allSatisfy{$0.isFinite && (0...3).contains(Double(n.lane)+$0)}
        }) else{return false}
        return ChartReport.inspect(map.normalized(for:mode),duration:duration,mode:mode,
                                   analysis:MusicAnalysis(events:[],bpm:nil)).valid
    }
    func validate(checkAudio:Bool)throws {
        let m=manifest
        guard (m.version==1 || m.version==2),m.duration.isFinite,m.duration>0,m.duration<=86400,
            !m.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
            m.title.utf8.count<=1024,m.artist.utf8.count<=1024,m.lyrics.utf8.count<=1_000_000,
            m.bpm.map({$0.isFinite && $0>0 && $0<=1000}) ?? true,
            (1...10).contains(m.audioExtension.utf8.count),
            m.audioExtension.utf8.allSatisfy({(48...57).contains($0) || (97...122).contains($0)}),
            m.audioBytes==audio.count,(1...Self.maxAudio).contains(audio.count),
            m.coverBytes==(cover?.count ?? 0),m.coverBytes<=Self.maxCover,
            m.fingerprint==Self.hex(audio),m.theme?.valid != false,
            (1...4).contains(m.charts.count),
            Set(m.charts.map(\.mode)).count==m.charts.count,
            m.charts.allSatisfy({Self.validMap($0,duration:m.duration,fingerprint:m.fingerprint)})
        else{throw VionError.invalid("Invalid Vion metadata, chart or audio checksum.")}
        if checkAudio {
            let player=try AVAudioPlayer(data:audio)
            guard abs(player.duration-m.duration)<0.15 else{throw VionError.invalid("Audio duration does not match the chart.")}
        }
    }
    func encoded()throws->Data {
        try validate(checkAudio:false)
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        let header=try encoder.encode(manifest)
        guard header.count<=Self.maxManifest else{throw VionError.invalid("Manifest is too large.")}
        guard manifest.version==2 else{throw VionError.invalid("New exports must use signed Vion v2.")}
        var data=VionSignatureWire.signedMagic
        var length=UInt32(header.count).bigEndian
        withUnsafeBytes(of:&length){data.append(contentsOf:$0)}
        data.append(header);data.append(audio);if let cover=cover{data.append(cover)}
        return try VionDeviceSigner.sign(data)
    }
    static func read(_ url:URL)throws->Self {
        let data=try boundedRead(url,limit:maxFile)
        let envelope=try VionSignatureWire.verifyEnvelope(data)
        let end=envelope.payloadEnd
        let count=data[8..<12].reduce(0){($0<<8)|Int($1)}
        guard count>0,count<=maxManifest,count<=end-12 else{throw VionError.invalid("Invalid manifest size.")}
        let m=try JSONDecoder().decode(VionManifest.self,from:data.subdata(in:12..<(12+count)))
        guard m.version==(envelope.signerFingerprint == nil ? 1:2) else{throw VionError.invalid("Header and manifest version do not match.")}
        let audioStart=12+count
        guard (1...maxAudio).contains(m.audioBytes),(0...maxCover).contains(m.coverBytes),
            m.audioBytes<=end-audioStart,m.coverBytes==end-audioStart-m.audioBytes
        else{throw VionError.invalid("Invalid component sizes.")}
        let coverStart=audioStart+m.audioBytes
        let result=Self(manifest:m,audio:data.subdata(in:audioStart..<coverStart),
                        cover:m.coverBytes>0 ? data.subdata(in:coverStart..<end):nil,signerFingerprint:envelope.signerFingerprint)
        try result.validate(checkAudio:true)
        return result
    }
    static func export(track:SavedTrack,audioURL:URL,coverURL:URL?,maps:[EditableMap],
                       lyrics:String,lyricsEdited:Bool,theme:SavedGameTheme?)throws->URL {
        let audio=try boundedRead(audioURL,limit:maxAudio)
        let cover=try coverURL.map{try boundedRead($0,limit:maxCover)}
        let rawExt=audioURL.pathExtension.lowercased()
        let ext=rawExt.isEmpty ? "m4a":rawExt
        let valid=maps.filter{validMap($0,duration:track.duration,fingerprint:track.fingerprint)}
        guard valid.count==maps.count,!valid.isEmpty else{throw VionError.invalid("One or more charts are invalid. Fix them before exporting.")}
        let manifest=VionManifest(title:track.displayTitle,artist:track.artist,fingerprint:track.fingerprint,
            duration:track.duration,bpm:track.bpm,audioExtension:ext,audioBytes:audio.count,
            coverBytes:cover?.count ?? 0,lyrics:lyrics,charts:valid,theme:theme,lyricsEdited:lyricsEdited)
        let data=try Self(manifest:manifest,audio:audio,cover:cover).encoded()
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent("VionExports",isDirectory:true)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        // Keep recently shared files alive while another app is receiving them.
        for url in (try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:[.contentModificationDateKey])) ?? [] {
            if let date=(try? url.resourceValues(forKeys:[.contentModificationDateKey]))?.contentModificationDate,
               Date().timeIntervalSince(date)>86400 {try? FileManager.default.removeItem(at:url)}
        }
        let folder=directory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let name=String(track.displayTitle.unicodeScalars.map{CharacterSet.alphanumerics.contains($0) || $0==" " || $0=="-" ? String($0):"_"}.joined().prefix(80))
        let url=folder.appendingPathComponent(name.isEmpty ? "Track":name).appendingPathExtension("vion")
        try data.write(to:url,options:.atomic)
        return url
    }

    func install(in folder: URL) throws -> SavedTrack {
        let id = UUID()
        let filename = id.uuidString + "." + manifest.audioExtension
        let destination = folder.appendingPathComponent(filename)
        let artwork = folder.appendingPathComponent(id.uuidString + "-custom.jpg")
        do {
            try audio.write(to: destination, options: .atomic)
            if let cover {
                guard let jpeg = CoverCache.jpeg(cover) else { throw VionError.invalid("Invalid artwork") }
                try jpeg.write(to: artwork, options: .atomic)
            }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            try? FileManager.default.removeItem(at: artwork)
            throw error
        }

        var track = SavedTrack(id: id, title: manifest.title, filename: filename,
                               fingerprint: manifest.fingerprint, duration: manifest.duration)
        track.userTitle = manifest.title
        track.userArtist = manifest.artist
        track.userLyrics = manifest.lyrics
        track.vionLyricsEdited = manifest.lyricsEdited
        track.vionTheme = manifest.theme
        track.vionImported = true
        track.vionSignerFingerprint = signerFingerprint
        track.bpm = manifest.bpm
        track.customCover = cover != nil
        track.addedAt = Date()
        track.lastDifficulty = manifest.charts.first(where: { $0.mode == Difficulty.normal.rawValue })?.mode
            ?? manifest.charts.first?.mode
        return track
    }
}
