import Foundation

enum ChartEngine: String, CaseIterable, Identifiable {
    case classic = "Classic", adaptive = "Adaptive", phonon = "Phonon"
    var id:String { rawValue }
    static let storageKey = "MT.chartEngine"
    static var previewEnabled:Bool {
        #if PHONON_PREVIEW && canImport(CPhonon)
        true
        #else
        false
        #endif
    }
    static var selectable:[ChartEngine] {previewEnabled ? [.adaptive,.phonon]:[.adaptive]}
    static var saved:ChartEngine {
        let value=ChartEngine(rawValue:UserDefaults.standard.string(forKey:storageKey) ?? "") ?? .adaptive
        if value == .classic {return .adaptive}
        if value == .phonon && !previewEnabled {return .adaptive}
        return value
    }
    var title:String {
        switch self{case .classic:return "Engine I";case .adaptive:return "Adaptive";case .phonon:return "Phonon"}
    }
    var description:String {
        switch self {
        case .classic:return "Original spectral generator with pitch-led lanes and expressive slides."
        case .adaptive:return "Classical music analysis"
        case .phonon:return "Hybrid Music Intelligence"
        }
    }
}

enum Difficulty: String, CaseIterable, Identifiable {
    case easy = "Easy", normal = "Normal", hard = "Hard", expert = "Expert"
    var id: String { rawValue }
    var scrollSpeed: Double {
        switch self {
        case .easy: return 0.43
        case .normal: return 0.55
        case .hard: return 0.83
        case .expert: return 1.25
        }
    }
    // Same physical tile size for every mode, as in the original chart.
    var noteHeight: Double { TileRules.tileHeight }
    var minimumGap: Double { (noteHeight+0.012)/scrollSpeed }
    var onsetThreshold: Double {
        switch self {
        case .easy: return 0.63
        case .normal: return 0.42
        case .hard: return 0.23
        case .expert: return 0.075
        }
    }
    var pairThreshold: Double {
        switch self {
        case .easy: return 0.95
        case .normal: return 0.83
        case .hard: return 0.68
        case .expert: return 0.54
        }
    }
}

struct Note: Identifiable, Codable {
    let id: Int
    let time: Double
    let lane: Int
    var hold: Double = 0
    var chord: Bool = false
    var slide: Int = 0
    var scrollSpeed: Double = 0.55
    // Relative lane offsets, ordered from bottom to top.
    var bends: [Double] = []
    var height: Double = 0.225
    var pathOffsets: [Double] { bends.isEmpty ? [0,Double(slide)] : bends }
    var arrowCount: Int { bends.count > 2 ? (bends.count-1)*2 : 4 }
    var isSlide: Bool { slide != 0 || !bends.isEmpty }
}

// A run is two full passes of the same chart, followed by unlimited laps.
// Audio time is the common clock for tile geometry and scoring.
enum RunTempo {
    static func rate(lap: Int, progress: Double = 0) -> Double {
        if lap <= 0 { return 1 }
        if lap == 1 { return 1.25 }
        let fraction = min(1,max(0,progress))
        return min(2, 1.40 + Double(lap-2)*0.15 + fraction*0.15)
    }
    static func medalProgress(lap: Int, progress: Double) -> Double {
        min(1,max(0,(Double(lap)+min(1,max(0,progress)))/2))
    }
}
enum ShieldRules {
    static let duration = 2.0
    static func remaining(_ value: Double, elapsed: Double) -> Double {
        max(0,value-max(0,elapsed))
    }
}
enum SlideCheckpoints {
    static let count = 4
    static func position(_ index: Int, count: Int = 4) -> Double {
        Double(index)/Double(count+1)
    }
    static func passed(_ fraction: Double, count: Int = 4) -> Int {
        min(count,max(0,Int(floor(min(1,max(0,fraction))*Double(count+1)+1e-8))))
    }
}

enum TileRules {
    static let tileHeight = 0.225
    static let speed = 0.55
    static let hitY = 0.72

