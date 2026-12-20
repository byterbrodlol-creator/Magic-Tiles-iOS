import Foundation

@main struct CrossfadePlanTests {
    static func main() throws {
        var settings = CrossfadeSettings()
        var edit: TrackCrossfade?
        var reading = CrossfadeEvidence(tailDB: -28, firstBeat: 0.25)
        func plan(_ bpm: Double? = nil, incoming: Double = 200) -> CrossfadePlan? {
            CrossfadePlan.make(settings: settings, override: edit, duration: 180, incoming: incoming,
                               bpm: bpm, evidence: reading)
        }
        precondition(plan() == nil)
        settings.enabled = true
        settings.duration = 0
        precondition(plan() == nil)
        settings.duration = 20
        precondition(plan()?.start == 168)
        settings.duration = 6
        precondition(plan()?.start == 174 && plan()?.end == 180)
        settings.point = .middle
        precondition(plan()?.start == 90 && plan()?.end == 96)
        settings.point = .start
        precondition(plan()?.start == 0)
        settings.point = .beats
        precondition(plan(120)?.start == 173.75 && plan()?.start == 174)
        settings.point = .end
        settings.beatSync = true
        precondition(plan(120)?.start == 173.75 && plan(.nan)?.start == 174)
        precondition(plan(incoming: 0.1) == nil)
        reading.tailDB = -62
        precondition(plan() == nil)
        settings.silenceDB = -80
        precondition(plan() != nil)
        edit = TrackCrossfade(mode: .off, start: 5, end: 9, curve: .linear)
        precondition(plan() == nil)
        edit?.mode = .automatic
        precondition(plan()?.curve == .linear)
        edit?.mode = .manual
        precondition(plan(120)?.start == 5 && plan(120)?.end == 9)
        edit?.end = 4
        precondition(plan() == nil)
        edit?.end = 19
        precondition(plan() == nil)
        let encoded = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(CrossfadeSettings.self, from: encoded)
        precondition(decoded == settings)
        for curve in FadeCurve.allCases {
            var last: Float = 0
            for i in 0...100 {
                let gains = curve.gains(at: Double(i) / 100)
                let (a, b) = gains
                precondition(b >= last && a >= 0 && b <= 1)
                precondition(abs((curve == .equalPower ? a*a + b*b : a+b) - 1) < 0.0001)
                last = b
            }
            precondition(last == 1)
        }
        print("Crossfade timing, curves, silence and manual overrides passed")
    }
}
