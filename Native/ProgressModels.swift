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
    var totalMisses:Int { misses+(skippedIncludedInMisses==true ? 0:skipped) }
    var accuracy:Double {
        let errors=totalMisses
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
        if let data=UserDefaults.standard.data(forKey:key),let value=try? JSONDecoder().decode(T.self,from:data){
            write(valueData:data,key:key)
            return value
        }
        if let file=try? url(key),let data=try? Data(contentsOf:file),let value=try? JSONDecoder().decode(T.self,from:data){return value}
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


struct MissLedger {
    private var counted=Set<Int>()
    mutating func beginLap(){counted.removeAll(keepingCapacity:true)}
    mutating func register(_ id:Int?,shielded:Bool,record:inout PlayRecord)->Bool{
        if let id=id,!counted.insert(id).inserted{return false}
        record.countMiss(shielded:shielded)
        return true
    }
}

// Weighted circular histogram. Soft binning keeps pastel shades split
// across neighboring hue buckets from being mistaken for monochrome.
enum CoverHueSelection {
    struct Choice {
        let hue:Double
        let secondary:Double
        let saturation:Double
    }
    static func select(_ rgba:[UInt8])->Choice? {
        let n=36
        var bins=[Double](repeating:0,count:n)
        var saturationSum=[Double](repeating:0,count:n)
        var hueX=[Double](repeating:0,count:n),hueY=hueX
        var visible=0
        var colorful=0
        guard rgba.count>=4,rgba.count%4==0 else{return nil}
        for i in stride(from:0,to:rgba.count,by:4) where rgba[i+3]>=128 {
            visible+=1
            let alpha=Double(rgba[i+3])/255
            let r=min(1,Double(rgba[i])/255/alpha),g=min(1,Double(rgba[i+1])/255/alpha),b=min(1,Double(rgba[i+2])/255/alpha)
            let high=max(r,g,b),low=min(r,g,b),delta=high-low
            guard high>0.045,delta>0.018 else{continue}
            let saturation=delta/high
            guard saturation>0.045 else{continue}
            colorful+=1
            var hue:Double
            if high==r{hue=(g-b)/delta}
            else if high==g{hue=2+(b-r)/delta}
            else{hue=4+(r-g)/delta}
            hue=hue/6;if hue<0{hue+=1}
            let weight=max(0.06,saturation)*sqrt(max(0.05,high))*alpha
            let center=hue*Double(n)
            let base=Int(floor(center))
            for shift in -1...1 {
                let idx=(base+shift+n)%n
                let d=abs(center-(Double(base+shift)+0.5))
                let w=weight*max(0,1.35-d)
                bins[idx]+=w;saturationSum[idx]+=saturation*w
                hueX[idx]+=cos(hue*2*Double.pi)*w
                hueY[idx]+=sin(hue*2*Double.pi)*w
            }
        }
        guard visible>0,colorful>=max(2,visible/100),
              let first=bins.indices.max(by:{bins[$0]<bins[$1]}),bins[first]>0 else{return nil}
        func hue(_ index:Int)->Double{
            let value=atan2(hueY[index],hueX[index])/(2*Double.pi)
            return value<0 ? value+1:value
        }
        let primary=hue(first)
        let other=bins.indices.filter{let d=abs($0-first);return min(d,n-d)>=5}.max(by:{bins[$0]<bins[$1]})
        let secondary=other.flatMap{bins[$0]>=bins[first]*0.13 ? hue($0):nil} ?? ((primary+0.12).truncatingRemainder(dividingBy:1))
        return Choice(hue:primary,secondary:secondary,saturation:saturationSum[first]/bins[first])
    }
}
