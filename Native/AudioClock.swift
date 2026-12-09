import Foundation

/// Audio timeline state, confined to the game coordinator's main thread.
/// The published render clock is still owned by GameFrameUpdates; this is the
/// transport's timing state, not a second published clock or a second player.
struct AudioClock {
    var startAt: Double = 0
    var preRoll = true
    var pauseAt: Double = 0
    var reachedEnd = false
    var runOffsetMS = 0.0
    var audioEndHost: Double?
    private var smoothing = SmoothSongClock()

    func correction(rate: Double) -> Double {
        TimingRules.correction(runOffsetMS,rate:rate)
    }
    func preroll(at host: Double, rate: Double) -> Double {
        (host-startAt)*rate
    }
    func position(at host: Double) -> Double { max(0,host-startAt) }
    mutating func shiftPreroll(at host: Double) -> Double {
        let elapsed=host-pauseAt
        startAt+=elapsed
        return elapsed
    }
    mutating func shiftEnd(at host: Double) {
        if let end=audioEndHost { audioEndHost=end+host-pauseAt }
    }
    mutating func reanchorPreroll(at host:Double,clock:Double,rate:Double){
        startAt=host-(clock+correction(rate:rate))/rate
    }
    mutating func reanchorTail(at host:Double,clock:Double,duration:Double,rate:Double){
        audioEndHost=host-(clock-duration+correction(rate:rate))/rate
    }
    mutating func resetSmoothing(audio: Double, host: Double) {
        smoothing.reset(audio:audio,host:host)
    }
    mutating func sampled(audio: Double,host: Double,rate: Double,duration: Double) -> Double {
        min(duration,smoothing.advance(audio:audio,host:host,rate:rate)-correction(rate:rate))
    }
    func tail(from clock: Double,duration: Double,host: Double,end: Double,rate: Double) -> Double {
        min(duration,max(clock,duration-correction(rate:rate)+(host-end)*rate))
    }
    mutating func beginLap() {
        reachedEnd=false;audioEndHost=nil
    }
}
