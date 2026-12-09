import Foundation

struct MusicEvent: Codable {
    let time: Double
    let strength: Double
    var bass: Double = 0
    var high: Double = 0
    var layered: Double = 0
    var sustain: Double = 0
    var pitch: Double = 0
    var motion: [Double] = []
    var beatWeight: Double = 0
}

struct MusicAnalysis: Codable {
    let events: [MusicEvent]
    let bpm: Double?
    var phonon: PhononEventMap? = nil
    // Optional for backward-compatible decoding of older song caches.
    var vocalColorAccents: [Double]? = nil
    var vocalColorLevels: [Double]? = nil
}

// The caller supplies events already sorted by finite timestamps.
// Inclusive bounds intentionally match the previous full-array filter.
enum MusicalEventRange {
    static func closed(_ events:[MusicEvent],from:Double,through:Double)->ArraySlice<MusicEvent>{
        func bound(_ value:Double,upper:Bool)->Int{
            var lo=0,hi=events.count
            while lo<hi {
                let mid=lo+(hi-lo)/2
                if events[mid].time<value || (upper && events[mid].time==value){lo=mid+1}else{hi=mid}
            }
            return lo
        }
        guard from<=through else{return events[0..<0]}
        return events[bound(from,upper:false)..<bound(through,upper:true)]
    }
}

// Offline multiband spectral-flux onset detection. No cloud service or random chart.
enum MusicAnalyzer {
    static let cacheVersion = 2
    private struct Frame {
        var energy: Double = 0
        var low: Double = 0
        var mid: Double = 0
        var high: Double = 0
        var pitch: Double = 0
        var tonal: Double = 0
    }

    private struct FFT {
        let n: Int
        let reversed: [Int]
        let cosine: [Double]
        let sine: [Double]
        let window: [Double]
        init(_ size: Int) {
            n = size
            var bits = 0, m = size
            while m > 1 { bits += 1; m /= 2 }
            reversed = (0..<size).map { value in
                var x = value, y = 0
                for _ in 0..<bits { y = (y << 1) | (x & 1); x >>= 1 }
                return y
            }
            cosine = (0..<(size/2)).map { cos(-2 * Double.pi * Double($0)/Double(size)) }
            sine = (0..<(size/2)).map { sin(-2 * Double.pi * Double($0)/Double(size)) }
            window = (0..<size).map { 0.5-0.5*cos(2 * Double.pi * Double($0)/Double(size-1)) }
        }
        func transform(_ samples: [Float], center: Int, real: inout [Double], imag: inout [Double]) {
            for i in 0..<n {
                let j = center-n/2+i
                let v = samples.indices.contains(j) ? Double(samples[j]) : 0
                real[reversed[i]] = v*window[i]
                imag[reversed[i]] = 0
            }
            var length = 2
            while length <= n {
                let half = length/2
                let stride = n/length
                for start in Swift.stride(from:0,to:n,by:length) {
                    for j in 0..<half {
                        let k = j*stride
                        let a = start+j, b = a+half
                        let tr = cosine[k]*real[b]-sine[k]*imag[b]
                        let ti = sine[k]*real[b]+cosine[k]*imag[b]
                        let ar = real[a], ai = imag[a]
                        real[a] = ar+tr; imag[a] = ai+ti
                        real[b] = ar-tr; imag[b] = ai-ti
                    }
                }
                length *= 2
            }
        }
    }

    private static func percentile(_ values: [Double], _ q: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[min(sorted.count-1,max(0,Int(Double(sorted.count-1)*q)))]
    }
    private static func unit(_ x: Double) -> Double { min(1,max(0,x)) }

