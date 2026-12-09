import SwiftUI
import UIKit
import QuartzCore
import AVFoundation
import UniformTypeIdentifiers
import Combine
import CryptoKit

struct HitEffect {
    let lane: Int
    let noteTime: Double
    let time: Double
    let perfect: Bool
    let y: Double
    let label: String
    var points: Int = 0
    var x: Double? = nil
    var rate: Double = 1
    var timingMS: Double? = nil
    var floatingNote:Note? = nil
}
struct ActiveHold {
    var start: Double
    var end: Double
    let points: Int
    var y: Double
    var x: Double
    var tracked: Double = 0
    var initialFill:Double=0
    var fillFraction:Double=0
    mutating func updateFill(at clock:Double){
        let elapsed=max(0,clock-start)
        let fraction=min(1,elapsed/max(0.01,end-start))
        fillFraction=max(fillFraction,initialFill+(1-initialFill)*fraction)
    }
    var arrowCount: Int = 0
    var timingMS: Double? = nil
}

struct ReleasedHold {
    let hold: ActiveHold
    let fraction: Double
    let time: Double
    let rate: Double
    func fade(at clock: Double) -> Double {
        let t = min(1,max(0,(clock-time)/max(0.01,rate)/0.42))
        return 1-t*t*(3-2*t)
    }
}
