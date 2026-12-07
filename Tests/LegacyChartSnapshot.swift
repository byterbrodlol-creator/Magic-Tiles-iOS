import Foundation

@main struct LegacyChartSnapshot {
    static func main() throws {
        let fixtures=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        var snapshot:[String:[Note]]=[:]
        for name in ["stable","changing","swing_and_triplets","polyphonic","noise"] {
            let pcm=try Data(contentsOf:fixtures.appendingPathComponent(name+".f32"))
            let samples=pcm.withUnsafeBytes{Array($0.bindMemory(to:Float.self))}
            let analysis=MusicAnalyzer.analyze(samples,sampleRate:22050)
            for engine in [ChartEngine.adaptive,.classic] {
                for difficulty in Difficulty.allCases {
                    let chart=TileRules.chart(analysis,duration:Double(samples.count)/22050,difficulty:difficulty,engine:engine)
                    snapshot[name+"|"+engine.rawValue+"|"+difficulty.rawValue]=chart
                }
            }
        }
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.sortedKeys]
        try encoder.encode(snapshot).write(to:URL(fileURLWithPath:CommandLine.arguments[2]))
    }
}