    static func analyze(_ samples: [Float], sampleRate: Double, progress: ((Double)->Void)? = nil) -> MusicAnalysis {
        var sent=false
        return (try? analyzeStreaming(sampleCount:samples.count,sampleRate:sampleRate,nextChunk:{
            if sent{return []};sent=true;return samples
        },progress:progress)) ?? MusicAnalysis(events:[],bpm:nil)
    }
    static func analyzeStreaming(sampleCount:Int,sampleRate:Double,nextChunk:() throws -> [Float],
                                 checkCancellation:() throws -> Void = {},progress:((Double)->Void)?=nil) throws -> MusicAnalysis {
        try checkCancellation()
        guard sampleRate.isFinite,sampleRate>1000,sampleCount>0 else{return MusicAnalysis(events:[],bpm:nil)}
        let n = 2048
        let hop = max(1,Int(sampleRate*0.012))
        let dt = Double(hop)/sampleRate
        let fft = FFT(n)
        let expectedFrames=(sampleCount-1)/hop+1
        var pending:[Float]=[]
        var base=0,received=0
        var eof=false
        var real = Array(repeating:0.0,count:n)
        var imag = real
        var previous = Array(repeating:0.0,count:n/2)
        var frames: [Frame] = []
        frames.reserveCapacity(expectedFrames)
        let hz = sampleRate/Double(n)
        let lowEnd = max(2,Int(180/hz))
        let midEnd = max(lowEnd+1,Int(2200/hz))
        let upper = min(n/2-1,Int(9000/hz))
        let pitchLo = max(2,Int(120/hz))
        let pitchHi = min(upper,Int(1800/hz))
        for i in 0..<expectedFrames {
            if i%64==0{try checkCancellation()}
            let center=i*hop
            let discard=max(0,center-n/2-base)
            if discard>=8192 && discard<=pending.count {pending.removeFirst(discard);base+=discard}
            while !eof && received<center+n/2 {
                let chunk=try nextChunk()
                if chunk.isEmpty {eof=true;break}
                pending.append(contentsOf:chunk);received+=chunk.count
            }
            if eof && center>=received{break}
            fft.transform(pending,center:center-base,real:&real,imag:&imag)
            var lo = 0.0, mid = 0.0, hi = 0.0, energy = 0.0
            var pitchPeak = 0.0, pitchBin = 0, tonalTotal = 0.0
            if upper > 1 {
                for k in 1...upper {
                    let power = (real[k]*real[k]+imag[k]*imag[k])/Double(n*n)
                    energy += power
                    let value = log1p(power*24000)
                    let diff = max(0,value-previous[k])
                    previous[k] = value
                    if k <= lowEnd { lo += diff }
                    else if k <= midEnd { mid += diff }
                    else { hi += diff }
                    if k >= pitchLo && k <= pitchHi {
                        tonalTotal += power
                        if power > pitchPeak { pitchPeak = power; pitchBin = k }
                    }
                }
            }
            lo /= Double(max(1,lowEnd))
            mid /= Double(max(1,midEnd-lowEnd))
            hi /= Double(max(1,upper-midEnd))
            frames.append(Frame(energy:sqrt(energy),low:lo,mid:mid,high:hi,
                                pitch:Double(pitchBin)*hz,tonal:pitchPeak/max(1e-12,tonalTotal)))
            if i%256==0 { progress?(Double(i)/Double(expectedFrames)*0.82) }
        }
        try checkCancellation()
        let count=frames.count
        progress?(0.84)
        let maxEnergy = frames.map(\.energy).max() ?? 0
        guard maxEnergy > 0.00005, count > 0 else { return MusicAnalysis(events:[],bpm:nil) }
        // Normalize separate frequency bands, so quiet hi-hat attacks remain detectable.
        let lowScale = max(0.00001,percentile(frames.map(\.low).filter{$0>0.00001},0.95))
        let midScale = max(0.00001,percentile(frames.map(\.mid).filter{$0>0.00001},0.95))
        let highScale = max(0.00001,percentile(frames.map(\.high).filter{$0>0.00001},0.95))
        var signal = [Double]()
        signal.reserveCapacity(count)
        for f in frames {
            let lo = min(3,f.low/lowScale), mid = min(3,f.mid/midScale), hi = min(3,f.high/highScale)
            signal.append(max(lo*0.85,mid,hi*0.9)+(lo+mid+hi)*0.22)
        }
        var prefix = [0.0]
        for v in signal { prefix.append(prefix.last!+v) }
        let radius = max(4,Int(0.30/dt))
        let energyFloor = max(0.00005,maxEnergy*0.008)
        let peakRadius = max(1,Int(0.035/dt))
        var peaks: [Int] = []
        for i in 0..<count {
            if i%256==0{try checkCancellation()}
            guard frames[i].energy >= energyFloor else { continue }
            let a = max(0,i-radius), b = min(count-1,i+radius)
            let local = (prefix[b+1]-prefix[a])/Double(b-a+1)
            let v = signal[i]
            guard v >= max(0.12,local*1.35+0.035) else { continue }
            let start = max(0,i-peakRadius), end = min(count-1,i+peakRadius)
            if (start...end).contains(where:{ signal[$0]>v || (signal[$0]==v && $0<i) }) { continue }
            if let last = peaks.last, Double(i-last)*dt < 0.065 {
                if v > signal[last] { peaks[peaks.count-1] = i }
            } else { peaks.append(i) }
        }
        if peaks.isEmpty, let first = frames.firstIndex(where:{$0.energy>energyFloor}) { peaks = [first] }

        // Approximate tempo by autocorrelation of the onset impulse train; never
        // insert notes merely because an estimated beat falls at that time.
        var bpm: Double? = nil
        var beatPeriod: Double? = nil
        var phase = 0.0
        if peaks.count >= 6 {
            var pulse = Array(repeating:0.0,count:count)
            for i in peaks { pulse[i] = min(3,signal[i]) }
            let baseEnergy = pulse.reduce(0) { $0+$1*$1 }
            var best = 0.0, bestLag = 0
            let minLag = max(1,Int(0.30/dt)), maxLag = min(count-1,Int(0.95/dt))
            if minLag <= maxLag && baseEnergy > 0 {
                for lag in minLag...maxLag {
                    try checkCancellation()
                    var corr = 0.0
                    for i in peaks where i>=lag {
                        let j = i-lag
                        let near = max(pulse[j],j>0 ? pulse[j-1]*0.7:0,j+1<count ? pulse[j+1]*0.7:0)
                        corr += pulse[i]*near
                    }
                    let preferred = 1-0.13*abs(Double(lag)*dt-0.50)/0.50
                    let value = corr/baseEnergy*preferred
                    if value > best { best = value; bestLag = lag }
                }
            }
            if best >= 0.16 && bestLag > 0 {
                let period = Double(bestLag)*dt
                beatPeriod = period
                bpm = 60/period
                var sx = 0.0, sy = 0.0
                for i in peaks {
                    let angle = Double(i)*dt/period*2*Double.pi
                    sx += cos(angle)*pulse[i]; sy += sin(angle)*pulse[i]
                }
                phase = atan2(sy,sx)/(2*Double.pi)*period
            }
        }

        let reference = max(0.2,percentile(peaks.map{signal[$0]},0.9))
        var events: [MusicEvent] = []
        for (index,i) in peaks.enumerated() {
            if index%64==0{try checkCancellation()}
            let f = frames[i]
            let time = max(0,Double(i)*dt)
            let a = max(0,i-2), b = min(count-1,i+2)
            let bass = unit((frames[a...b].map(\.low).max() ?? 0)/lowScale/1.5)
            let middle = unit((frames[a...b].map(\.mid).max() ?? 0)/midScale/1.5)
            let high = unit((frames[a...b].map(\.high).max() ?? 0)/highScale/1.5)
            let strength = unit(signal[i]/reference)
            let layers = min(bass,max(middle,high))
            var beatWeight = 0.0
            if let period = beatPeriod {
                let cycles = (time-phase)/period
                let d = abs(cycles-cycles.rounded())*period
                beatWeight = exp(-d*d/0.004)
            }
            // Sustained, tonal signal and pitch contour after an attack.
            // This is a conservative polyphonic heuristic, not stem separation.
            let begin = min(count-1,i+max(1,Int(0.075/dt)))
            let limit = min(count-1,i+Int(2.4/dt))
            let initial = frames[begin]
            var tail = begin
            var pitches: [Double] = []
            // Find tonal energy shortly after the attack, allowing a brief
            // interruption from a kick or snare rather than cutting the hold.
            let lookEnd = min(limit,begin+Int(0.12/dt))
            if let anchor = (begin...lookEnd).first(where:{ frames[$0].tonal>=0.075 && frames[$0].pitch>0 && frames[$0].energy>=energyFloor }) {
                let minimum = max(energyFloor,frames[anchor].energy*0.16)
                let tolerated = max(2,Int(0.095/dt))
                var bad = 0
                for j in anchor...limit {
                    let g = frames[j]
                    if g.energy >= minimum && g.tonal >= 0.055 && g.pitch > 0 {
                        tail = j; bad = 0; pitches.append(g.pitch)
                    } else {
                        bad += 1
                        if bad > tolerated { break }
                    }
                }
            }
            var sustain = tail>begin ? Double(tail-i)*dt : 0
            if sustain < 0.34 { sustain = 0 }
            var motion: [Double] = []
            if sustain >= 0.65 && pitches.count >= 8 {
                let chunks = min(5,max(2,Int(sustain/0.26)))
                var pitchPath: [Double] = []
                for j in 0..<chunks {
                    let start = j*pitches.count/chunks, end = max(start+1,(j+1)*pitches.count/chunks)
                    pitchPath.append(percentile(Array(pitches[start..<end]),0.5))
                }
                let base = max(1,pitchPath[0])
                let offsets = pitchPath.map { 12*log2(max(1,$0)/base) }
                let span = offsets.map { abs($0) }.max() ?? 0
                if span >= 2.0 {
                    motion = offsets.map { min(1,max(-1,$0/span)) }
                    if motion.dropFirst().allSatisfy({abs($0)<0.25}) { motion = [] }
                }
            }
            events.append(MusicEvent(time:time,strength:strength,bass:bass,high:high,layered:layers,
                                     sustain:sustain,pitch:f.pitch>0 ? f.pitch:initial.pitch,
                                     motion:motion,beatWeight:beatWeight))
            if index%128==0 { progress?(0.85+0.14*Double(index)/Double(max(1,peaks.count))) }
        }
        try checkCancellation()
        progress?(1)
        return MusicAnalysis(events:events,bpm:bpm)
    }
}


