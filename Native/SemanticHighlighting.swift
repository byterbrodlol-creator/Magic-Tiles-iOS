import Foundation

// Stable source-token IDs are (line index, whitespace-token index).
// The engine has no reference to audio, animations, theme, or game state.
enum SemanticHighlighting {
    static let algorithmVersion="1"
    static let targetDensity=0.22
    static let maxDensity=0.30
    static let windowSize=12
    static let minimumScore=6.0

    struct Entry:Decodable {
        let language:String
        let lemma:String
        let weight:Int
        let category:String
        let forms:[String]
    }
    struct Phrase:Decodable {
        let language:String
        let words:[String]
        let accents:[String]
        let weight:Int
        let category:String
    }
    struct Resource:Decodable {
        let version:String
        let entries:[Entry]
        let phrases:[Phrase]
    }
    struct Candidate {
        let lemma:String
        let language:String
        let weight:Int
        let category:String
    }
    private struct Index {
        let version:String
        let entries:[String:Candidate]
        let phrases:[Phrase]
        let byFirst:[String:[Phrase]]
        let counts:[String:Int]
    }
    private static let edgeCharacters=CharacterSet.alphanumerics.union(.nonBaseCharacters)
    static func normalize(_ original:String)->String{
        let text=original.precomposedStringWithCanonicalMapping.lowercased()
            .replacingOccurrences(of:"ё",with:"е")
            .replacingOccurrences(of:"’",with:"'")
            .replacingOccurrences(of:"‘",with:"'")
            .replacingOccurrences(of:"ʼ",with:"'")
        let hyphens=Set<Character>(["‐","‑","‒","–","—","−"])
        let canonical=String(text.map{hyphens.contains($0) ? "-":$0})
        return canonical.trimmingCharacters(in:edgeCharacters.inverted)
    }
    private static func lexical(_ normalized:String)->Bool{
        !normalized.isEmpty && normalized.unicodeScalars.contains{CharacterSet.letters.contains($0)}
    }
    static func tokens(_ text:String)->[String]{
        text.split(whereSeparator:{$0.isWhitespace}).map(String.init)
    }
    private static let index:Index={
        let override=ProcessInfo.processInfo.environment["MT_SEMANTIC_LEXICON"]
        let urls=[override.map{URL(fileURLWithPath:$0)},Bundle.main.url(forResource:"SemanticLexicon",withExtension:"json"),
                  URL(fileURLWithPath:"Native/SemanticLexicon.json")].compactMap{$0}
        var resource:Resource?
        for url in urls{
            if let data=try? Data(contentsOf:url),let parsed=try? JSONDecoder().decode(Resource.self,from:data){
                resource=parsed;break
            }
        }
        guard let r=resource else{return Index(version:"missing",entries:[:],phrases:[],byFirst:[:],counts:[:])}
        var entries:[String:Candidate]=[:]
        var counts:[String:Int]=[:]
        var languageForms:[String:Set<String>]=[:]
        for e in r.entries{
            for raw in e.forms+[e.lemma]{
                let word=normalize(raw)
                guard lexical(word) else{continue}
                languageForms[e.language,default:[]].insert(word)
                let c=Candidate(lemma:normalize(e.lemma),language:e.language,weight:e.weight,category:e.category)
                if let old=entries[word]{
                    // Prefer the direct lemma at equal weight; otherwise use
                    // deterministic order. No substring or suffix matching.
                    if old.weight>c.weight || (old.weight==c.weight && (old.lemma==word || (c.lemma != word && old.lemma<c.lemma))){continue}
                }
                entries[word]=c
            }
        }
        for (language,forms) in languageForms{counts[language]=forms.count}
        var byFirst:[String:[Phrase]]=[:]
        for p in r.phrases{
            guard let first=p.words.first else{continue}
            let key=normalize(first)
            byFirst[key,default:[]].append(p)
            if let canonical=entries[key]?.lemma,canonical != key{byFirst[canonical,default:[]].append(p)}
        }
        for key in Array(byFirst.keys){
            byFirst[key]?.sort{
                if $0.words.count != $1.words.count{return $0.words.count>$1.words.count}
                return $0.words.joined(separator:" ")<$1.words.joined(separator:" ")
            }
        }
        return Index(version:r.version,entries:entries,phrases:r.phrases,byFirst:byFirst,counts:counts)
    }()
    static var formCounts:[String:Int]{index.counts}
    static var phraseCount:Int{index.phrases.count}
    static func candidate(_ text:String)->Candidate?{index.entries[normalize(text)]}

