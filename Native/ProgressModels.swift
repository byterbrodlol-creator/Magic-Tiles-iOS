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
    // Actual wall-clock play near successful inputs or valid holds. Optional
    // so old local histories decode without retroactively granting XP.
    var xpSeconds:Double? = nil
    var maxRate=1.0
    var stars=0, crowns=0
    var custom=false
    var completed:Bool? = nil
    var accountID:String? = nil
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
enum PlayerLevel {
    // Preserve the published milestones; interpolate between them.
    static let milestones:[(Int,Int)]=[(1,0),(2,100),(5,700),(10,2700),(20,11200),(50,73500),(100,297000)]
    static func threshold(_ level:Int)->Int {
        let level=max(1,min(100,level))
        for i in 1..<milestones.count {
            let a=milestones[i-1],b=milestones[i]
            if level<=b.0{return a.1+(b.1-a.1)*(level-a.0)/(b.0-a.0)}
        }
        return 297000
    }
    static func level(_ xp:Int)->Int {
        var low=1,high=100
        while low<high {
            let mid=(low+high+1)/2
            if threshold(mid)<=xp{low=mid}else{high=mid-1}
        }
        return low
    }
}

struct SongPlaylist: Codable, Identifiable {
    var id=UUID()
    var name:String
    var fingerprints:[String]=[]
    var importedAlbumID: Int64? = nil
    // Canonical source identity only. Shared URLs can contain tracking parameters.
    var telegramCollectionKey: String? = nil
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
// Descriptive origin metadata, not a cryptographic attestation.
struct VionProvenance: Codable, Equatable {
    var origin: String
    var engine: String?
    var wasEdited: Bool?
    var editCount: Int?
    var imported: Bool = false
    static func generated(_ engine:ChartEngine)->Self {
        .init(origin:"generated",engine:engine.rawValue,wasEdited:false,editCount:0)
    }
    static var unknown:Self { .init(origin:"unknown",engine:nil,wasEdited:nil,editCount:nil) }
    mutating func recordEdit() {
        wasEdited=true
        if let count=editCount { editCount=min(count,1_000_000_000)+1 }
    }
    var valid:Bool {
        ["generated","manual","unknown"].contains(origin) &&
        (engine.map{["Classic","Adaptive","Phonon"].contains($0)} ?? true) &&
        (editCount.map{(0...1_000_000_001).contains($0)} ?? true) &&
        !(wasEdited == false && (editCount ?? 0)>0)
    }
}
struct VionTempoPoint:Codable,Equatable {
    var time:Double
    var bpm:Double
}
enum VionTempoGrid {
    static func valid(_ points:[VionTempoPoint],duration:Double)->Bool {
        guard points.count<=2048 else{return false}
        for (i,p) in points.enumerated() {
            if !p.time.isFinite || p.time<0 || p.time>duration || !p.bpm.isFinite || !(20...400).contains(p.bpm){return false}
            if i>0 && points[i-1].time>=p.time{return false}
        }
        return true
    }
    static func segment(at time:Double,points:[VionTempoPoint],fallback:Double)->VionTempoPoint {
        points.last(where:{$0.time<=time}) ?? .init(time:0,bpm:fallback.isFinite && (20...400).contains(fallback) ? fallback:120)
    }
    static func snap(_ time:Double,division:Int,points:[VionTempoPoint],fallback:Double)->Double {
        guard division>0,time.isFinite else{return time}
        let p=segment(at:time,points:points,fallback:fallback),step=240/p.bpm/Double(division)
        let candidate=p.time+((time-p.time)/step).rounded()*step
        if let next=points.first(where:{$0.time>time}) {return min(next.time,candidate)}
        return candidate
    }
}

struct EditableMap: Codable {
    var version=1
    var engine:String? = nil
    var provenance:VionProvenance? = nil
    var tempo:[VionTempoPoint]? = nil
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

// Compare tile content only, ignoring IDs assigned by the editor and
// representation differences between legacy slide and explicit bend paths.
// Equality with the current local reference says nothing about authorship,
// historical edit count, or compatibility with other engine revisions.
enum VionChartComparison {
    static func matches(_ candidate:EditableMap,reference:[Note],mode:Difficulty)->Bool {
        guard !reference.isEmpty,candidate.mode==mode.rawValue,candidate.notes.count==reference.count else{return false}
        let a=candidate.normalized(for:mode)
        var original=candidate;original.notes=reference
        let b=original.normalized(for:mode)
        return zip(a,b).allSatisfy{pair in
            let (x,y)=pair
            return x.time==y.time && x.lane==y.lane && x.hold==y.hold &&
                x.chord==y.chord && x.pathOffsets==y.pathOffsets &&
                x.scrollSpeed==y.scrollSpeed && x.height==y.height
        }
    }
}

enum RecordIdentity {
    static let version="2"
    static func prefix(_ engine:ChartEngine,_ mode:Difficulty)->String {
        engine.rawValue+"|"+mode.rawValue+"|"
    }
    static func key(_ engine:ChartEngine,_ mode:Difficulty,hash:String,custom:Bool=false,phononRevision:Int=2)->String {
        prefix(engine,mode)+(engine == .phonon ? (custom ? "p1":(phononRevision==3 ? "p3":"p2")):version)+"|"+hash
    }
    static func currentPrefix(_ engine:ChartEngine,_ mode:Difficulty)->String {
        prefix(engine,mode)+(engine == .phonon ? "p2|":"")
    }
    static func preferredPrefix(_ records:[String:Int],engine:ChartEngine,mode:Difficulty)->String {
        let v3=prefix(engine,mode)+"p3|"
        return engine == .phonon && records.keys.contains(where:{$0.hasPrefix(v3)}) ? v3:currentPrefix(engine,mode)
    }
    static func best(_ records:[String:Int],engine:ChartEngine,mode:Difficulty)->Int {
        let key=preferredPrefix(records,engine:engine,mode:mode)
        return records.filter{$0.key.hasPrefix(key)}.values.max() ?? 0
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
        let brightness:Double
    }
    static func select(_ rgba:[UInt8])->Choice? {
        let n=36
        var bins=[Double](repeating:0,count:n)
        var saturationSum=[Double](repeating:0,count:n)
        var brightnessSum=[Double](repeating:0,count:n)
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
                bins[idx]+=w;saturationSum[idx]+=saturation*w;brightnessSum[idx]+=high*w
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
        let other=bins.indices.filter{let d=abs($0-first);let gap=min(d,n-d);return gap>=2 && gap<=5}.max(by:{bins[$0]<bins[$1]})
        let actual=other.flatMap{bins[$0]>=bins[first]*0.13 ? hue($0):nil}
        let secondary=CoverHarmony.secondary(primary:primary,candidate:actual)
        return Choice(hue:primary,secondary:secondary,saturation:saturationSum[first]/bins[first],brightness:brightnessSum[first]/bins[first])
    }
}


// LRC uses timestamps from the original recording, not the current game speed.
struct TimedLyricWord:Equatable {
    let time:Double
    let text:String
    // False means this token shares a known line/segment cue, rather
    // than having its own timestamp. Never infer a new onset.
    var linked:Bool = true
}
struct TimedLyricLine:Equatable {
    let time:Double
    let text:String
    var words:[TimedLyricWord]=[]
}
enum TimedLyrics {
    static func parse(_ raw:String)->[TimedLyricLine] {
        let pattern=#"\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]"#
        guard let regex=try? NSRegularExpression(pattern:pattern) else{return []}
        let offsetPattern=#"\[offset:([+-]?\d+)\]"#
        var offset=0.0
        if let re=try? NSRegularExpression(pattern:offsetPattern,options:.caseInsensitive),
           let match=re.firstMatch(in:raw,range:NSRange(raw.startIndex...,in:raw)),
           let range=Range(match.range(at:1),in:raw),let value=Double(raw[range]){
            offset=value/1000
        }
        var result:[TimedLyricLine]=[]
        for line in raw.components(separatedBy:.newlines){
            let range=NSRange(line.startIndex...,in:line)
            let matches=regex.matches(in:line,range:range)
            guard !matches.isEmpty else{continue}
            let text=regex.stringByReplacingMatches(in:line,range:range,withTemplate:"").trimmingCharacters(in:.whitespacesAndNewlines)
            for match in matches{
                guard let a=Range(match.range(at:1),in:line),let b=Range(match.range(at:2),in:line),
                      let minute=Double(line[a]),let second=Double(line[b]),second<60 else{continue}
                var fraction=0.0
                if let f=Range(match.range(at:3),in:line){fraction=Double("0."+line[f]) ?? 0}
                let start=max(0,minute*60+second+fraction+offset)
                let enhanced=LyricWords.parse(text,offset:offset,lineStart:start)
                result.append(TimedLyricLine(time:start,text:enhanced.text,words:enhanced.words))
            }
        }
        return result.sorted{$0.time<$1.time}
    }
    static func index(at time:Double,in lines:[TimedLyricLine])->Int?{
        var lo=0,hi=lines.count
        while lo<hi{
            let mid=(lo+hi)/2
            if lines[mid].time<=time{lo=mid+1}else{hi=mid}
        }
        return lo==0 ? nil:lo-1
    }
    static func stamp(_ time:Double)->String{
        let cs=Int(max(0,time)*100+0.5)
        return String(format:"[%02d:%02d.%02d]",cs/6000,(cs/100)%60,cs%100)
    }
}


/// Strict acceptance for lyrics the player saves without an editor preview.
enum OfflineSyncedLyrics {
    static let maxBytes = 16_000

