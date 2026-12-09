import Foundation

// Shared cooperative cancellation for both musical analysis engines.
final class PhononCancellation: @unchecked Sendable {
    private let lock=NSLock()
    private var stopped=false
    func cancel(){lock.lock();stopped=true;lock.unlock()}
    func check() throws{
        lock.lock()
        let cancelled=stopped
        lock.unlock()
        if cancelled{throw CancellationError()}
    }
}

struct PhononEvent: Codable {
    let time: Int64
    let duration: Int64
    let intensity: Float
    let confidence: Float
    let importance: Float
    let beatPhase: Float
    let kind: Int32
    let pitch: Int32
    let band: Int32
    let section: Int32
    let motif: Int32
    let sources: UInt32
    let voices: UInt32
}

struct PhononEventMap: Codable {
    let duration: Int64
    let events: [PhononEvent]
    let mode: String
    let seed: UInt64
}

#if canImport(CPhonon)
import CPhonon

extension PhononEvent {
    init(_ raw: PhEvent) {
        time=raw.time_us; duration=raw.duration_us; intensity=raw.intensity
        confidence=raw.confidence; importance=raw.importance; beatPhase=raw.beat_phase
        kind=raw.type; pitch=raw.pitch; band=raw.band; section=raw.section
        motif=raw.motif; sources=raw.sources; voices=raw.voices
    }

    // Pitch observations from each stem have independent continuity.
    func taggedPitchTrack(_ track: Int32) -> PhononEvent {
        var raw=core
        if kind==5 && duration==0 && voices==0 { raw.band=track }
        return PhononEvent(raw)
    }

    var core: PhEvent {
        PhEvent(time_us:time,duration_us:duration,intensity:intensity,confidence:confidence,
                importance:importance,beat_phase:beatPhase,type:kind,pitch:pitch,band:band,
                section:section,motif:motif,sources:sources,voices:voices)
    }
}

enum PhononCharts {
    static func generate(_ map: PhononEventMap, duration: Double, difficulty: Difficulty) -> [Note] {
        guard duration.isFinite, duration>0, duration<=2700,
              !map.events.isEmpty, map.events.count<=450_000,
              let level=Difficulty.allCases.firstIndex(of:difficulty) else { return [] }
        let maxTime=min(map.duration,Int64((duration*1_000_000).rounded(.down)))
        guard maxTime>0 else{return []}
        let preferences=PhChartOptions(difficulty:Int32(level),speed:difficulty.scrollSpeed,
                                       height:TileRules.tileHeight,seed:map.seed)
        let events=map.events.map(\.core)
        // makeChart emits at most two notes per input event; validate rejects
        // charts above 120,000 notes. Allocate once and generate exactly once.
        let capacity=Int32(min(120_000,events.count*2))
        return events.withUnsafeBufferPointer { input in
            var output=[PhNote](repeating:PhNote(),count:Int(capacity))
            let written=output.withUnsafeMutableBufferPointer {
                ph_chart(input.baseAddress,Int32(input.count),maxTime,preferences,$0.baseAddress,capacity)
            }
            guard written>0,written<=capacity else { return [] }
            return output.prefix(Int(written)).enumerated().map { id, tile in
                let offsets=[Int32(0),tile.bend1,tile.bend2,tile.bend3,tile.bend4,tile.bend5,tile.bend6,tile.bend7]
                return Note(id:id,time:Double(tile.time_us)/1_000_000,lane:Int(tile.lane),
                            hold:Double(tile.hold_us)/1_000_000,chord:tile.chord != 0,
                            scrollSpeed:difficulty.scrollSpeed,bends:offsets.prefix(Int(tile.bend_count)).map(Double.init),
                            height:TileRules.tileHeight)
            }
        }
    }
}
#endif