// A seekable, deterministic motion score. All timestamps are in source-audio
// seconds; no display-link timer or artificial BPM drives gameplay visuals.
struct MotionDesignFrame {
    let style: Int
    let previousStyle: Int
    let phase: Double
    let entry: Bool
    let strength: Double
    let bass: Double
    let percussion: Double
    let melody: Double
    let sustain: Double
    let pitch: Double
    let turn: Double
    let visibility: Double
    let age: Double
    let entryAge: Double
    let exit: Double
    let motionTime: Double
    let seed: UInt64
    let phrase: MotionPhrase
    let drive: Double
    let impact: Double
}

// Structural estimates for the visual score only. No changes to chart
// generation or the separately gated beat-reactive background color.
enum MotionPhrase: String {
    case calm, groove, build, drop, peak, melodic
}
struct MotionPhraseContext {
    let phrase: MotionPhrase
    let drive: Double
}
private struct MotionPhraseAnalyzer {
    let times: [Double]
    let energy: [Double]
    let pitched: [Double]
    let reference: Double
    init(_ events:[MusicEvent]) {
        let ts=events.map(\.time)
        var en=[0.0], tones=[0.0]
        for e in events {
            let strength=Self.unit(e.strength)
            let weight=strength*(0.6+0.25*Self.unit(e.bass)+0.15*Self.unit(e.layered))
            en.append(en.last!+weight)
            tones.append(tones.last!+(e.pitch>0 && e.pitch.isFinite ? weight:0))
        }
        times=ts;energy=en;pitched=tones
        // Track-relative reference from nonempty two-second windows.
        var samples:[Double]=[]
        var start=0
        while start<ts.count {
            let end=Self.lower(ts,ts[start]+2)
            let next=max(start+1,end)
            samples.append((en[next]-en[start])/2)
            start=next
        }
        samples.sort()
        reference=max(0.10,samples.isEmpty ? 0:samples[Int(Double(samples.count-1)*0.70)])
    }
    private static func unit(_ x:Double)->Double {x.isFinite ? min(1,max(0,x)):0}
    private static func lower(_ a:[Double],_ value:Double)->Int {
        var lo=0,hi=a.count
        while lo<hi {
            let mid=(lo+hi)/2
            if a[mid]<value {lo=mid+1}else{hi=mid}
        }
        return lo
    }
    private func sum(_ values:[Double],_ start:Double,_ end:Double)->Double {
        let lo=Self.lower(times,start),hi=Self.lower(times,end)
        return values[hi]-values[lo]
    }
    func context(_ event:MusicEvent)->MotionPhraseContext {
        let t=event.time
        let now=sum(energy,t-0.65,t+1.35)/2
        let prior=sum(energy,t-3.0,t-0.10)/2.9
        let early=sum(energy,t-4.5,t-2.0)/2.5
        let recent=sum(energy,t-2.0,t)/2
        let future=sum(energy,t,t+1.6)/1.6
        let tonal=sum(pitched,t-0.65,t+1.35)/max(0.001,now*2)
        let enoughHistory=t-(times.first ?? t)>=3
        let relative=now/reference
        let drive=Self.unit(relative/1.45)
        // Drops require a strong onset plus sustained activity after it,
        // compared with the preceding phrase, not just one loud event.
        if enoughHistory && event.strength>=0.68 && (event.bass>=0.48 || event.layered>=0.62)
            && future>=max(reference*0.78,prior*1.65) && future-prior>=reference*0.30 {
            return .init(phrase:.drop,drive:max(0.8,drive))
        }
        if enoughHistory && recent>=early*1.25 && recent-early>=reference*0.12
            && future>=recent*0.90 && relative>=0.58 {
            return .init(phrase:.build,drive:max(0.40,drive))
        }
        if relative<0.58 {return .init(phrase:.calm,drive:drive)}
        if relative>=1.18 {return .init(phrase:.peak,drive:max(0.72,drive))}
        if tonal>=0.66 && event.bass<0.60 {
            return .init(phrase:.melodic,drive:drive)
        }
        return .init(phrase:.groove,drive:drive)
    }
}