    struct Recording: Decodable {
        let trackName: String?
        let artistName: String?
        let albumName: String?
        let duration: Double?
        let instrumental: Bool?
        let syncedLyrics: String?
        var plainLyrics: String? = nil
    }

    private static func normalized(_ value: String?) -> String {
        (value ?? "").folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                              locale: Locale(identifier: "en_US_POSIX"))
            .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    static func match(_ values: [Recording], title: String, artist: String, album: String, duration: Double) -> String? {
        select(values, title: title, artist: artist, album: album, duration: duration) { row in
            guard let lyrics = row.syncedLyrics?.trimmingCharacters(in: .whitespacesAndNewlines),
                  lyrics.utf8.count <= maxBytes else { return nil }
            let lines = TimedLyrics.parse(lyrics)
            return TimedLyrics.hasWords(lines) && lines.allSatisfy({ $0.time <= duration + 2 }) ? lyrics : nil
        }
    }

    static func matchPlain(_ values: [Recording], title: String, artist: String, album: String, duration: Double) -> String? {
        select(values, title: title, artist: artist, album: album, duration: duration) { row in
            guard let lyrics = row.plainLyrics?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !lyrics.isEmpty, lyrics.utf8.count <= maxBytes, !TimedLyrics.hasWords(lyrics) else { return nil }
            return lyrics
        }
    }

