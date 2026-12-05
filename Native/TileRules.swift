import Foundation

enum Difficulty: String, CaseIterable, Identifiable {
    case easy = "Easy", normal = "Normal", hard = "Hard", expert = "Expert"
    var id: String { rawValue }
    var scrollSpeed: Double {
        switch self {
        case .easy: return 0.43
        case .normal: return 0.55
        case .hard: return 0.73
        case .expert: return 1.0
        }
    }
    var beatFactor: Double {
        switch self {
        case .easy: return 1.36
        case .normal: return 1
        case .hard: return 0.75
        case .expert: return 0.54
        }
    }
    var minimumGap: Double { max(0.24, 0.242 / scrollSpeed) }
    var pairInterval: Int {
        switch self {
        case .easy: return 29
        case .normal: return 17
        case .hard: return 13
        case .expert: return 9
        }
    }
}

struct Note: Identifiable {
    let id: Int
    let time: Double
    let lane: Int
    var hold: Double = 0
    var chord: Bool = false
    var slide: Int = 0
    var scrollSpeed: Double = 0.55
    // Relative lane offsets, ordered from bottom to top.
    var bends: [Double] = []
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
    static let minimumGap = 0.45
    static let hitY = 0.72

    static func center(_ note: Note, at time: Double) -> Double {
        hitY + (time-note.time)*note.scrollSpeed
    }
    static func top(_ note: Note, at time: Double) -> Double {
        center(note, at:time)-tileHeight/2-note.hold*note.scrollSpeed
    }
    static func bottom(_ note: Note, at time: Double) -> Double {
        center(note, at:time)+tileHeight/2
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
    static func chart(_ raw: [Note], duration: Double, difficulty: Difficulty = .normal) -> [Note] {
        guard duration.isFinite, duration > 0 else { return [] }
        // Constant scroll velocity. Quantize to a single beat grid for the
        // entire song, so the distance between rows never fluctuates.
        let sorted = raw.map(\.time).filter { $0.isFinite && $0 >= 0 && $0 < duration }.sorted()
        let intervals = zip(sorted.dropFirst(), sorted).map { $0.0-$0.1 }.filter { $0 >= 0.18 && $0 <= 1.0 }
        let median = intervals.sorted()
        var beat = median.isEmpty ? 0.50 : median[median.count/2]
        while beat < minimumGap { beat *= 2 }
        beat = min(0.65,max(minimumGap,beat))
        beat = max(difficulty.minimumGap,beat*difficulty.beatFactor)
        let end = max(0.01,duration-0.18)
        let first = min(0.35,end*0.5)
        var result: [Note] = []
        var time = first
        var slot = 0
        var previousLanes = Set<Int>()
        var lastSingle: Int? = nil
        var lastPairSlot = -20
        var holdCount = 0
        // Keep taps dominant by scheduling holds on sparse, independent cooldowns.
        let doubleGap = difficulty == .easy ? 76 : difficulty == .normal ? 64 : difficulty == .hard ? 54 : 46
        let singleGap = difficulty == .easy ? 20 : difficulty == .normal ? 17 : difficulty == .hard ? 15 : 13
        var nextDoubleHoldSlot = 22
        var nextSingleHoldSlot = 9
        var seriesLeft = 0
        var doubleRows = 0
        var doubleGroups = 0
        while time <= end {
            let wantsPair = slot >= 4 && slot-lastPairSlot >= difficulty.pairInterval-3 && slot % difficulty.pairInterval == 6
            let pairs = [[0,2],[1,3]].filter { previousLanes.isDisjoint(with:$0) }
            if slot >= nextDoubleHoldSlot || seriesLeft > 0 {
                let allPairs = [[0,2],[1,3],[0,1],[2,3],[1,2],[0,3]].filter { previousLanes.isDisjoint(with:$0) }
                if !allPairs.isEmpty && time+beat*2+0.9 < duration {
                    if seriesLeft == 0 {
                        doubleGroups += 1
                        // A short two-row sequence is an occasional accent, not the default.
                        seriesLeft = doubleGroups % 3 == 0 ? 2 : 1
                    }
                    let zig = difficulty != .easy && doubleRows % 4 == 1 && !pairs.isEmpty
                    let pair = zig ? pairs[0] : allPairs[doubleRows % allPairs.count]
                    let desired = zig ? 3 : (doubleRows%7 == 5 ? 4 : 2)
                    let slots = time+Double(desired-1)*beat+0.18 <= end ? desired : 2
                    let hold = Double(slots-1)*beat
                    let direction = pair[1] == 3 ? -1 : 1
                    let bends: [Double] = zig ? [0,Double(direction),0,Double(direction),0] : []
                    for lane in pair {
                        result.append(Note(id:result.count,time:time,lane:lane,hold:hold,chord:true,slide:zig ? direction : 0,scrollSpeed:difficulty.scrollSpeed,bends:bends))
                    }
                    previousLanes = Set(pair)
                    lastSingle = nil
                    lastPairSlot = slot
                    doubleRows += 1
                    seriesLeft -= 1
                    time += Double(slots)*beat
                    slot += slots
                    if seriesLeft == 0 {
                        nextDoubleHoldSlot = slot + doubleGap
                        nextSingleHoldSlot = max(nextSingleHoldSlot,slot+8)
                    }
                    continue
                }
            }
            if wantsPair, !pairs.isEmpty {
                let pair = pairs[(slot / difficulty.pairInterval) % pairs.count]
                for lane in pair {
                    result.append(Note(id:result.count,time:time,lane:lane,hold:0,chord:true,scrollSpeed:difficulty.scrollSpeed))
                }
                previousLanes = Set(pair)
                lastSingle = nil
                lastPairSlot = slot
                time += beat
                slot += 1
                continue
            }
            var choices = (0..<4).filter { !previousLanes.contains($0) && $0 != lastSingle }
            if choices.isEmpty { choices = (0..<4).filter { !previousLanes.contains($0) } }
            let lane = choices.isEmpty ? 0 : choices[(slot * 7 + slot / 3) % choices.count]
            let wantsHold = slot >= nextSingleHoldSlot && slot+7 < nextDoubleHoldSlot
            let desired = holdCount%9 == 7 ? 5 : (holdCount%3 == 1 ? 3 : 2)
            let slots = wantsHold && time+Double(desired-1)*beat+0.9 < duration ? desired : 1
            let hold = Double(slots-1)*beat
            if time+hold > end { break }
            var slide = 0
            var bends: [Double] = []
            if hold > 0 {
                holdCount += 1
                nextSingleHoldSlot = slot + slots + singleGap
                if difficulty != .easy && holdCount % (difficulty == .expert ? 4 : 5) == 2 {
                    slide = lane == 0 ? 1 : lane == 3 ? -1 : (slot % 2 == 0 ? 1 : -1)
                    if slots >= 3 { bends = [0,Double(slide),0,Double(slide)] }
                }
            }
            result.append(Note(id:result.count,time:time,lane:lane,hold:hold,slide:slide,scrollSpeed:difficulty.scrollSpeed,bends:bends))
            lastSingle = previousLanes.count == 1 ? previousLanes.first : nil
            previousLanes = [lane]
            time += Double(slots)*beat
            slot += slots
        }
        return result
    }
    static func partner(of note: Note, in notes: [Note]) -> Note? {
        guard note.chord else { return nil }
        for index in [note.id-1,note.id+1] where notes.indices.contains(index) {
            let other = notes[index]
            if other.chord && other.time == note.time && other.lane != note.lane { return other }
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
