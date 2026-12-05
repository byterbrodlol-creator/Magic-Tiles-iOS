import Foundation

struct PlayRecord: Codable, Identifiable {
    var id=UUID()
    var date=Date()
    var title: String
    var fingerprint: String
    var mode: String
    var score=0, perfect=0, great=0, cool=0, misses=0, skipped=0, maxCombo=0
    var timingSum=0.0
    var timingCount=0
    var seconds=0.0
    var maxRate=1.0
    var stars=0, crowns=0
    var custom=false
    var hits:Int { perfect+great+cool }
    var accuracy:Double { 100*Double(perfect*3+great*2+cool)/Double(max(1,3*(hits+misses+skipped))) }
    var meaningful:Bool { hits+misses+skipped>0 || seconds>0 }
}
struct SongPlaylist: Codable, Identifiable {
    var id=UUID()
    var name:String
    var fingerprints:[String]=[]
}
struct ProgressEntry: Codable {
    var best:Int
    var completions:Int
    var records:[String:Int]
    var clears:[String:Int]
    var lastPlayed:Date?
    mutating func merge(_ other:Self) {
        best=max(best,other.best); completions=max(completions,other.completions)
        records.merge(other.records,uniquingKeysWith:max)
        clears.merge(other.clears,uniquingKeysWith:max)
        lastPlayed=max(lastPlayed ?? .distantPast,other.lastPlayed ?? .distantPast)
    }
}
struct ProgressBackup: Codable {
    var tracks:[String:ProgressEntry]=[:]
    var history:[PlayRecord]=[]
    mutating func merge(_ other:Self) {
        for (key,value) in other.tracks {
            if var current=tracks[key] { current.merge(value); tracks[key]=current } else { tracks[key]=value }
        }
        var seen=Set(history.map{$0.id})
        history += other.history.filter{seen.insert($0.id).inserted}
        history.sort{$0.date>$1.date}
    }
}
struct EditableMap: Codable {
    var version=1
    var fingerprint:String
    var mode:String
    var duration:Double
    var notes:[Note]
    func normalized(for difficulty:Difficulty)->[Note] {
        notes.sorted{ a,b in a.time==b.time ? a.lane<b.lane : a.time<b.time }.enumerated().map { i,n in
            Note(id:i,time:n.time,lane:n.lane,hold:n.hold,chord:n.chord,slide:n.slide,scrollSpeed:difficulty.scrollSpeed,bends:n.bends,height:TileRules.tileHeight)
        }
    }
}
