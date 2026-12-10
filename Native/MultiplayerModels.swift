import Foundation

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
    var valid: Bool {valid(previewEnabled:ChartEngine.previewEnabled)}
    func valid(previewEnabled:Bool)->Bool {
        UUID(uuidString:id) != nil && Self.extensions.contains(ext) &&
        ((format == 1 && engine != "Phonon") || ([2,3,4].contains(format) && engine == "Phonon" && previewEnabled)) &&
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

struct MPStats: Codable, Equatable {
    var score = 0, combo = 0, perfect = 0, great = 0, cool = 0, miss = 0
    var progress = 0.0
    var state = "playing"
    var continues = 0
    var xpSeconds:Int? = nil
    func accuracy(_ count: Int) -> Double {
        Double(3*perfect+2*great+cool)/Double(max(1,3*max(count,perfect+great+cool+miss)))
    }
}
struct MPMember: Codable, Identifiable {
    let id: String
    let name: String
    let avatar: String
    let avatarJpeg: String?
    let maxChartFormat: Int?
    let ready: Bool
    let loaded: Bool
    let online: Bool
    var ping: Int
    let download: Double
    let rank: Int
    var stats: MPStats
}
struct MPRoom: Codable {
    let code: String
    let host: String
    let phase: String
    let round: Int
    let start: Double
    let relayAvailable:Bool?
    let song: MPSong?
    var members: [MPMember]
}
struct MPManualBundle: Codable {
    let chart: String
    let cover: String?
}