// 50 ms RMS windows in original PCM units. Absolute gates prevent a quiet
// source from becoming a loud accent merely through track normalization.
enum ColorSensitivity {
    static let defaultValue=0.3
    static let steps=10
    static func unit(_ value:Double)->Double {
        value.isFinite ? min(1,max(0,value)):defaultValue
    }
    static func index(_ value:Double)->Int {
        Int((unit(value)*Double(steps)).rounded())
    }
    // A lower setting both rejects weaker sounds and leaves more resting time.
    static func minimumGap(_ value:Double)->Double {
        1.35+6.65*(1-unit(value))
    }
}
struct ColorLoudnessEnvelope {
    static let step = 0.05
    let levels: [Double]
    private var reference: Double {
        let active=levels.filter{$0.isFinite && $0>=0.008}.sorted()
        guard !active.isEmpty else{return 0}
        return active[Int(Double(active.count-1)*0.90)]
    }
    func accents(vocal:Bool=false,strict:Bool=false,sensitivity:Double=1)->[Double] {
        let ref=reference
        let resistance=1-ColorSensitivity.unit(sensitivity)
        let absolute=(vocal ? 0.035 : (strict ? 0.055 : 0.025))+resistance*(vocal ? 0.025:0.018)
        let relative=(vocal ? 0.82 : (strict ? 0.88 : 0.70))+resistance*(vocal ? 0.18:0.24)
        let floor=max(absolute,ref*relative)
        guard levels.count>=4,ref>0 else{return []}
        var prefix=[0.0]
        for v in levels {prefix.append(prefix.last!+max(0,v.isFinite ? v:0))}
        func mean(_ a:Int,_ b:Int)->Double {
            let lo=max(0,min(levels.count,a)),hi=max(lo,min(levels.count,b))
            return hi>lo ? (prefix[hi]-prefix[lo])/Double(hi-lo):0
        }
        var result:[Double]=[]
        var armed=true
        for i in 2..<levels.count {
            let now=mean(i-1,i+2)
            let previous=mean(i-15,i-3)
            if now<floor*0.76 || now<previous*0.92 {armed=true}
            let rise=(vocal ? 1.38 : (strict ? 1.24 : 1.13))+resistance*(vocal ? 0.35:0.25)
            guard armed,now>=floor,now>=max(previous*rise,previous+(vocal ? 0.010:0.005)) else{continue}
            // Vocal accents require sustained energy, not a single consonant/click.
            if vocal && mean(i,i+4)<floor*0.90 {continue}
            let time=Double(i)*Self.step
            if let last=result.last,time-last<ColorSensitivity.minimumGap(sensitivity) {continue}
            result.append(time);armed=false
        }
        return result
    }
    func strongBeatTimes(_ map:PhononEventMap,sensitivity:Double=1)->[Double] {
        guard !levels.isEmpty else{return []}
        let resistance=1-ColorSensitivity.unit(sensitivity)
        let floor=max(0.035+0.025*resistance,reference*(0.68+0.24*resistance))
        let intensity=0.72+0.24*resistance
        var times:[Double]=[]
        for event in map.events {
            // Phonon types: 0 transient, 1 percussion, 2 bass onset.
            // Grid beats and pitched notes alone cannot trigger the effect.
            guard (event.kind==0 || event.kind==1 || event.kind==2),
                  Double(event.intensity)>=intensity,event.confidence>=0.42 else{continue}
            let time=Double(event.time)/1_000_000
            let i=Int((time/Self.step).rounded(.down))
            guard i>=0,i<levels.count else{continue}
            let peak=levels[max(0,i-1)...min(levels.count-1,i+2)].max() ?? 0
            guard peak>=floor else{continue}
            times.append(time)
        }
        return times
    }
}
struct ColorRMSAccumulator {
    let window:Int
    private var sum=0.0
    private var count=0
    private(set) var levels:[Double]=[]
    init(sampleRate:Double){window=max(1,Int((sampleRate*ColorLoudnessEnvelope.step).rounded()))}
    mutating func add(power:Double) {
        sum += power.isFinite ? max(0,power):0
        count += 1
        if count>=window {levels.append(sqrt(sum/Double(count)));sum=0;count=0}
    }
    mutating func finish()->[Double] {
        if count>0 {levels.append(sqrt(sum/Double(count)));sum=0;count=0}
        return levels
    }
}

