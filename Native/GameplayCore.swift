import Foundation

/// One owner of run scoring, judged tiles and the in-progress record.
/// No UIKit, SwiftUI, audio player, persistence or network dependencies.
struct GameplayCore {
    var score=0
    var combo=0
    var perfectChain=0
    var removed=Set<Int>()
    var successful=Set<Int>()
    var session:PlayRecord?
    var nextMissIndex=0
    private var missLedger=MissLedger()

    mutating func beginLap() {
        nextMissIndex=0;missLedger.beginLap()
    }
    mutating func markResolved(_ id:Int) {
        removed.insert(id);successful.insert(id)
    }
    mutating func resetScore(){score=0;resetCombo()}
    mutating func resetCombo(){combo=0;perfectChain=0}
    mutating func applyContinuePenalty(){score=max(0,score-50);resetCombo()}
    mutating func partialHold(id:Int,bonus:Int){markResolved(id);score+=bonus;resetCombo()}
    @discardableResult
    mutating func award(id:Int,points:Int,rating:Int?,timingMS:Double?) -> Int {
        markResolved(id)
        combo+=1;score+=points
        let quality=rating ?? points
        if quality>=3{session?.perfect += 1}else if quality==2{session?.great += 1}else{session?.cool += 1}
        let currentMaxCombo=max(session?.maxCombo ?? 0,combo)
        session?.maxCombo=currentMaxCombo
        if let ms=timingMS{session?.timingSum += ms;session?.timingCount += 1}
        perfectChain=quality>=3 ? perfectChain+1:0
        return quality
    }
    @discardableResult
    mutating func registerMiss(_ id:Int?,shielded:Bool=false)->Bool {
        guard var record=session else{return false}
        guard missLedger.register(id,shielded:shielded,record:&record) else{return false}
        session=record
        return true
    }
    // Resolving the current candidate is a coordinator decision: the same
    // note must remain pending when it is held or when failure pauses a run.
    mutating func nextExpired(in notes:[Note],at clock:Double,isHeld:(Int)->Bool)->Note? {
        while nextMissIndex<notes.count {
            let note=notes[nextMissIndex]
            if successful.contains(note.id){nextMissIndex+=1;continue}
            if !TileRules.expired(note,at:clock) || isHeld(note.id){return nil}
            return note
        }
        return nil
    }
}