    struct Plan:Equatable{
        let highlights:[Set<Int>]
        let lexicalCount:Int
        var count:Int{highlights.reduce(0){$0+$1.count}}
    }
    private final class Cached:NSObject{
        let plan:Plan
        init(_ plan:Plan){self.plan=plan}
    }
    private static let cache:NSCache<NSString,Cached>={
        let c=NSCache<NSString,Cached>();c.countLimit=24;return c
    }()
    private struct Token{
        let line:Int
        let source:[Int]
        let positions:[Int]
        let key:String
        let lemma:String
        let entry:Candidate?
    }
    private struct Scored{
        let token:Token
        let score:Double
        let context:Double
        let repetition:Double
        let phraseID:Int?
    }
    private static func matches(_ a:String,_ b:String)->Bool{
        if a==b{return true}
        guard let x=index.entries[a],let y=index.entries[b] else{return false}
        return x.language==y.language && x.lemma==y.lemma
    }
    private static func contraction(_ first:String,_ second:String,raw:String)->String?{
        let apostrophe=raw.contains("'") || raw.contains("’") || raw.contains("‘")
        var variants:[String]=[]
        if apostrophe || second=="n't"{variants=[first+second,first+"'"+second]}
        if second=="t" || second=="n't"{
            let negatives=["can":"can't","ca":"can't","will":"won't","wo":"won't","do":"don't","does":"doesn't","did":"didn't","could":"couldn't","would":"wouldn't","should":"shouldn't","is":"isn't","are":"aren't","was":"wasn't","were":"weren't","have":"haven't","has":"hasn't","had":"hadn't","must":"mustn't","might":"mightn't","ai":"ain't"]
            if let n=negatives[first]{variants.insert(n,at:0)}
        }
        return variants.first{index.entries[$0] != nil}
    }
    static func plan(_ lines:[String])->Plan{
        let cacheKey=([algorithmVersion,index.version]+lines).joined(separator:"\u{001E}") as NSString
        if let hit=cache.object(forKey:cacheKey){return hit.plan}
        var all:[Token]=[],byLine:[[Token]]=[],position=0
        var counts:[Int]=[]
        for (line,text) in lines.enumerated(){
            let words=tokens(text)
            let keys=words.map(normalize)
            var lexicalCount=0
            var row:[Token]=[]
            var i=0
            while i<words.count{
                let key=keys[i]
                guard lexical(key) else{i+=1;continue}
                var source=[i],positions=[position],value=key
                position+=1;lexicalCount+=1
                if i+1<words.count,lexical(keys[i+1]),let merged=contraction(key,keys[i+1],raw:words[i+1]){
                    i+=1;source.append(i);positions.append(position);value=merged
                    position+=1;lexicalCount+=1
                }
                let entry=index.entries[value]
                row.append(Token(line:line,source:source,positions:positions,key:value,lemma:entry?.lemma ?? value,entry:entry))
                i+=1
            }
            counts.append(lexicalCount);byLine.append(row);all.append(contentsOf:row)
        }
        var scored:[Scored]=[]
        var seen:[String:Int]=[:]
        var phraseSerial=0
        for row in byLine{
            var bonuses:[Int:(Double,Int)]=[:]
            // Longest matching expression wins. The preferred target alone
            // gets the context bonus, not every word in the expression.
            for i in row.indices{
                let key=row[i].key,lemma=row[i].lemma
                let options=(index.byFirst[key] ?? [])+(key==lemma ? []:(index.byFirst[lemma] ?? []))
                let sorted=options.sorted{
                    if $0.words.count != $1.words.count{return $0.words.count>$1.words.count}
                    return $0.words.joined(separator:" ")<$1.words.joined(separator:" ")
                }
                guard let p=sorted.first(where:{p in
                    guard i+p.words.count<=row.count else{return false}
                    return p.words.indices.allSatisfy{matches(row[i+$0].key,normalize(p.words[$0]))}
                }) else{continue}
                phraseSerial+=1
                for j in p.words.indices{
                    let t=row[i+j]
                    guard let rank=p.accents.firstIndex(where:{matches(normalize($0),t.key)}) else{continue}
                    let value=(t.entry?.weight ?? 6)<6 ? 4.0:rank==0 ? 2.0:1.75
                    if value>(bonuses[i+j]?.0 ?? 0){bonuses[i+j]=(value,phraseSerial)}
                }
            }
            for i in row.indices{
                let t=row[i]
                let pos=t.positions[0]
                let earlier=seen[t.lemma]
                seen[t.lemma]=pos
                let context=bonuses[i]?.0 ?? 0
                guard t.entry != nil || context>0 else{continue}
                var base=Double(t.entry?.weight ?? 6)
                if ["один","одна","одно","одни"].contains(t.key),context==0{base=5}
                if t.key=="может",i+1<row.count,row[i+1].key=="быть"{base=5}
                // Pronouns, affirmative auxiliaries and fillers only get
                // color through a named expressive phrase.
                if base<6 && context==0{continue}
                var contrast=0.0
                if i>0 && ["not","don't","never","no","не","ни","никогда","но","but"].contains(row[i-1].key){contrast=1}
                let repeatPenalty=earlier.map{pos-$0<windowSize ? (context>0 ? 2.0:4.0):0.0} ?? 0
                let ending=i==row.count-1 && base>=6 ? 0.5:0
                let score=base+context+contrast+ending-repeatPenalty
                if score>=minimumScore{
                    scored.append(Scored(token:t,score:score,context:context,repetition:repeatPenalty,phraseID:bonuses[i]?.1))
                }
            }
        }
        scored.sort{
            if $0.score != $1.score{return $0.score>$1.score}
            if $0.context != $1.context{return $0.context>$1.context}
            if $0.repetition != $1.repetition{return $0.repetition<$1.repetition}
            return $0.token.positions[0]<$1.token.positions[0]
        }
        let total=all.reduce(0){$0+$1.positions.count}
        // A tiny isolated lyric can have one accent; longer songs obey
        // the global density and every rolling 12-token window.
        let hardCap=total<=4 ? min(1,total):Int((Double(total)*maxDensity).rounded(.down))
        let budget=min(hardCap,max(total>0 ? 1:0,Int((Double(total)*targetDensity).rounded())))
        let localCap=Int((Double(windowSize)*maxDensity).rounded(.down))
        var result=Array(repeating:Set<Int>(),count:lines.count)
        var picked:Set<Int>=[],group:[Int:Int]=[:],lineCounts=Array(repeating:0,count:lines.count)
        for c in scored{
            let t=c.token,adds=t.positions
            let length=counts[t.line]
            let lineCap=length<=4 ? (c.phraseID != nil && adds.count==2 ? 2:1):length<=9 ? 2:max(2,Int((Double(length)*0.25).rounded(.down)))
            guard picked.count+adds.count<=budget,lineCounts[t.line]+adds.count<=lineCap else{continue}
            var trial=picked;trial.formUnion(adds)
            var valid=true
            for p in adds{
                for start in max(0,p-windowSize+1)...p{
                    if (start..<start+windowSize).reduce(0,{$0+(trial.contains($1) ? 1:0)})>localCap{valid=false;break}
                }
                if !valid{break}
                for start in max(0,p-2)...p{
                    if trial.contains(start) && trial.contains(start+1) && trial.contains(start+2){valid=false;break}
                }
                if !valid{break}
                for neighbor in [p-1,p+1] where picked.contains(neighbor){
                    if c.phraseID==nil || group[neighbor] != c.phraseID{valid=false;break}
                }
            }
            guard valid else{continue}
            picked=trial
            result[t.line].formUnion(t.source);lineCounts[t.line]+=adds.count
            if let id=c.phraseID{for p in adds{group[p]=id}}
            if picked.count>=budget{break}
        }
        let plan=Plan(highlights:result,lexicalCount:total)
        cache.setObject(Cached(plan),forKey:cacheKey)
        return plan
    }
    // Mapping a line plan onto the existing cue groups never splits or
    // modifies the cue itself. A group can contain more than one word.
    static func cueHighlights(_ selected:Set<Int>,words:[String])->[Set<Int>]{
        var offset=0
        return words.map{word in
            let n=tokens(word).count
            let local=Set((0..<n).filter{selected.contains(offset+$0)})
            offset+=n
            return local
        }
    }
}


