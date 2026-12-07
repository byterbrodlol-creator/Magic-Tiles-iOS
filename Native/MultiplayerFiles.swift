import Foundation
import CryptoKit
import AVFoundation
import ImageIO

enum MPMode: String, Codable, CaseIterable, Identifiable {
    case score = "Score Battle", accuracy = "Accuracy Battle", survival = "Survival", ensemble = "Ensemble"
    var id: String { rawValue }
}

struct MPPart: Codable, Equatable {
    let sha: String
    let size: Int
    func valid(max: Int) -> Bool {
        size > 0 && size <= max && sha.utf8.count == 64 &&
        sha.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

struct MPRole: Codable, Equatable {
    let player:String
    let stems:[String]
    let count:Int
    let part:String?
    var title:String {
        let base=stems.map{$0.capitalized}.joined(separator:" + ")
        if let part { return base+" · Part "+part }
        return base
    }
}
struct MPRoleChart: Codable {
    let player:String
    let notes:[Note]
}
struct MPSong: Codable, Equatable {
    let id: String
    let title: String
    let artist: String
    let ext: String
    let duration: Double
    let count: Int
    let difficulty: String
    let engine: String
    let mode: MPMode
    let format: Int
    let audio: MPPart
    let map: MPPart
    let cover: MPPart?
    var roles:[MPRole]? = nil
    func noteCount(_ player:String)->Int {role(player)?.count ?? count}
    func role(_ player:String)->MPRole? {roles?.first(where:{$0.player==player})}
    static let extensions = ["mp3","wav","m4a","aac","aiff","caf","flac","mp4"]
    var valid: Bool {
        UUID(uuidString:id) != nil && Self.extensions.contains(ext) &&
        ((format == 1 && engine != "Phonon") || ([2,3].contains(format) && engine == "Phonon" && ChartEngine.previewEnabled)) &&
        ((mode == .ensemble && (format == 3 || format == 4) && validRoles) || (mode != .ensemble && format != 3 && format != 4 && roles == nil)) &&
        (1...1800).contains(duration) && (1...20000).contains(count) &&
        Difficulty(rawValue:difficulty) != nil && ChartEngine(rawValue:engine) != nil &&
        audio.valid(max:80*1024*1024) && map.valid(max:4*1024*1024) &&
        (cover?.valid(max:2*1024*1024) ?? true)
    }
    private var validRoles:Bool {
        guard let roles,(2...4).contains(roles.count),Set(roles.map(\.player)).count==roles.count,
              roles.allSatisfy({UUID(uuidString:$0.player) != nil && (1...20000).contains($0.count) && !$0.stems.isEmpty}),
              roles.map(\.count).max()==count else{return false}
        var owners=[String:[MPRole]]()
        for role in roles {
            for stem in role.stems {
                guard ["vocals","drums","bass","other"].contains(stem) else{return false}
                owners[stem,default:[]].append(role)
            }
        }
        for assigned in owners.values {
            if assigned.count==1 {
                if assigned[0].part != nil{return false}
                continue
            }
            guard format>=4,assigned.count<=4,assigned.allSatisfy({$0.stems.count==1}) else{return false}
            let parsed=assigned.compactMap{Self.splitPart($0.part)}
            guard parsed.count==assigned.count,let total=parsed.first?.total,total==assigned.count,
                  Set(parsed.map{$0.total}).count==1,Set(parsed.map{$0.index})==Set(1...total) else{return false}
        }
        return true
    }
    private static func splitPart(_ value:String?)->(index:Int,total:Int)? {
        guard let value else{return nil}
        let pieces=value.split(separator:"/",omittingEmptySubsequences:false)
        guard pieces.count==2,let index=Int(pieces[0]),let total=Int(pieces[1]),
              (1...4).contains(index),(2...4).contains(total),index<=total else{return nil}
        return (index,total)
    }
}

struct MPChart: Codable {
    let version: Int
    var generator: Int? = nil
    var phononRevision: Int? = nil
    let lyrics: String
    let bpm: Double?
    let notes: [Note]
    var roleCharts:[MPRoleChart]? = nil
    func notes(for player:String)->[Note]? {version>=3 ? roleCharts?.first(where:{$0.player==player})?.notes:notes}
}

struct MPMaterial {
    let song: MPSong
    let chart: MPChart
    let audio: URL
    let cover: URL?
}
enum MPFileError: LocalizedError {
    case invalid, tooLarge, corrupt, missing, instrumentUnavailable
    var errorDescription: String? {
        switch self {
        case .invalid: return "Unsupported audio or invalid tile map."
        case .tooLarge: return "File exceeds the multiplayer size limit."
        case .corrupt: return "File checksum failed. Retry the transfer."
        case .missing: return "Song file is unavailable."
        case .instrumentUnavailable: return "Ensemble cannot create enough distinct playable note streams for every player from this song."
        }
    }
}

actor MPFiles {
    static let chunkSize = 16 * 1024
    enum Kind: Int, CaseIterable {
        case map, cover, audio
        func part(_ song: MPSong) -> MPPart? {
            switch self { case .map:return song.map; case .cover:return song.cover; case .audio:return song.audio }
        }
    }
    struct Request: Codable {
        let kind: Int
        let first: Int
        let count: Int
    }
    struct Receipt {
        let bytes: Int
        let next: Request?
        let complete: Bool
    }
    private var root: URL?
    private var sources: [Kind:URL] = [:]
    private var files: [Kind:URL] = [:]
    private var received: [Kind:Int] = [:]
    private var retries = 0

    static func hex<D: Sequence>(_ bytes: D) -> String where D.Element == UInt8 {
        bytes.map { String(format:"%02x",$0) }.joined()
    }
    static func part(_ url: URL, max: Int) throws -> MPPart {
        let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        guard size > 0, size <= max else { throw MPFileError.tooLarge }
        let file = try FileHandle(forReadingFrom:url)
        defer { try? file.close() }
        var digest=SHA256(), seen=0
        while let block=try file.read(upToCount:256*1024), !block.isEmpty {
            seen += block.count
            if seen > size { throw MPFileError.corrupt }
            digest.update(data:block)
        }
        guard size == seen else { throw MPFileError.corrupt }
        return MPPart(sha:hex(digest.finalize()),size:size)
    }
    func reset() {
        if let root { try? FileManager.default.removeItem(at:root) }
        root=nil; sources=[:]; files=[:]; received=[:]; retries=0
    }
    private func folder() throws -> URL {
        if let root { return root }
        let base=FileManager.default.temporaryDirectory.appendingPathComponent("MagicTilesMultiplayer",isDirectory:true)
        try FileManager.default.createDirectory(at:base,withIntermediateDirectories:true)
        for url in (try? FileManager.default.contentsOfDirectory(at:base,includingPropertiesForKeys:[.contentModificationDateKey])) ?? [] {
            if let date=try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate,
               date.timeIntervalSinceNow < -86400 { try? FileManager.default.removeItem(at:url) }
        }
        let dir=base.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        root=dir
        return dir
    }
    func host(track: SavedTrack, audio: URL, artwork: URL?, difficulty: Difficulty, engine: ChartEngine, mode: MPMode,
              selectedNotes: [Note]?, players:[String]=[]) throws -> MPMaterial {
        reset()
        let ext=audio.pathExtension.lowercased()
        guard MPSong.extensions.contains(ext) else { throw MPFileError.invalid }
        let media=try Self.part(audio,max:80*1024*1024)
        let player=try AVAudioPlayer(contentsOf:audio)
        var roles:[MPRole]?=nil
        var roleCharts:[MPRoleChart]?=nil
        let analysis:MusicAnalysis
        if mode == .ensemble {
            #if canImport(CPhonon)
            guard #available(iOS 17.0,macOS 14.0,*),engine == .phonon,(2...4).contains(players.count),
                  Set(players).count==players.count else{throw MPFileError.instrumentUnavailable}
            let parts=try PhononV3.instruments(audio,fingerprint:media.sha,token:PhononCancellation())
            let plan=try Self.ensemble(parts:parts,players:players.sorted(),difficulty:difficulty,duration:player.duration,seed:UInt64(media.sha.prefix(16),radix:16) ?? 0)
            roles=plan.0;roleCharts=plan.1
            analysis=MusicAnalysis(events:[],bpm:track.bpm)
            #else
            throw MPFileError.instrumentUnavailable
            #endif
        }else{
        #if canImport(CPhonon)
        if selectedNotes==nil && engine == .phonon {
            analysis=try PhononV3.prepare(audio,fingerprint:media.sha,token:PhononCancellation(),progress:{_,_ in})
        }else{
            analysis=try selectedNotes==nil ? Game.analyze(audio,progress:{_ in}):MusicAnalysis(events:[],bpm:track.bpm)
        }
        #else
        analysis=try selectedNotes==nil ? Game.analyze(audio,progress:{_ in}):MusicAnalysis(events:[],bpm:track.bpm)
        #endif
        }
        let notes=roleCharts?.first?.notes ?? selectedNotes ?? TileRules.chart(analysis,duration:player.duration,difficulty:difficulty,engine:engine)
        let format=mode == .ensemble ? 4:engine == .phonon ? 2:1
        let chart=MPChart(version:format,generator:format>=2 ? 1:nil,phononRevision:format >= 3 ? 3:format == 2 && selectedNotes == nil ? (analysis.phonon?.mode == "Neural separation 3.0" ? 3:2):nil,lyrics:track.displayLyrics,bpm:analysis.bpm,notes:notes,roleCharts:roleCharts)
        let dir=try folder()
        let map=dir.appendingPathComponent("chart.json")
        try JSONEncoder().encode(chart).write(to:map,options:.atomic)
        var coverURL: URL?, coverPart: MPPart?
        if let artwork {
            let item=try Self.part(artwork,max:2*1024*1024)
            let dest=dir.appendingPathComponent("cover.jpg")
            try FileManager.default.copyItem(at:artwork,to:dest)
            coverURL=dest; coverPart=item
        }
        let song=MPSong(id:UUID().uuidString,title:String(track.displayTitle.prefix(80)),artist:String(track.artist.prefix(80)),
                        ext:ext,duration:player.duration,count:roles?.map(\.count).max() ?? notes.count,difficulty:difficulty.rawValue,engine:engine.rawValue,
                        mode:mode,format:format,audio:media,map:try Self.part(map,max:4*1024*1024),cover:coverPart,roles:roles)
        sources=[.audio:audio,.map:map]
        sources[.cover]=coverURL
        files=sources
        return try material(song)
    }
    #if canImport(CPhonon)
    private static func ensemble(parts:InstrumentAnalysis,players:[String],difficulty:Difficulty,duration:Double,seed:UInt64)throws->([MPRole],[MPRoleChart]) {
        let active=StemKind.allCases.compactMap{stem -> (StemKind,[Note])? in
            let notes=parts.chart(for:[stem],difficulty:difficulty,seed:seed)
            guard !notes.isEmpty,ChartReport.inspect(notes,duration:duration,mode:difficulty,analysis:MusicAnalysis(events:[],bpm:nil)).valid else{return nil}
            return (stem,notes)
        }
        let inputs=active.map{EnsembleRolePlanner.StemChart(stem:$0.0.rawValue,notes:$0.1)}
        guard let assignments=EnsembleRolePlanner.assign(inputs,players:players) else{throw MPFileError.instrumentUnavailable}
        var roles=[MPRole](),charts=[MPRoleChart]()
        for (index,assignment) in assignments.enumerated() {
            let notes:[Note]
            if let split=assignment.notes {
                notes=split
            } else {
                let stems=Set(assignment.stems.compactMap{StemKind(rawValue:$0)})
                guard stems.count==assignment.stems.count,!stems.isEmpty else{throw MPFileError.instrumentUnavailable}
                notes=parts.chart(for:stems,difficulty:difficulty,seed:seed &+ UInt64(index))
            }
            guard !notes.isEmpty,notes.count<=20000,
                  ChartReport.inspect(notes,duration:duration,mode:difficulty,analysis:MusicAnalysis(events:[],bpm:nil)).valid else{
                throw MPFileError.instrumentUnavailable
            }
            roles.append(MPRole(player:assignment.player,stems:assignment.stems,count:notes.count,part:assignment.part))
            charts.append(MPRoleChart(player:assignment.player,notes:notes))
        }
        return (roles,charts)
    }
    #endif

    func useLocal(_ candidates: [URL], song: MPSong) -> Bool {
        for url in candidates {
            if let part=try? Self.part(url,max:80*1024*1024), part==song.audio {
                files[.audio]=url
                return true
            }
        }
        return false
    }
    func manual(_ url: URL, song: MPSong) throws {
        let granted=url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        guard try Self.part(url,max:80*1024*1024) == song.audio else { throw MPFileError.corrupt }
        let dest=try folder().appendingPathComponent("manual."+song.ext)
        if FileManager.default.fileExists(atPath:dest.path) { try FileManager.default.removeItem(at:dest) }
        try FileManager.default.copyItem(at:url,to:dest)
        files[.audio]=dest
    }
    private func metadata(_ chart: String, cover: String?, song: MPSong) throws {
        let dir=try folder()
        let parts: [(Kind,String?)] = [(.map,chart),(.cover,cover)]
        for (kind,text) in parts {
            guard let part=kind.part(song) else { continue }
            guard let text, let data=Data(base64Encoded:text),
                  data.count==part.size, Self.hex(SHA256.hash(data:data))==part.sha else { throw MPFileError.corrupt }
            let url=dir.appendingPathComponent(kind == .map ? "chart.json":"cover.jpg")
            try data.write(to:url,options:.atomic); files[kind]=url
        }
    }
    func exportMetadata() throws -> URL {
        guard let map=sources[.map] else { throw MPFileError.missing }
        let chart=try Data(contentsOf:map).base64EncodedString()
        let cover=try sources[.cover].map { try Data(contentsOf:$0).base64EncodedString() }
        let url=try folder().appendingPathComponent("Magic-Tiles-Match.json")
        try JSONEncoder().encode(MPManualBundle(chart:chart,cover:cover)).write(to:url,options:.atomic)
        return url
    }
    func importMetadata(_ url: URL,song: MPSong) throws {
        let granted=url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        guard (1...9*1024*1024).contains(size) else { throw MPFileError.tooLarge }
        let bundle=try JSONDecoder().decode(MPManualBundle.self,from:Data(contentsOf:url))
        try metadata(bundle.chart,cover:bundle.cover,song:song)
    }
    func next(_ song: MPSong) -> Request? {
        for kind in Kind.allCases {
            guard files[kind]==nil, let part=kind.part(song) else { continue }
            let first=received[kind,default:0]
            let count=(part.size+Self.chunkSize-1)/Self.chunkSize
            return Request(kind:kind.rawValue,first:first,count:min(8,count-first))
        }
        return nil
    }
    func packets(_ request: Request, song: MPSong) throws -> [Data] {
        guard let kind=Kind(rawValue:request.kind), let part=kind.part(song), let url=sources[kind],
              request.first>=0, request.first<(part.size+Self.chunkSize-1)/Self.chunkSize,
              (1...8).contains(request.count) else { throw MPFileError.invalid }
        let handle=try FileHandle(forReadingFrom:url)
        defer { try? handle.close() }
        let count=min(request.first+request.count,(part.size+Self.chunkSize-1)/Self.chunkSize)
        return try (request.first..<count).map { index in
            try handle.seek(toOffset:UInt64(index*Self.chunkSize))
            let length=min(Self.chunkSize,part.size-index*Self.chunkSize)
            guard let data=try handle.read(upToCount:length), data.count==length else { throw MPFileError.missing }
            var packet=Data([UInt8(kind.rawValue),0,0,0,UInt8((index>>24)&255),UInt8((index>>16)&255),UInt8((index>>8)&255),UInt8(index&255)])
            packet.append(contentsOf:SHA256.hash(data:data)); packet.append(data)
            return packet
        }
    }
    func receive(_ encoded: String, song: MPSong, windowEnd: Int) throws -> Receipt? {
        guard let packet=Data(base64Encoded:encoded), packet.count>40,
              let kind=Kind(rawValue:Int(packet[0])), let want=next(song), want.kind==kind.rawValue,
              let part=kind.part(song) else { return nil }
        let index=packet[4..<8].reduce(0){$0*256+Int($1)}
        guard index==want.first else { return nil }
        let block=packet.dropFirst(40)
        let expected=min(Self.chunkSize,part.size-index*Self.chunkSize)
        guard expected==block.count, SHA256.hash(data:block).elementsEqual(packet[8..<40]) else {
            retries+=1
            if retries>4 { throw MPFileError.corrupt }
            return Receipt(bytes:bytes(song),next:want,complete:false)
        }
        let dir=try folder()
        let url=dir.appendingPathComponent("part-\(kind.rawValue)")
        if index==0 { try Data().write(to:url,options:.atomic) }
        let handle=try FileHandle(forWritingTo:url)
        defer { try? handle.close() }
        try handle.seek(toOffset:UInt64(index*Self.chunkSize))
        try handle.write(contentsOf:block)
        received[kind]=index+1
        let complete=(index*Self.chunkSize+expected)==part.size
        if complete {
            guard try Self.part(url,max:part.size)==part else {
                received[kind]=0; retries+=1
                if retries>4 { throw MPFileError.corrupt }
                return Receipt(bytes:bytes(song),next:next(song),complete:false)
            }
            if kind == .audio {
                let audio=dir.appendingPathComponent("song."+song.ext)
                if FileManager.default.fileExists(atPath:audio.path) { try FileManager.default.removeItem(at:audio) }
                try FileManager.default.moveItem(at:url,to:audio)
                files[kind]=audio
            } else { files[kind]=url }
        }
        let following=next(song)
        return Receipt(bytes:bytes(song),next:complete || index+1>=windowEnd ? following:nil,complete:following==nil)
    }
    private func bytes(_ song: MPSong) -> Int {
        Kind.allCases.reduce(0) { total, kind in
            let size=kind.part(song)?.size ?? 0
            return total+(files[kind] == nil ? min(size,received[kind,default:0]*Self.chunkSize):size)
        }
    }
    func material(_ song: MPSong) throws -> MPMaterial {
        guard song.valid, let audio=files[.audio], let map=files[.map], song.cover == nil || files[.cover] != nil,
              let difficulty=Difficulty(rawValue:song.difficulty) else { throw MPFileError.invalid }
        let chart=try JSONDecoder().decode(MPChart.self,from:Data(contentsOf:map))
        func valid(_ notes:[Note],count:Int)->Bool{
            notes.count==count && notes.allSatisfy{$0.bends.count<=32 && $0.hold<=120} &&
            ChartReport.inspect(notes,duration:song.duration,mode:difficulty,analysis:MusicAnalysis(events:[],bpm:chart.bpm)).valid
        }
        guard chart.version==song.format, (song.format==1 || chart.generator==1), chart.lyrics.utf8.count<=512*1024,
              abs(try AVAudioPlayer(contentsOf:audio).duration-song.duration)<0.075 else { throw MPFileError.invalid }
        if song.mode == .ensemble {
            guard chart.phononRevision==3,let roles=song.roles,let charts=chart.roleCharts,
                  charts.count==roles.count,Set(charts.map(\.player))==Set(roles.map(\.player)),
                  roles.allSatisfy({role in charts.first(where:{$0.player==role.player}).map{valid($0.notes,count:role.count)} ?? false}),
                  let first=charts.first,valid(chart.notes,count:first.notes.count) else{throw MPFileError.invalid}
        }else{
            guard chart.roleCharts==nil,valid(chart.notes,count:song.count) else{throw MPFileError.invalid}
        }
        if let cover=files[.cover] {
            guard let image=CGImageSourceCreateWithURL(cover as CFURL,nil),
                  let info=CGImageSourceCopyPropertiesAtIndex(image,0,nil) as? [String:Any],
                  let width=info[kCGImagePropertyPixelWidth as String] as? Int,
                  let height=info[kCGImagePropertyPixelHeight as String] as? Int,
                  (1...4096).contains(width), (1...4096).contains(height) else { throw MPFileError.invalid }
        }
        return MPMaterial(song:song,chart:chart,audio:audio,cover:files[.cover])
    }
}
