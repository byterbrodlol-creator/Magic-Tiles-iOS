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
    var skippedIncludedInMisses:Bool? = nil
    var updatedAt:Date? = nil
    var engine:String? = nil
    var chartKey:String? = nil
    var hits:Int { perfect+great+cool }
    var accuracy:Double {
        let errors=misses+(skippedIncludedInMisses==true ? 0:skipped)
        return 100*Double(perfect*3+great*2+cool)/Double(max(1,3*(hits+errors)))
    }
    mutating func countMiss(shielded:Bool) {
        misses+=1
        if shielded { skipped+=1; skippedIncludedInMisses=true }
    }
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
    // Legacy totals are one shared baseline. Subsequent device increments
    // are independent grow-only counters; repeated merges are idempotent.
    var deviceClears:[String:[String:Int]]? = nil
    private var counters:[String:[String:Int]] {
        deviceClears ?? ["legacy":clears.merging(["@total":completions],uniquingKeysWith:max)]
    }
    mutating func incrementClear(key:String,device:String) {
        var all=counters
        all[device,default:[:]][key,default:0]+=1
        all[device,default:[:]]["@total",default:0]+=1
        deviceClears=all
        refreshClears()
    }
    private mutating func refreshClears() {
        guard let all=deviceClears else{return}
        var totals:[String:Int]=[:]
        for values in all.values { for (key,value) in values {totals[key,default:0]+=value} }
        completions=totals.removeValue(forKey:"@total") ?? 0
        clears=totals
    }
    mutating func merge(_ other:Self) {
        if deviceClears != nil || other.deviceClears != nil {
            var all=counters
            for (device,values) in other.counters {
                all[device,default:[:]].merge(values,uniquingKeysWith:max)
            }
            deviceClears=all;refreshClears()
        } else {
            completions=max(completions,other.completions)
            clears.merge(other.clears,uniquingKeysWith:max)
        }
        best=max(best,other.best)
        records.merge(other.records,uniquingKeysWith:max)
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
        var records=Dictionary(history.map{($0.id,$0)},uniquingKeysWith:{a,b in (a.updatedAt ?? a.date)>=(b.updatedAt ?? b.date) ? a:b})
        for item in other.history {
            if let previous=records[item.id],(previous.updatedAt ?? previous.date)>=(item.updatedAt ?? item.date){continue}
            records[item.id]=item
        }
        history=records.values.sorted{$0.date>$1.date}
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

enum RecordIdentity {
    static let version="2"
    static func prefix(_ engine:ChartEngine,_ mode:Difficulty)->String {
        engine.rawValue+"|"+mode.rawValue+"|"
    }
    static func key(_ engine:ChartEngine,_ mode:Difficulty,hash:String)->String {
        prefix(engine,mode)+version+"|"+hash
    }
    static func best(_ records:[String:Int],engine:ChartEngine,mode:Difficulty)->Int {
        records.filter{$0.key.hasPrefix(prefix(engine,mode))}.values.max() ?? 0
    }
}

enum LocalProgressStore {
    static func url(_ key:String)throws->URL {
        let root=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        let dir=root.appendingPathComponent("ProgressV2",isDirectory:true)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        return dir.appendingPathComponent(key+".json")
    }
    static func read<T:Decodable>(_ key:String,fallback:T)->T {
        if let file=try? url(key),let data=try? Data(contentsOf:file),let value=try? JSONDecoder().decode(T.self,from:data){return value}
        if let data=UserDefaults.standard.data(forKey:key),let value=try? JSONDecoder().decode(T.self,from:data){
            write(valueData:data,key:key)
            return value
        }
        return fallback
    }
    static func write<T:Encodable>(_ value:T,key:String) {
        guard let data=try? JSONEncoder().encode(value) else{return}
        write(valueData:data,key:key)
    }
    private static func write(valueData:Data,key:String) {
        do {try valueData.write(to:url(key),options:.atomic);UserDefaults.standard.removeObject(forKey:key)}
        catch {UserDefaults.standard.set(valueData,forKey:key)}
    }
}