    private static func select(_ values: [Recording], title: String, artist: String, album: String, duration: Double,
                               payload: (Recording) -> String?) -> String? {
        let title = normalized(title), artist = normalized(artist), album = normalized(album)
        guard !title.isEmpty, !artist.isEmpty, duration.isFinite, (1...3_600).contains(duration) else { return nil }
        let candidates: [(album: String, lyrics: String)] = values.compactMap { row in
            guard row.instrumental != true, normalized(row.trackName) == title, normalized(row.artistName) == artist,
                  let length = row.duration, length.isFinite, abs(length - duration) <= 2 else { return nil }
            let release = normalized(row.albumName)
            guard album.isEmpty || release.isEmpty || release == album, let lyrics = payload(row) else { return nil }
            return (release, lyrics)
        }
        let releaseMatches = album.isEmpty ? [] : candidates.filter { $0.album == album }
        let matches = Set((releaseMatches.isEmpty ? candidates : releaseMatches).map(\.lyrics))
        return matches.count == 1 ? matches.first : nil
    }

}


enum LyricMotion {
    struct Frame {
        let index:Int
        let progress:Double
    }
    static func frame(at time:Double,rate:Double,lines:[TimedLyricLine])->Frame?{
        guard time.isFinite,let index=TimedLyrics.index(at:time,in:lines) else{return nil}
        let start=lines[index].time
        let gap=index+1<lines.count ? max(0.001,lines[index+1].time-start):Double.infinity
        let duration=min(gap,0.54*max(0.01,rate))
        return Frame(index:index,progress:min(1,max(0,(time-start)/duration)))
    }
    static func eased(_ progress:Double,delay:Double=0)->Double{
        let t=min(1,max(0,(progress-delay)/max(0.001,1-delay)))
        return t*t*(3-2*t)
    }
    // Previous/next lines are dim. At transition start, every slot
    // has exactly the same position and opacity as the preceding frame.
    static func emphasis(_ relative:Int)->Double{
        if relative==0{return 1}
        if abs(relative)==1{return 0.32}
        return 0
    }
}


extension TimedLyrics {
    static func hasWords(_ lines:[TimedLyricLine])->Bool{
        lines.contains{!$0.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
    }
    static func hasWords(_ raw:String)->Bool{hasWords(parse(raw))}
    static func displayEnd(_ index:Int,in lines:[TimedLyricLine])->Double{
        guard lines.indices.contains(index) else{return 0}
        let line=lines[index]
        guard !line.text.isEmpty else{return line.time}
        let count=line.text.split(whereSeparator:{$0.isWhitespace}).count
        let lastCue=line.words.filter{$0.linked && $0.time.isFinite}.map{$0.time}.max() ?? line.time
        let estimate=max(min(8.0,max(3.0,1.8+Double(count)*0.46)),lastCue-line.time+0.35)
        guard index+1<lines.count else{return line.time+estimate}
        let next=lines[index+1].time
        // Honor nearby cues exactly; suppress stale lyrics during long gaps.
        if next-line.time>max(8,estimate+3){return line.time+estimate}
        return next
    }
    static func visibleIndex(at time:Double,in lines:[TimedLyricLine])->Int?{
        guard time.isFinite,let i=index(at:time,in:lines),!lines[i].text.isEmpty,
              time<displayEnd(i,in:lines) else{return nil}
        return i
    }
    static func connected(_ first:Int,_ second:Int,in lines:[TimedLyricLine])->Bool{
        guard second==first+1,lines.indices.contains(first),lines.indices.contains(second),
              !lines[first].text.isEmpty,!lines[second].text.isEmpty else{return false}
        return displayEnd(first,in:lines)>=lines[second].time-0.001
    }
    static func visibility(at time:Double,index:Int,in lines:[TimedLyricLine],rate:Double,reduced:Bool)->Double{
        guard visibleIndex(at:time,in:lines)==index else{return 0}
        if reduced{return 1}
        // No extra fade when the next connected phrase will slide in.
        if connected(index,index+1,in:lines){return 1}
        let end=displayEnd(index,in:lines)
        let fade=min(0.35*max(0.01,rate),max(0.001,(end-lines[index].time)/2))
        return LyricMotion.eased(min(1,max(0,(end-time)/fade)))
    }
}


enum CoverHarmony {
    static func wrap(_ hue:Double)->Double{hue-floor(hue)}
    static func distance(_ a:Double,_ b:Double)->Double{
        let d=abs(wrap(a)-wrap(b))
        return min(d,1-d)
    }
    static func secondary(primary:Double,candidate:Double?)->Double{
        if let candidate=candidate{
            let gap=distance(primary,candidate)
            if gap>=0.045 && gap<=0.15{return wrap(candidate)}
        }
        // Analogous, about 32 degrees away. Keep the gradient in one
        // color family, even when the cover has only one dominant hue.
        return wrap(primary+0.09)
    }
    struct RGB {
        let r:Double,g:Double,b:Double
        var luminance:Double{
            func linear(_ v:Double)->Double{v<=0.04045 ? v/12.92:pow((v+0.055)/1.055,2.4)}
            return 0.2126*linear(r)+0.7152*linear(g)+0.0722*linear(b)
        }
        func mix(_ other:RGB,_ fraction:Double)->RGB{
            RGB(r:r+(other.r-r)*fraction,g:g+(other.g-g)*fraction,b:b+(other.b-b)*fraction)
        }
    }
    static func hsv(_ h:Double,_ s:Double,_ v:Double)->RGB{
        let hue=wrap(h)*6
        let saturation=max(0,min(1,s)),value=max(0,min(1,v))
        let c=value*saturation,x=c*(1-abs(hue.truncatingRemainder(dividingBy:2)-1)),m=value-c
        switch Int(hue){
        case 0:return RGB(r:c+m,g:x+m,b:m)
        case 1:return RGB(r:x+m,g:c+m,b:m)
        case 2:return RGB(r:m,g:c+m,b:x+m)
        case 3:return RGB(r:m,g:x+m,b:c+m)
        case 4:return RGB(r:x+m,g:m,b:c+m)
        default:return RGB(r:c+m,g:m,b:x+m)
        }
    }
    static func bounded(_ color:RGB,minimum:Double=0,maximum:Double=1)->RGB{
        let level=color.luminance
        guard level<minimum || level>maximum else{return color}
        let towardWhite=level<minimum
        let target=towardWhite ? RGB(r:1,g:1,b:1):RGB(r:0,g:0,b:0)
        var lo=0.0,hi=1.0
        for _ in 0..<18{
            let mid=(lo+hi)/2
            let l=color.mix(target,mid).luminance
            if (towardWhite ? l<minimum:l>maximum){lo=mid}else{hi=mid}
        }
        return color.mix(target,hi)
    }
    static func neutralHue(_ rgba:[UInt8])->Double{
        var sum=0.0,count=0.0
        guard rgba.count%4==0 else{return 0.57}
        for i in stride(from:0,to:rgba.count,by:4) where rgba[i+3]>=128{
            sum+=(Double(rgba[i])+Double(rgba[i+1])+Double(rgba[i+2]))/765
            count+=1
        }
        return count>0 && sum/count<0.5 ? 0.105:0.51
    }
}
enum BackdropVariation {
    static let presets=["Classic","Mixed","Sparkles","Dust","Confetti","Orbits"]
    static func seed(_ key:String)->Int{
        var hash:UInt32=2166136261
        for byte in key.utf8{hash=(hash ^ UInt32(byte)) &* 16777619}
        return Int(hash % 100003)
    }
    static func preset(_ requested:String,seed:Int)->String{
        if requested=="Auto"{return presets[abs(seed % presets.count)]}
        return presets.contains(requested) ? requested:"Classic"
    }
    static func shape(_ preset:String,index:Int,seed:Int)->Int{
        switch preset{
        case "Sparkles":return index%3==0 ? 1:0
        case "Dust":return 0
        case "Confetti":return [2,3,4][index%3]
        case "Orbits":return index%3==0 ? 0:5
        default:return abs((seed%97+index*17)%6)
        }
    }
}


enum LyricWords {
    static func parse(_ raw:String,offset:Double=0,lineStart:Double?=nil)->(text:String,words:[TimedLyricWord]){
        // <~mm:ss.xx> explicitly means a shared, non-independent cue.
        // Ordinary enhanced LRC tags remain backwards compatible.
        let pattern=#"<(~?)(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?>"#
        guard let re=try? NSRegularExpression(pattern:pattern) else{return(raw,[])}
        let source=raw as NSString
        let matches=re.matches(in:raw,range:NSRange(location:0,length:source.length))
        var words:[TimedLyricWord]=[]
        if let first=matches.first,let lineStart=lineStart{
            let prefix=source.substring(to:first.range.location).trimmingCharacters(in:.whitespacesAndNewlines)
            if !prefix.isEmpty{words.append(TimedLyricWord(time:lineStart,text:prefix,linked:false))}
        }
        for (i,match) in matches.enumerated(){
            let end=i+1<matches.count ? matches[i+1].range.location:source.length
            let begin=NSMaxRange(match.range)
            guard end>=begin,let minute=Double(source.substring(with:match.range(at:2))),
                  let second=Double(source.substring(with:match.range(at:3))),second<60 else{continue}
            let fraction=match.range(at:4).location != NSNotFound ? (Double("0."+source.substring(with:match.range(at:4))) ?? 0):0
            let text=source.substring(with:NSRange(location:begin,length:end-begin)).trimmingCharacters(in:.whitespacesAndNewlines)
            let linked=source.substring(with:match.range(at:1)).isEmpty
            if !text.isEmpty{words.append(TimedLyricWord(time:max(0,minute*60+second+fraction+offset),text:text,linked:linked))}
        }
        let text=re.stringByReplacingMatches(in:raw,range:NSRange(location:0,length:source.length),withTemplate:"").trimmingCharacters(in:.whitespacesAndNewlines)
        // Preserve the lyric's token order, including equal timestamps.
        return (text,words)
    }
    static func schedule(_ line:TimedLyricLine,end:Double)->[TimedLyricWord]{
        guard end>line.time else{return []}
        let exact=line.words.filter{$0.time>=line.time-0.05 && $0.time<end}
        if !exact.isEmpty{return exact}
        let parts=line.text.split(whereSeparator:{$0.isWhitespace}).map(String.init)
        guard !parts.isEmpty else{return []}
        let weights=parts.map{max(2.0,min(12.0,Double($0.count)))}
        let total=weights.reduce(0,+)
        var elapsed=0.0
        return zip(parts,weights).map{word,weight in
            let start=line.time+(end-line.time)*elapsed/total
            elapsed+=weight
            return TimedLyricWord(time:start,text:word)
        }
    }
    // Keep confirmed cues independently, even when the rest of the
    // phrase is not aligned. Missing tokens share an existing cue.
    static func exactSchedule(_ line:TimedLyricLine,end:Double)->[TimedLyricWord]?{
        let text=line.text.split(whereSeparator:{$0.isWhitespace}).map(String.init)
        let words=line.words
        let actual=words.flatMap{$0.text.split(whereSeparator:{$0.isWhitespace}).map(String.init)}
        guard !text.isEmpty,!words.isEmpty,text==actual,
              words.allSatisfy({$0.linked && $0.time.isFinite && $0.time>=line.time && $0.time<end}),
              zip(words,words.dropFirst()).allSatisfy({$0.0.time<=$0.1.time}) else{return nil}
        return words
    }
    static func displaySchedule(_ line:TimedLyricLine,end:Double)->[TimedLyricWord]{
        let original=line.text.split(whereSeparator:{$0.isWhitespace}).map(String.init)
        guard !original.isEmpty else{return []}
        let expanded=line.words.flatMap{cue in
            cue.text.split(whereSeparator:{$0.isWhitespace}).enumerated().map{i,word in
                TimedLyricWord(time:cue.time,text:String(word),linked:cue.linked && i==0)
            }
        }
        // A malformed tag must not remove lyric text. Match in original
        // order so valid later cues still survive a missing prefix.
        var cursor=0,last=line.time
        var result:[TimedLyricWord]=[]
        let sameText=expanded.map{$0.text}==original
        for (i,text) in original.enumerated(){
            var candidate:TimedLyricWord?
            if sameText{
                candidate=expanded[i]
            }else if expanded.indices.contains(cursor),expanded[cursor].text==text{
                candidate=expanded[cursor];cursor+=1
            }
            if let cue=candidate,cue.linked,cue.time.isFinite,cue.time>=last,cue.time<end{
                last=cue.time
                result.append(TimedLyricWord(time:last,text:text))
            }else{
                // A missing word has no independently known onset.
                // Keep it with the most recent real cue, not an estimate.
                result.append(TimedLyricWord(time:last,text:text,linked:false))
            }
        }
        return result
    }
    // Compatibility with the 0.35.1 renderer. Real cue groups retain
    // their timestamps and order. The old visual-only sequence is used
    // exclusively for lines without any recognized/explicit word onset.
    // It is never written to the song as a real speech timestamp.
    static func legacyAnimationSchedule(_ line:TimedLyricLine,end:Double)->[TimedLyricWord]{
        guard end>line.time else{return []}
        let verified=displaySchedule(line,end:end)
        if verified.contains(where:{$0.linked}){
            if exactSchedule(line,end:end) != nil{
                return schedule(line,end:end)
            }
            return verified
        }
        // The 0.35.1 line-only animation stagger. Keep linked=false
        // so diagnostics never claim this is audio recognition.
        let plain=TimedLyricLine(time:line.time,text:line.text)
        return schedule(plain,end:end).map{TimedLyricWord(time:$0.time,text:$0.text,linked:false)}
    }
    static func playerAnimationSchedule(_ line: TimedLyricLine, end: Double) -> [TimedLyricWord] {
        // Preserve checked Enhanced LRC cue boundaries even for languages
        // without spaces, where a whitespace-only tokenizer sees one token.
        let cues = line.words
        if cues.contains(where: \.linked),
           cues.allSatisfy({ $0.time.isFinite && $0.time >= line.time && $0.time < end }),
           zip(cues, cues.dropFirst()).allSatisfy({ $0.0.time <= $0.1.time }),
           cues.map(\.text).joined().filter({ !$0.isWhitespace }) == line.text.filter({ !$0.isWhitespace }) {
            return cues
        }
        // Shared with gameplay. Line-only stagger is visual, not speech data.
        return legacyAnimationSchedule(line, end: end)
    }
    static func index(at time:Double,in words:[TimedLyricWord])->Int?{
        var lo=0,hi=words.count
        while lo<hi{let mid=(lo+hi)/2;if words[mid].time<=time{lo=mid+1}else{hi=mid}}
        return lo==0 ? nil:lo-1
    }
    static func enhancedText(_ line:TimedLyricLine)->String{
        guard !line.words.isEmpty else{return line.text}
        return line.words.map{word in
            TimedLyrics.stamp(word.time).replacingOccurrences(of:"[",with:word.linked ? "<":"<~").replacingOccurrences(of:"]",with:">")+word.text
        }.joined(separator:" ")
    }
}


enum LyricAlignment {
    struct Result {
        let lrc:String
        let matched:Int
        let total:Int
        let linked:Int
    }
    private struct Token {
        let text:String
        let key:String
        let line:Int
        let position:Int
    }
    private static func key(_ value:String)->String{
        value.folding(options:[.caseInsensitive,.diacriticInsensitive],locale:Locale(identifier:"en_US_POSIX"))
            .replacingOccurrences(of:"ё",with:"е")
            .components(separatedBy:CharacterSet.alphanumerics.inverted).joined()
    }
    static func align(reference:String,recognized:String)->Result?{
        let original=TimedLyrics.parse(reference)
        let timed=TimedLyrics.hasWords(original)
        let source=timed ? original:reference.components(separatedBy:.newlines).map{TimedLyricLine(time:0,text:$0.trimmingCharacters(in:.whitespacesAndNewlines))}
        let observed=TimedLyrics.parse(recognized).flatMap{line in line.words}.filter{$0.linked}.flatMap{word in
            word.text.split(whereSeparator:{$0.isWhitespace}).map{TimedLyricWord(time:word.time,text:String($0))}
        }.filter{!key($0.text).isEmpty}
        let tokens=source.enumerated().flatMap{index,line in
            line.text.split(whereSeparator:{$0.isWhitespace}).enumerated().map{position,word in
                Token(text:String(word),key:key(String(word)),line:index,position:position)
            }
        }.filter{!$0.key.isEmpty}
        let n=tokens.count,m=observed.count
        guard n>0,m>0,n<=2200,m<=2200 else{return nil}
        let observedKeys=observed.map{key($0.text)}
        let columns=m+1
        var dp=[UInt16](repeating:0,count:(n+1)*columns)
        func matches(_ i:Int,_ j:Int)->Bool{
            guard tokens[i].key==observedKeys[j] else{return false}
            if timed{
                let line=tokens[i].line
                return observed[j].time>=source[line].time-1.5 && observed[j].time<TimedLyrics.displayEnd(line,in:source)+1.5
            }
            return true
        }
        for i in 1...n{
            for j in 1...m{
                let at=i*columns+j
                if matches(i-1,j-1){dp[at]=dp[(i-1)*columns+j-1]+1}
                else{dp[at]=max(dp[(i-1)*columns+j],dp[i*columns+j-1])}
            }
        }
        let count=Int(dp[n*columns+m])
        guard count>=min(4,n),Double(count)/Double(n)>=(timed ? 0.45:0.72) else{return nil}
        var anchors=[Int:Double](),i=n,j=m
        while i>0 && j>0{
            if matches(i-1,j-1),dp[i*columns+j]==dp[(i-1)*columns+j-1]+1{
                anchors[i-1]=observed[j-1].time;i-=1;j-=1
            }else if dp[(i-1)*columns+j]>=dp[i*columns+j-1]{i-=1}
            else{j-=1}
        }
        var result:[TimedLyricLine]=[]
        var cursor=0,linked=0
        for (lineIndex,line) in source.enumerated(){
            let start=cursor
            while cursor<n && tokens[cursor].line==lineIndex{cursor+=1}
            if start==cursor{
                if timed{result.append(line)}
                else if !line.text.isEmpty{return nil}
                continue
            }
            let indices=Array(start..<cursor)
            let known=indices.filter{anchors[$0] != nil}
            guard let first=known.first,let last=known.last else{
                if timed{result.append(line);continue}
                return nil
            }
            let firstTime=anchors[first]!,lastTime=anchors[last]!
            if lastTime-firstTime>max(5,Double(indices.count)*1.3){
                if timed{result.append(line);continue};return nil
            }
            if !timed && (first != start || Double(known.count)/Double(indices.count)<0.6){return nil}
            // Honor a slightly early recognized first word without
            // allowing it to cross the previous phrase's last real cue.
            let previousFloor=result.last.map{previous in
                max(previous.time,previous.words.filter{$0.linked}.map{$0.time}.max() ?? previous.time)
            } ?? -1
            let early=timed && first==start && firstTime<line.time && firstTime>=previousFloor && line.time-firstTime<=1.5
            let begin=timed ? (early ? firstTime:line.time):firstTime
            let nextLine=timed && lineIndex+1<source.count ? source[lineIndex+1].time:Double.infinity
            let end=timed ? min(nextLine,max(TimedLyrics.displayEnd(lineIndex,in:source),lastTime+0.35)):lastTime+Double(cursor-last)*0.24+0.15
            guard end>begin else{if timed{result.append(line);continue};return nil}
            let original=line.text.split(whereSeparator:{$0.isWhitespace}).map(String.init)
            let previous=timed ? LyricWords.displaySchedule(line,end:end):[]
            var fresh:[Int:Double]=[:]
            for k in known{
                let time=anchors[k]!
                if time.isFinite,time>=begin,time<end{fresh[tokens[k].position]=time}
            }
            if fresh.isEmpty{
                if timed{result.append(line);continue}
                return nil
            }
            // Merge only actual recognized timestamps and compatible
            // existing explicit cues. Unmatched text is retained verbatim
            // and marked as sharing a real cue (not a guessed word time).
            var cues:[TimedLyricWord]=[],lastCue=begin
            for position in original.indices{
                if let time=fresh[position],time>=lastCue{
                    lastCue=time;linked+=1
                    cues.append(TimedLyricWord(time:time,text:original[position]))
                }else if previous.indices.contains(position),previous[position].linked,
                         previous[position].time>=lastCue,previous[position].time<end,
                         previous[position].time<=(original.indices.dropFirst(position+1).compactMap{fresh[$0]}.first ?? end){
                    lastCue=previous[position].time
                    cues.append(TimedLyricWord(time:lastCue,text:original[position]))
                }else{
                    cues.append(TimedLyricWord(time:lastCue,text:original[position],linked:false))
                }
            }
            result.append(TimedLyricLine(time:begin,text:line.text,words:cues))
            if !timed{result.append(TimedLyricLine(time:end,text:""))}
        }
        // Plain references have no authoritative pauses. Remove blank cues
        // that overlap the next line, but keep genuine gaps.
        let ordered=result.enumerated().filter{idx,line in
            !line.text.isEmpty || timed || idx+1>=result.count || result[idx+1].time>line.time
        }.map{$0.element}.sorted{$0.time<$1.time}
        let lrc=ordered.map{TimedLyrics.stamp($0.time)+" "+LyricWords.enhancedText($0)}.joined(separator:"\n")
        guard linked>0,TimedLyrics.hasWords(lrc),lrc.count<=12000 else{return nil}
        return Result(lrc:lrc,matched:count,total:n,linked:linked)
    }
}


enum KineticLayout {
    struct Row {
        let indices:[Int]
        let emphasis:Bool
    }
    static func rows(_ words:[String])->[Row]{
        guard !words.isEmpty else{return []}
        let lengths=words.map{max(1,$0.count)}
        let total=lengths.reduce(0,+)+max(0,words.count-1)
        // Balanced natural rows; no fixed grid, no changes during reveal.
        let desired=min(words.count,min(5,max(1,Int(ceil(Double(total)/19)))))
        var groups:[[Int]]=[],current:[Int]=[],length=0
        for index in words.indices{
            let remaining=desired-groups.count
            let target=Double(lengths[index...].reduce(0,+)+length+max(0,words.count-index-1))/Double(max(1,remaining))
            if !current.isEmpty,remaining>1,words.count-index>=remaining-1,
               (Double(length+lengths[index]+1)>target*1.22 || words.count-index==remaining-1){
                groups.append(current);current=[];length=0
            }
            current.append(index);length+=lengths[index]+1
        }
        if !current.isEmpty{groups.append(current)}
        let emphasis=groups.indices.min(by:{a,b in
            groups[a].reduce(0){$0+lengths[$1]} < groups[b].reduce(0){$0+lengths[$1]}
        }) ?? 0
        return groups.enumerated().map{Row(indices:$0.element,emphasis:$0.offset==emphasis)}
    }
}
extension TimedLyrics {
    static func needsWordTiming(_ raw:String)->Bool{
        let lines=parse(raw).filter{!$0.text.isEmpty}
        guard !lines.isEmpty else{return true}
        let total=lines.reduce(0){$0+$1.text.split(whereSeparator:{$0.isWhitespace}).count}
        let exact=lines.reduce(0){sum,line in
            sum+LyricWords.displaySchedule(line,end:Double.infinity).filter{$0.linked}.count
        }
        return total==0 || exact<total
    }
}


// Deterministic cycling prevents transition changes during playback/re-render.
enum KineticTransition:String,CaseIterable {
    case split="Split Reveal"
    case spring="Spring Type-In"
    case cubeHorizontal="Cube Horizontal"
    case cubeVertical="Cube Vertical"
    static var choices:[String]{["Auto"]+allCases.map{$0.rawValue}}
    static func normalizedSelection(_ value:String)->String{
        if ["Rise In","Scatter Assemble","Scramble Resolve"].contains(value){return Self.spring.rawValue}
        return choices.contains(value) ? value:"Auto"
    }