// Direct color meanings have priority over ordinary semantic accents.
// Explicit token matching avoids coloring "red" inside "tired", etc.
enum LyricColorWord:String,CaseIterable,Hashable {
    case red,orange,yellow,green,lime,cyan,blue,navy,violet,pink,magenta
    case black,white,gray,silver,gold,brown,beige,crimson,lavender,teal,rainbow

    private static let index:[String:LyricColorWord]={
        var result:[String:LyricColorWord]=[:]
        func add(_ kind:LyricColorWord,_ words:String){
            for word in words.split(separator:" "){
                result[SemanticHighlighting.normalize(String(word))]=kind
            }
        }
        // Regular Russian adjective paradigms, including short forms
        // explicitly supplied below. No general suffix stripping.
        func adj(_ kind:LyricColorWord,_ stem:String,soft:Bool=false){
            let endings=soft
                ? ["ий","яя","ее","ие","его","ей","ему","им","юю","их","ими","ем"]
                : ["ый","ая","ое","ые","ого","ой","ому","ым","ую","ых","ыми","ом"]
            for ending in endings{result[stem+ending]=kind}
        }
        add(.red,"red reds reddish scarlet красен красна красно красны краснее алый алая алое алые алую алого алой")
        adj(.red,"красн");adj(.red,"ал")
        add(.orange,"orange oranges orangish оранжев оранжева оранжево оранжевы рыжий рыжая рыжее рыжие")
        adj(.orange,"оранжев");adj(.orange,"рыж",soft:true)
        add(.yellow,"yellow yellows yellowish жёлт желта желто желты желтее");adj(.yellow,"желт")
        add(.green,"green greens greenish зелен зелена зелено зелены зеленее");adj(.green,"зелен")
        add(.lime,"lime chartreuse салатовый салатовая салатовое салатовые лаймовый");adj(.lime,"салатов");adj(.lime,"лаймов")
        add(.cyan,"cyan aqua turquoise aquamarine бирюза бирюзы бирюзой голубой голубая голубое голубые голубого голубому голубую голубых голубым голубыми голубом голуб");adj(.cyan,"бирюзов")
        add(.blue,"blue blues bluish синь сине синее синя сини синеватый");adj(.blue,"син",soft:true)
        add(.navy,"navy dark-blue midnight-blue темно-синий темно-синяя темно-синее темно-синие");adj(.navy,"темно-син",soft:true)
        add(.violet,"purple purples purplish violet violets indigo фиолетово фиолетов фиолетова индиго");adj(.violet,"фиолетов");adj(.violet,"пурпурн")
        add(.pink,"pink pinks pinkish розов розова розово розовы");adj(.pink,"розов")
        add(.magenta,"magenta fuchsia фуксия малиновый малиновая");adj(.magenta,"малинов")
        add(.black,"black blacks blackish чёрный черен черна черно черны чернее");adj(.black,"черн")
        add(.white,"white whites whitish бел бела бело белы белее");adj(.white,"бел")
        add(.gray,"grey gray greys grays greyish grayish сер сера серо серы серее");adj(.gray,"сер")
        add(.silver,"silver silvery серебро серебра серебром серебрист");adj(.silver,"серебрян");adj(.silver,"серебрист")
        add(.gold,"gold golden goldish золото золота золотом золотой золотая золотое золотые золотого золотую золотых золотым золотыми золотом");adj(.gold,"золотист")
        add(.brown,"brown browns brownish chestnut коричнев коричнева коричнево коричневы");adj(.brown,"коричнев");adj(.brown,"каштанов")
        add(.beige,"beige cream ivory беж бежевый бежевое кремовый");adj(.beige,"бежев");adj(.beige,"кремов")
        add(.crimson,"crimson burgundy maroon бордо бордовый багрянец");adj(.crimson,"бордов");adj(.crimson,"багрян")
        add(.lavender,"lavender lilac mauve сирень лавандовый сиреневый");adj(.lavender,"лавандов");adj(.lavender,"сиренев")
        add(.teal,"teal blue-green сине-зеленый сине-зеленая");adj(.teal,"сине-зелен")
        add(.rainbow,"rainbow rainbows rainbow-colored rainbow-coloured multicolor multicolour multicolored multicoloured iridescent prismatic kaleidoscopic разноцветно многоцветно радуга радуги радуге радугу радугой радугою радуг радугам радугами радугах радужен радужна радужно радужны переливчатый")
        adj(.rainbow,"радужн");adj(.rainbow,"разноцветн");adj(.rainbow,"многоцветн");adj(.rainbow,"переливчат")
        return result
    }()
    static func match(_ token:String)->LyricColorWord?{index[SemanticHighlighting.normalize(token)]}
    static func plan(_ line:String)->[Int:LyricColorWord]{
        var result:[Int:LyricColorWord]=[:]
        for (i,word) in SemanticHighlighting.tokens(line).enumerated(){
            if let kind=match(word){result[i]=kind}
        }
        return result
    }
    static func cuePlan(_ source:[Int:LyricColorWord],words:[String])->[[Int:LyricColorWord]]{
        var offset=0
        return words.map{word in
            let n=SemanticHighlighting.tokens(word).count
            var local:[Int:LyricColorWord]=[:]
            for i in 0..<n{if let kind=source[offset+i]{local[i]=kind}}
            offset+=n
            return local
        }
    }
    // One slow eight-second cycle; tied to audio/game clock, not a timer.
    // The hue remains fixed when Reduce Motion is on.
    static func rainbowHue(clock:Double,offset:Double=0,reduced:Bool=false)->Double{
        let value=(reduced || !clock.isFinite ? 0:max(0,clock)/8)+offset
        return value-floor(value)
    }
}
