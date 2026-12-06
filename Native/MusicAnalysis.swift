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
    static func analyzeStreaming(sampleCount:Int,sampleRate:Double,nextChunk:() throws -> [Float],progress:((Double)->Void)?=nil) throws -> MusicAnalysis {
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
        progress?(1)
        return MusicAnalysis(events:events,bpm:bpm)
    }
}