    // Shuffle once per lyric timeline, not during the frame render.
    // Each bag contains all effects, and adjacent bags cannot repeat.
    static func shuffledSchedule(count:Int)->[Self]{
        guard count>0 else{return []}
        var result:[Self]=[]
        while result.count<count{
            var bag=allCases.shuffled()
            if let last=result.last,bag.first==last,bag.count>1{
                bag.swapAt(0,1)
            }
            result.append(contentsOf:bag)
        }
        return Array(result.prefix(count))
    }
}

// Shared audio-clock motion curves: C2-continuous at both endpoints,
// with a bounded stagger that reaches the exact same resting state.
enum KineticMotion {
    // Limit letter animation to at most two meaningful words in a phrase.
    static func accentIndices(_ words:[String],limit:Int = 2)->Set<Int>{
        let candidates=words.indices.filter{index in
            let word=words[index]
            return word.count>=3 && word.count<=14 &&
                word.unicodeScalars.allSatisfy{$0.value>=0x20 && $0.value<=0x052F}
        }.sorted{a,b in
            let ac=words[a].count,bc=words[b].count
            return ac==bc ? a<b:ac>bc
        }
        return Set(candidates.prefix(min(max(0,limit),words.count>=5 ? 2:1)))
    }
    // A word has at most one travelling letter at any instant.
    // Completed letters stay in their final position and future letters
    // are not rendered. Exact boundaries introduce no extra full-word layer.
    static func letterStep(_ progress:Double,count:Int)->(completed:Int,local:Double){
        let n=max(0,count)
        guard n>0 else{return (0,0)}
        let position=min(1,max(0,progress))*Double(n)
        let completed=min(n,Int(position.rounded(.down)))
        return (completed,completed==n ? 0:position-Double(completed))
    }
    // Reserve a small settled interval before the next word. The spring
    // must finish within that cue, never merely before the end of the line.
    static func springCueWindow(start:Double,next:Double,rate:Double)->Double{
        let gap=max(0,next-start)
        return max(0,gap-min(0.018*max(0.01,rate),gap*0.08))
    }
    // Identical cue timestamps are one group, not a zero-length window.
    // In a line-only schedule all words share the real line timestamp.
    static func nextDistinctCue(_ words:[TimedLyricWord],index:Int,end:Double)->Double{
        guard words.indices.contains(index) else{return end}
        let start=words[index].time
        for word in words.dropFirst(index+1) where word.time>start+0.000001{
            return min(end,word.time)
        }
        return end
    }
    // Ordinary whole-word entry is independent of the spring's letter
    // count. A short overlapping visual tail never delays the next cue.
    static func wholeWordDuration(start:Double,next:Double,end:Double,rate:Double)->Double{
        let r=max(0.01,rate)
        let remaining=max(0,end-start)
        return min(remaining,min(0.34*r,max(0.15*r,max(0,next-start)*0.90)))
    }
    static func entryProgress(time:Double,start:Double,duration:Double,reduced:Bool)->Double{
        guard time>=start else{return 0}
        if reduced || duration<=0{return 1}
        return min(1,max(0,(time-start)/duration))
    }
    static func springCanAnimate(count:Int,window:Double,rate:Double)->Bool{
        let factor=1+Double(max(0,count-1))*(155.0/460.0)
        return window>=0.085*max(0.01,rate)*factor
    }
    // Same approved spring shape and letter spacing ratio, faster flight.
    // Proportionally compress all letters to respect their next cue.
    static func springDuration(count:Int,window:Double,rate:Double)->Double{
        let flight=0.26
        let stagger=flight*(155.0/460.0)
        return max(0,min(window,(flight+Double(max(0,count-1))*stagger)*max(0.01,rate)))
    }
    static func springLetterPhase(_ progress:Double,index:Int,count:Int)->Double{
        let flight=460.0
        let stagger=155.0
        let total=flight+Double(max(0,count-1))*stagger
        return min(1,max(0,(min(1,max(0,progress))*total-Double(max(0,index))*stagger)/flight))
    }
    static func spring(_ progress:Double)->Double{
        let p=min(1,max(0,progress))
        if p>=1{return 1}
        // Same damped oscillation as the selected interactive preview.
        return 1-exp(-7*p)*cos(10*p)
    }
    static func letterDuration(count:Int,window:Double,rate:Double)->Double{
        duration(window:window,rate:rate,preferred:max(0.55,min(1.7,Double(max(1,count))*0.115)))
    }
    static func originPosition(targetX:Double,targetY:Double,originX:Double,originY:Double,progress:Double)->(x:Double,y:Double){
        let t=min(1,max(0,progress))
        return (originX+(targetX-originX)*t,originY+(targetY-originY)*t)
    }
    static func curve(_ progress:Double)->Double{
        let t=min(1,max(0,progress))
        return t*t*t*(t*(t*6-15)+10)
    }
    static func stagger(_ progress:Double,index:Int,count:Int,spread:Double)->Double{
        let delay=min(0.45,max(0,spread))*Double(max(0,index))/Double(max(1,count-1))
        return curve((progress-delay)/max(0.001,1-delay))
    }
    static func duration(window:Double,rate:Double,preferred:Double)->Double{
        max(0.001,min(max(0.001,window),preferred*max(0.01,rate)))
    }
}


enum CinematicEffect:String,CaseIterable {
    case burst="Chromatic Burst"
    case morph="Morph Focus"
    case perspective="3D Camera"
    static var choices:[String]{["Auto"]+allCases.map{$0.rawValue}}
    static func auto(line:Int)->Self{
        // Stable effect for a line, not a random choice every frame.
        let i=((line%allCases.count)+allCases.count)%allCases.count
        return allCases[i]
    }
}