    static func center(_ note: Note, at time: Double) -> Double {
        hitY + (time-note.time)*note.scrollSpeed
    }
    static func top(_ note: Note, at time: Double) -> Double {
        center(note, at:time)-note.height/2-note.hold*note.scrollSpeed
    }
    static func bottom(_ note: Note, at time: Double) -> Double {
        center(note, at:time)+note.height/2
    }
    static func contains(_ note: Note, at time: Double, y: Double) -> Bool {
        y >= max(0,top(note,at:time)) && y <= min(1,bottom(note,at:time))
    }
    static func xCenter(_ note: Note, at time: Double, y: Double) -> Double {
        let span = max(0.001,bottom(note,at:time)-top(note,at:time))
        let fraction = min(1,max(0,(bottom(note,at:time)-y)/span))
        return (Double(note.lane)+0.5+pathOffset(note,fraction:fraction))/4
    }
    static func pathOffset(_ note: Note, fraction: Double) -> Double {
        let path = note.pathOffsets
        let u = min(1,max(0,fraction))*Double(path.count-1)
        let i = min(path.count-2,Int(u))
        return path[i]+(path[i+1]-path[i])*(u-Double(i))
    }
    static func contains(_ note: Note, at time: Double, x: Double, y: Double) -> Bool {
        contains(note,at:time,y:y) && abs(x-xCenter(note,at:time,y:y)) <= 0.125
    }
    // Touches must stay on the original moving hold, including slides.
    // Small numerical tolerance at the edges avoids false release at the
    // exact tail frame. Outside the board is always invalid.
    static func holdContact(_ note:Note,at time:Double,x:Double,y:Double)->Bool{
        guard note.hold>0,x.isFinite,y.isFinite,time.isFinite,
              x>=0,x<=1,y>=0,y<=1 else{return false}
        let epsilon=0.004
        return y>=top(note,at:time)-epsilon && y<=bottom(note,at:time)+epsilon &&
            abs(x-xCenter(note,at:time,y:y))<=0.125+epsilon
    }
    static func expired(_ note: Note, at time: Double) -> Bool {
        top(note,at:time) >= 1
    }
    static func visible(_ notes: [Note], at time: Double) -> ArraySlice<Note> {
        // Chart holds span at most two beats (1.3 s); allow a conservative 3s margin.
        let lower = time - 8.0
        let upper = time + 8.0
        func bound(_ value: Double) -> Int {
            var lo = 0, hi = notes.count
            while lo < hi {
                let mid = (lo+hi)/2
                if notes[mid].time < value { lo = mid+1 } else { hi = mid }
            }
            return lo
        }
        return notes[bound(lower)..<bound(upper)]
    }
    static func chart(_ analysis: MusicAnalysis, duration: Double, difficulty: Difficulty = .normal, engine: ChartEngine = .classic) -> [Note] {
        switch engine {
        case .classic:return generateChart(analysis,duration:duration,difficulty:difficulty,adaptive:false)
        case .adaptive:return generateChart(analysis,duration:duration,difficulty:difficulty,adaptive:true)
        case .phonon:
            #if canImport(CPhonon)
            return analysis.phonon.map{PhononCharts.generate($0,duration:duration,difficulty:difficulty)} ?? []
            #else
            return []
            #endif
        }
    }
    // Both engines consume MusicAnalysis directly. The adaptive path selects
    // events and sustained phrases independently before lane balancing.
    private static func generateChart(_ analysis: MusicAnalysis, duration: Double, difficulty: Difficulty,adaptive:Bool) -> [Note] {
        guard duration.isFinite, duration > 0 else { return [] }
        let end = max(0.01,duration-0.06)
        let gap = difficulty.minimumGap
        let all = analysis.events.filter { $0.time.isFinite && $0.time >= 0 && $0.time <= end }.sorted { $0.time < $1.time }
        guard !all.isEmpty else { return [] }
        func priority(_ event: MusicEvent) -> Double {
            if adaptive{return event.strength*0.88+event.beatWeight*0.18+event.high*0.10+event.bass*0.06}
            return event.strength + event.beatWeight*(difficulty == .easy ? 0.22:0.10) + event.bass*0.08
        }
        var candidates = all.filter { priority($0) >= difficulty.onsetThreshold*(adaptive ? 0.94:1) }
        if candidates.isEmpty, let strongest = all.max(by:{priority($0)<priority($1)}) { candidates = [strongest] }

        // Keep real onset timestamps. Pick the strongest nearby event only
        // when two tiles would overlap, using a tighter gap at higher levels.
        var selected: [MusicEvent] = []
        var i = 0
        while i < candidates.count {
            let first = candidates[i].time
            var best = i, j = i+1
            while j<candidates.count && candidates[j].time-first<gap {
                if priority(candidates[j]) > priority(candidates[best])+0.07 { best=j }
                j+=1
            }
            let event = candidates[best]
            selected.append(event)
            i = best+1
            while i<candidates.count && candidates[i].time-event.time<gap { i+=1 }
        }

        var notes: [Note] = []
        var previousLanes = Set<Int>()
        var lastHoldEnd = -100.0
        var lastPairTime = -100.0
        var lastDoubleHold = -100.0
        var lastDoubleZig = -100.0
        var previousWasPair = false
        var previousDoubleHold = false
        var doubleSeries = 0
        var shortRows = 10
        var row = 0
        func laneHint(_ e: MusicEvent) -> Int {
            if e.pitch > 0 {
                return min(3,max(0,Int(log2(max(110,e.pitch)/110))))
            }
            return e.bass > e.high ? 0:3
        }
        // A slide path comes from the sustained note's measured pitch
        // contour, or the real pitched attacks inside the same held phrase.
        func contour(_ e: MusicEvent, hold: Double) -> [Double] {
            guard hold >= 0.48 else { return [] }
            var p = e.motion
            if p.count < 2 {
                let phrase = MusicalEventRange.closed(all,from:e.time,through:e.time+hold)
                    .filter { $0.pitch>0 && $0.strength>=0.18 }
                if phrase.count>=2 {
                    let step = max(1,phrase.count/5)
                    let pitches = stride(from:0,to:phrase.count,by:step).prefix(5).map { phrase[$0].pitch }
                    let offsets = pitches.map { 12*log2($0/max(1,pitches[0])) }
                    let span = offsets.map{abs($0)}.max() ?? 0
                    if span>=2 { p=offsets.map{$0/span} }
                }
            }
            guard p.count>=2, p.allSatisfy({$0.isFinite}) else { return [] }
            // Quantize bends to actual lane offsets; don't create invented
            // zigzags from a constant pitch. Remove stationary duplicate points.
            let origin = p[0]
            let span = p.map{abs($0-origin)}.max() ?? 0
            guard span>0.24 else { return [] }
            var result: [Double] = [0]
            for value in p.dropFirst() {
                let q = ((value-origin)/span).rounded()
                if q != result.last { result.append(q) }
            }
            return result.count>=2 ? result : []
        }
        func path(_ motion: [Double], lanes: [Int]) -> [Double] {
            guard difficulty != .easy, motion.count>=2 else { return [] }
            for sign in [1.0,-1.0] {
                let p = motion.map { $0*sign }
                if lanes.allSatisfy({ lane in p.allSatisfy { Double(lane)+$0 >= 0 && Double(lane)+$0 <= 3 } }) {
                    return p
                }
            }
            // A two-lane pair can only move together within its free adjacent
            // lanes. Preserve actual pitch turns using the magnitude contour.
            if lanes.count==2 {
                for sign in [1.0,-1.0] {
                    let p = motion.map { abs($0)*sign }
                    if p.contains(where:{$0 != 0}) && lanes.allSatisfy({ lane in p.allSatisfy { Double(lane)+$0 >= 0 && Double(lane)+$0 <= 3 } }) { return p }
                }
            }
            return []
        }
        while row<selected.count {
            let e = selected[row]
            let time = e.time
            var hold = 0.0
            var next = row+1
            // Holds only follow actual sustained tonal material. Preserve
            // strong attacks; a few weak onsets may be covered by the hold.
            let holdGap = adaptive ? (difficulty == .expert ? 3.1:3.8) : (difficulty == .expert ? 3.8 : 4.5)
            // A sustained melody may run over drum attacks. Let the player
            // hold through the first portion instead of turning every drum into a tap.
            // A second real sustained accent can extend a paired-hold
            // phrase. At most two paired rows, then return to ordinary taps.
            let continuePairPhrase = previousDoubleHold && doubleSeries<2 &&
                e.sustain>=0.55 && e.layered>=0.75 && e.strength>=0.66 &&
                time-lastHoldEnd<=1.4
            if e.sustain>=0.34 && e.strength>=0.30 &&
                ((shortRows>=5 && time-lastHoldEnd>=holdGap) || continuePairPhrase) {
                let desired = min(e.sustain,2.4,max(0,end-time))
                var stop = next
                while stop<selected.count && selected[stop].time<time+desired+gap {
                    let following = selected[stop]
                    let elapsed = following.time-time
                    // Preserve the next very strong musical accent once a
                    // meaningful hold is already possible.
                    // Preserve a second sustained layered attack as a new
                    // paired hold rather than swallowing it inside the first.
                    let nextHoldAccent = following.sustain >= 0.55 &&
                        following.layered >= 0.75 && following.strength >= 0.66
                    if elapsed >= 0.48+gap &&
                        (nextHoldAccent || (following.strength >= (adaptive ? 0.78:0.88) && following.beatWeight >= (adaptive ? 0.45:0.65))) { break }
                    stop+=1
                }
                let limit = stop<selected.count ? selected[stop].time-time-gap : end-time
                let available = min(desired,max(0,limit))
                if available>=0.32 { hold=available; next=stop }
            }
            let motion = contour(e,hold:hold)
            let canPair = !previousWasPair && e.layered>=difficulty.pairThreshold && e.strength>=0.72 &&
                time-lastPairTime >= (difficulty == .expert ? 0.85 : difficulty == .hard ? 1.4 : 2.4)
            let holdLayer = difficulty == .easy ? 0.88 : difficulty == .normal ? 0.76 : 0.66
            let doubleHold = hold>=0.45 && ((canPair && e.layered>=holdLayer && time-lastDoubleHold>=10) || continuePairPhrase)
            var lanes: [Int] = []
            let hint = laneHint(e)
            let choices = (0..<4).filter { !previousLanes.contains($0) }
            let available = choices.isEmpty ? Array(0..<4):choices
            if (canPair && hold==0) || doubleHold {
                let options = [[0,2],[1,3]].filter { previousLanes.isDisjoint(with:$0) }
                if let pair = options.min(by:{ lhs,rhs in
                    let l = min(abs(lhs[0]-hint),abs(lhs[1]-hint))
                    let r = min(abs(rhs[0]-hint),abs(rhs[1]-hint))
                    if l != r { return l<r }
                    let lp = path(motion,lanes:lhs).isEmpty
                    let rp = path(motion,lanes:rhs).isEmpty
                    if lp != rp { return !lp }
                    return abs(lhs[1]-lhs[0])>abs(rhs[1]-rhs[0])
                }) { lanes=pair; lastPairTime=time }
            }
            if lanes.isEmpty {
                // Use the detected register to choose a lane, but don't repeat
                // the previous row's lanes. No random pattern scheduling.
                let usable = available.filter { hold<0.48 || motion.isEmpty || !path(motion,lanes:[$0]).isEmpty }
                let pool = usable.isEmpty ? available : usable
                lanes=[pool.min(by:{abs($0-hint)<abs($1-hint)}) ?? 0]
            }
            var bends: [Double] = []
            if hold>=0.48 {
                bends=path(motion,lanes:lanes)
                // Keep double slides rare and long enough for both fingers.
                if lanes.count==2 && (hold<0.8 || time-lastDoubleZig<18) { bends=[] }
            }
            for lane in lanes {
                notes.append(Note(id:notes.count,time:time,lane:lane,hold:hold,chord:lanes.count==2,
                                  slide:0,scrollSpeed:difficulty.scrollSpeed,bends:bends,height:difficulty.noteHeight))
            }
            if hold>0 {
                lastHoldEnd=time+hold; shortRows=0
                if lanes.count==2 {
                    lastDoubleHold=time
                    if bends.count>1 { lastDoubleZig=time }
                }
            } else { shortRows+=1 }
            let pairedHold = hold>0 && lanes.count==2
            doubleSeries = pairedHold ? (previousDoubleHold ? doubleSeries+1:1) : 0
            previousDoubleHold = pairedHold
            previousLanes=Set(lanes)
            previousWasPair = lanes.count == 2
            row=next
        }
        return adaptive ? balancedChart(notes):notes
    }
    // Engine II balances its own selected musical rows.
    // Moving holds are drawn only from measured pitch contours.
    // Budget limits are upper bounds, not probabilities or synthetic patterns.
    static func balancedChart(_ original:[Note]) -> [Note] {
        let rows=Dictionary(grouping:original,by:{$0.time}).sorted{$0.key<$1.key}
        let holdRows=rows.filter{$0.value.first?.hold ?? 0 > 0}.count
        let diagonalBudget=Int(Double(holdRows)*0.08)
        let zigBudget=Int(Double(holdRows)*0.20)
        let pairedHoldBudget=Int(Double(holdRows)*0.05)
        let pairedZigBudget=Int(Double(holdRows)*0.02)
        var diagonalCount=0,zigCount=0,pairedHoldCount=0,pairedZigCount=0
        // Prefer the longest real sustained phrases for the limited slides.
        let longRows=rows.filter{($0.value.first?.hold ?? 0)>0}.sorted{
            let a=$0.value[0].hold,b=$1.value[0].hold
            return a == b ? $0.key<$1.key:a>b
        }
        let allowedPairZigs=Set(longRows.filter{$0.value.count==2 && $0.value[0].bends.count>2}.prefix(pairedZigBudget).map{$0.key})
        let allowedPairs=Set(longRows.filter{$0.value.count==2 && !allowedPairZigs.contains($0.key)}.prefix(pairedHoldBudget).map{$0.key})
        let allowedZigs=Set(longRows.filter{$0.value[0].bends.count>2 && !allowedPairZigs.contains($0.key) && !allowedPairs.contains($0.key)}.prefix(zigBudget).map{$0.key})
        let allowedDiagonals=Set(longRows.filter{$0.value[0].isSlide && $0.value[0].pathOffsets.count==2 && !allowedPairs.contains($0.key)}.prefix(diagonalBudget).map{$0.key})
        var counts=[0,0,0,0]
        var recent:[(Double,Int)]=[]
        var recentCounts=[0,0,0,0]
        var previous=Set<Int>()
        var output:[Note]=[]
        for row in rows {
            let time=row.key
            guard let first=row.value.first else{continue}
            while let head=recent.first,time-head.0>8 {
                recentCounts[head.1]-=1
                recent.removeFirst()
            }
            var paired=row.value.count==2
            var motion=first.isSlide ? first.pathOffsets:[]
            if first.hold>0 {
                if allowedPairZigs.contains(time) && pairedZigCount<pairedZigBudget{
                    pairedZigCount+=1
                }else if allowedPairs.contains(time) && pairedHoldCount<pairedHoldBudget{
                    pairedHoldCount+=1;motion=[]
                }else{
                    paired=false
                    if allowedZigs.contains(time) && zigCount<zigBudget{zigCount+=1}
                    else if allowedDiagonals.contains(time) && diagonalCount<diagonalBudget{diagonalCount+=1}
                    else{motion=[]}
                }
            }
            // Never repeat a preceding lane or use adjacent simultaneous keys.
            let candidates=paired ? [[0,2],[1,3]] : (0..<4).map{[$0]}
            var choices=candidates.filter{previous.isDisjoint(with:$0)}
            // A rebalanced single may occupy one lane from each legal pair.
            // If no pair fits, retain the attack as a single instead.
            if choices.isEmpty{
                paired=false
                choices=(0..<4).filter{!previous.contains($0)}.map{[$0]}
            }
            func cost(_ lanes:[Int])->Double{
                var projected=counts
                var window=recentCounts
                for lane in lanes{projected[lane]+=1;window[lane]+=1}
                let hand=abs((projected[0]+projected[1])-(projected[2]+projected[3]))
                let localHand=abs((window[0]+window[1])-(window[2]+window[3]))
                let spread=(projected.max() ?? 0)-(projected.min() ?? 0)
                let localSpread=(window.max() ?? 0)-(window.min() ?? 0)
                let register=lanes.map{abs($0-first.lane)}.min() ?? 0
                return Double(hand)*5+Double(spread)*3+Double(localHand)*3+Double(localSpread)*2+Double(register)*0.65
            }
            let lanes=choices.min{a,b in
                let l=cost(a),r=cost(b)
                return l == r ? a.lexicographicallyPrecedes(b):l<r
            } ?? [0]
            var bends:[Double]=[]
            if !motion.isEmpty{
                for sign in [1.0,-1.0] {
                    let path=motion.map{$0*sign}
                    if lanes.allSatisfy({lane in path.allSatisfy{Double(lane)+$0>=0 && Double(lane)+$0<=3}}){
                        bends=path;break
                    }
                }
            }
            for lane in lanes {
                output.append(Note(id:output.count,time:time,lane:lane,hold:first.hold,chord:lanes.count==2,slide:0,scrollSpeed:first.scrollSpeed,bends:bends,height:first.height))
                counts[lane]+=1;recentCounts[lane]+=1;recent.append((time,lane))
            }
            previous=Set(lanes)
        }
        return output
    }
    static func partner(of note: Note, in notes: [Note]) -> Note? {
        guard note.chord else { return nil }
        for index in [note.id-1,note.id+1] where notes.indices.contains(index) {
            let other = notes[index]
            if other.chord && other.time == note.time && abs(other.lane-note.lane) == 2 { return other }
        }
        return nil
    }
}

// Continuous monotonic visual clock anchored to audio, not the quantized
// position samples delivered by AVAudioPlayer on individual display frames.
struct SmoothSongClock {
    private var lastHost: Double = 0
    private var value: Double = 0
    mutating func reset(audio: Double, host: Double) {
        value = audio; lastHost = host
    }
    mutating func advance(audio: Double, host: Double, rate: Double = 1) -> Double {
        let dt = max(0,host-lastHost)
        lastHost = host
        let predicted = value+dt*rate
        let error = audio-predicted
        if abs(error) > 0.22 { value = max(value,audio); return value }
        let correction = min(dt*rate*0.10,max(-dt*rate*0.10,error*0.045))
        value = max(value,predicted+correction)
        return value
    }
}