// A seekable musical accent score; no free-running color timer.
struct BeatReactiveColorFrame: Equatable {
    let previous: Int
    let current: Int
    let progress: Double
    static let initial = Self(previous:0,current:0,progress:1)
}
struct BeatReactiveColorTimeline {
    static let duration = 0.875
    static let columns = 11
    static let bounce = 0.39
    let cues: [Double]
    init(times:[Double],sensitivity:Double=1) {
        var result:[Double]=[]
        for time in times.filter({$0.isFinite && $0>=0}).sorted() {
            if let last=result.last,time-last<ColorSensitivity.minimumGap(sensitivity) {continue}
            result.append(time)
        }
        cues=result
    }
    init(analysis:MusicAnalysis,envelope:ColorLoudnessEnvelope,phonon:Bool,sensitivity:Double=1) {
        if phonon,let map=analysis.phonon {
            let voice=analysis.vocalColorLevels.map {
                ColorLoudnessEnvelope(levels:$0).accents(vocal:true,sensitivity:sensitivity)
            } ?? (analysis.vocalColorAccents ?? [])
            self.init(times:envelope.strongBeatTimes(map,sensitivity:sensitivity)+voice,sensitivity:sensitivity)
        }else{
            self.init(times:envelope.accents(strict:phonon,sensitivity:sensitivity),sensitivity:sensitivity)
        }
    }
    func frame(at time: Double, rate: Double=1) -> BeatReactiveColorFrame {
        guard time.isFinite,time>=0 else{return .initial}
        var lo=0, hi=cues.count
        while lo<hi {
            let mid=(lo+hi)/2
            if cues[mid]<=time {lo=mid+1}else{hi=mid}
        }
        guard lo>0 else{return .initial}
        let start=cues[lo-1]
        let normal=Self.duration*(rate.isFinite ? max(0.01,rate):1)
        let duration=lo<cues.count ? min(normal,cues[lo]-start):normal
        let p=min(1,max(0,(time-start)/duration))
        return .init(previous:lo-1,current:lo,progress:p)
    }
    // Same smootherstep segments and constants as the approved interactive demo.
    private static func ease(_ value:Double)->Double {
        let x=min(1,max(0,value))
        return x*x*x*(10+x*(-15+6*x))
    }
    static func scale(_ u:Double)->Double {
        if u<=0{return 0}
        if u>=1{return 1}
        let over=1+0.135*bounce,under=1-0.11*bounce
        if u<0.612745{return over*ease(u/0.612745)}
        if u<0.81{return over+(under-over)*ease((u-0.612745)/(0.81-0.612745))}
        return under+(1-under)*ease((u-0.81)/0.19)
    }
    static func distance(x:Int,y:Int)->Double {
        pow(pow(Double(abs(x)),1.25)+pow(Double(abs(y)),1.25),0.8)
    }
    static func squareScale(progress:Double,x:Int,y:Int,maxDistance:Double)->Double {
        let distance=Self.distance(x:x,y:y)/max(1,maxDistance)
        let parity=Double(abs(x+y)%2)
        let delay=0.465*pow(distance,0.88)+0.015*parity
        return scale((progress-delay)/0.51)
    }
}

// Compute the small set of seekable scores on the existing background worker.
// Adjusting the slider never runs FFT, stem separation or cue selection per frame.
struct BeatReactiveColorScores {
    let timelines:[BeatReactiveColorTimeline]
    init(analysis:MusicAnalysis,envelope:ColorLoudnessEnvelope,phonon:Bool) {
        timelines=(0...ColorSensitivity.steps).map {
            BeatReactiveColorTimeline(analysis:analysis,envelope:envelope,phonon:phonon,
                                      sensitivity:Double($0)/Double(ColorSensitivity.steps))
        }
    }
    func frame(at time:Double,rate:Double=1,sensitivity:Double)->BeatReactiveColorFrame {
        timelines[ColorSensitivity.index(sensitivity)].frame(at:time,rate:rate)
    }
}

struct MotionDesignTimeline {
    // One selectable effect, seven internal states. Old preview selections
    // are migrated to the unified effect instead of losing the user's choice.
    static let preset = "Motion Mix"
    static let presets = [preset]
    static let compositions = ["Unfold", "Split", "Morph", "Assemble", "Vector", "Cascade", "3D Carousel"]
    static func canonicalPreset(_ value:String)->String {
        compositions.contains(value) ? preset:value
    }
    struct Cue {
        let event: MusicEvent
        let style: Int
        let turn: Int
        let entry: Bool
        let entryTime: Double
        let context: MotionPhraseContext
        let duration: Double
    }
    let events: [MusicEvent]
    let cues: [Cue]
    let seed: UInt64
    init(_ analysis: MusicAnalysis) {
        events = analysis.events.filter { $0.time.isFinite && $0.time >= 0 }.sorted { $0.time < $1.time }
        var state: UInt64 = 14695981039346656037
        for e in events.prefix(256) {
            state = (state ^ e.time.bitPattern) &* 1099511628211
            state = (state ^ e.strength.bitPattern) &* 1099511628211
        }
        seed = state
        func random() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / 9007199254740992.0
        }
        var result: [Cue] = []
        var last = -10.0
        var lastEvent = -10.0
        var turn = 0
        var previousPitch = 0.0
        var entryTime = -10.0
        var remaining = Array(0..<7)
        var sinceCarousel = 0
        let phraseAnalyzer=MotionPhraseAnalyzer(events)
        let contexts=events.map { phraseAnalyzer.context($0) }
        let beatSeconds:Double
        if let bpm=analysis.bpm,bpm.isFinite,bpm>=45,bpm<=240 {
            beatSeconds=60/bpm
        }else{beatSeconds=0.5}
        for (index,e) in events.enumerated() {
            let context=contexts[index]
            let phrase=context.phrase
            let entry = e.time-lastEvent > 3.2
            lastEvent=e.time
            let gap = e.time-last
            let attack = e.strength >= 0.38 || e.beatWeight >= 0.48
            // Slow sections hold a composition longer. Accents in active
            // sections can change it sooner, but cannot interrupt a morph.
            let minimumGap:Double
            let fallbackGap:Double
            let duration:Double
            switch phrase {
            case .calm:
                minimumGap=max(2.1,beatSeconds*4);fallbackGap=4.0;duration=1.35
            case .melodic:
                minimumGap=max(1.65,beatSeconds*3);fallbackGap=3.0;duration=1.10
            case .build:
                minimumGap=max(1.15,beatSeconds*2);fallbackGap=2.1;duration=0.82
            case .drop:
                minimumGap=1.15;fallbackGap=1.15;duration=0.48
            case .peak:
                minimumGap=max(1.15,beatSeconds*2);fallbackGap=1.8;duration=0.68
            case .groove:
                minimumGap=max(1.15,beatSeconds*2);fallbackGap=2.4;duration=0.95
            }
            let completed=max(minimumGap,(result.last?.duration ?? 0)+0.08)
            guard entry || (gap>=completed && (attack || gap>=fallbackGap || phrase == .drop)) else {continue}
            // Reserve room for a nearby upcoming drop instead of spending
            // the morph budget on a weaker event immediately before it.
            if !entry && phrase != .drop {
                var j=index+1
                var reserve=false
                while j<events.count && events[j].time-e.time<max(1.15,duration+0.08) {
                    if contexts[j].phrase == .drop {reserve=true;break}
                    j+=1
                }
                if reserve {continue}
            }
            if entry { entryTime=e.time }
            if remaining.isEmpty {
                remaining=Array(0..<7)
            }
            let pitchJump = e.pitch>0 && previousPitch>0 ? min(1,abs(log2(e.pitch/previousPitch))):0
            let bass=Self.unit(e.bass), high=Self.unit(e.high)
            let layered=Self.unit(e.layered), sustain=Self.unit(e.sustain)
            let strength=Self.unit(e.strength)
            let tonal=e.pitch>0 ? 1.0:0.0
            // Music biases a shuffle bag instead of excluding other forms.
            // Every form gets a turn, with the carousel promoted after
            // three non-carousel transitions whenever it is available.
            let base:[Double] = [1+4*bass,1+2*strength,1+3*tonal,
                1+4*layered,1+4*high,1+4*sustain,1+3*pitchJump+2*tonal]
            let bias:[Double]
            switch phrase {
            case .calm:    bias=[0.55,0.8,2.4,1.4,0.55,2.3,1.0]
            case .groove:  bias=[1.0,1.5,1.0,1.3,1.3,1.0,1.0]
            case .build:   bias=[2.6,1.8,1.2,1.3,2.5,1.7,1.0]
            case .drop:    bias=[4.5,2.7,0.7,3.8,1.9,0.6,2.3]
            case .peak:    bias=[1.7,2.0,1.0,2.1,2.2,0.8,2.5]
            case .melodic: bias=[0.7,0.8,2.4,0.9,0.8,1.7,4.0]
            }
            let weights=zip(base,bias).map{$0.0*$0.1}
            let previous=result.last?.style
            let candidates=remaining.filter{$0 != previous}
            let pool=candidates.isEmpty ? remaining:candidates
            let style:Int
            if sinceCarousel>=3 && pool.contains(6) {style=6}
            else {
                let total=pool.reduce(0.0){$0+weights[$1]}
                var pick=random()*total
                var chosen=pool.last ?? 0
                for candidate in pool {
                    pick -= weights[candidate]
                    if pick<=0 {chosen=candidate;break}
                }
                style=chosen
            }
            remaining.removeAll{$0==style}
            sinceCarousel=style==6 ? 0:sinceCarousel+1
            if e.pitch>0 { previousPitch=e.pitch }
            turn += 1
            result.append(Cue(event:e,style:style,turn:turn,entry:entry,entryTime:entryTime,context:context,duration:duration))
            last=e.time
        }
        cues=result
    }
    private static func unit(_ x:Double)->Double {
        x.isFinite ? min(1,max(0,x)):0
    }
    private func upperBound<T>(_ values: [T], time: Double, timestamp: (T)->Double) -> Int {
        var lo=0, hi=values.count
        while lo<hi {
            let mid=(lo+hi)/2
            if timestamp(values[mid])<=time { lo=mid+1 } else { hi=mid }
        }
        return lo
    }
    func frame(at time: Double) -> MotionDesignFrame? {
        guard time.isFinite,time>=0 else{return nil}
        let i=upperBound(cues,time:time){$0.event.time}-1
        guard i>=0 else{return nil}
        let cue=cues[i], age=time-cue.event.time
        let n=upperBound(events,time:time){$0.time}
        guard n>0 else{return nil}
        let quietAge=time-events[n-1].time
        guard quietAge<3.2 else{return nil}
        let prev=i>0 && !cue.entry ? cues[i-1]:cue
        let transition=cue.duration
        // Both structural energy and the drop pulse are continuous at cue
        // boundaries; motion is always evaluated from the audio clock.
        let phase=min(1,max(0,age/transition))
        var bass=0.0, percussion=0.0, melody=0.0, sustain=0.0, strength=0.0
        for j in max(0,n-32)..<n {
            let e=events[j], a=time-e.time
            if a>2.8 {continue}
            // Soft attack and release, with a much longer melodic tail.
            // The final window tapers instead of cutting an envelope off.
            let tail=1-Self.ease((a-2.4)/0.4)
            let attack=Self.ease(a/0.075)
            let fast=attack*exp(-a*4.5)*tail
            let slow=attack*exp(-a*1.35)*tail
            bass=max(bass,e.bass*fast)
            percussion=max(percussion,e.high*fast)
            melody=max(melody,(e.pitch>0 ? e.strength:0)*slow)
            sustain=max(sustain,e.sustain*slow)
            strength=max(strength,e.strength*fast)
        }
        let endsPhrase = n==events.count || events[n].time-events[n-1].time>3.2
        let exit = endsPhrase ? Self.unit((quietAge-2.0)/1.2):0
        let visible = endsPhrase ? 1-Self.ease((quietAge-2.95)/0.25):1
        let eased=Self.ease(phase)
        let turn=Double(prev.turn)+Double(cue.turn-prev.turn)*eased
        let drive=prev.context.drive+(cue.context.drive-prev.context.drive)*eased
        let impact=cue.context.phrase == .drop ? sin(Double.pi*eased):0
        return MotionDesignFrame(style:cue.style,previousStyle:prev.style,phase:phase,entry:cue.entry,
            strength:strength,bass:bass,percussion:percussion,melody:melody,sustain:sustain,
            pitch:cue.event.pitch,turn:turn,visibility:visible,age:age,entryAge:time-cue.entryTime,exit:exit,motionTime:time,seed:seed,phrase:cue.context.phrase,drive:drive,impact:impact)
    }
    static func ease(_ value:Double)->Double {
        let x=min(1,max(0,value));return x*x*x*(x*(x*6-15)+10)
    }
    // Only the settings preview is allowed to use synthetic cues.
    static let preview: MotionDesignTimeline = {
        var events: [MusicEvent] = []
        for i in 0..<48 {
            let time: Double = Double(i) * 0.55
            let band: Int = i % 4
            var event = MusicEvent(time: time, strength: 0.85)
            event.bass = band == 0 ? 0.9 : 0.22
            event.high = band == 1 ? 0.8 : 0.18
            event.layered = band == 2 ? 0.8 : 0.2
            event.sustain = band == 3 ? 0.7 : 0.15
            event.pitch = 220.0 + Double(i % 5) * 90.0
            event.beatWeight = 0.8
            events.append(event)
        }
        let analysis = MusicAnalysis(events: events, bpm: 109.0)
        return MotionDesignTimeline(analysis)
    }()
}


// Pure RGB mapping shared by all Motion Mix layer roles. Derive contrast
// from the theme's resting palette, not from a threshold on the changing
// palette, so a color morph cannot switch abruptly between light/dark ink.
enum MotionDesignInk {
    static func luminance(_ rgb:SIMD3<Double>)->Double {
        rgb.x*0.2126 + rgb.y*0.7152 + rgb.z*0.0722
    }
    static func mix(_ a:SIMD3<Double>,_ b:SIMD3<Double>,amount:Double)->SIMD3<Double> {
        let p=min(1,max(0,amount))
        return a*(1-p)+b*p
    }
    static func palette(background:[SIMD3<Double>],darkInk:Bool)->[SIMD3<Double>] {
        guard let first=background.first,let last=background.last else{return []}
        let middle=background[background.count/2]
        let target=SIMD3<Double>(repeating:darkInk ? 0:1)
        // Keep the hue of all three gradient stops, including the highlight,
        // with different contrast levels for fills, contours and card insets.
        let amounts:[Double]=darkInk ? [0.58,0.42,0.69]:[0.43,0.30,0.65]
        return zip([first,last,middle],amounts).map { pair in
            mix(pair.0,target,amount:pair.1)
        }
    }
}
