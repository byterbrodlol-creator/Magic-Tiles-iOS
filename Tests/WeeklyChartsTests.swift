import Foundation
import CoreGraphics

@main
struct WeeklyChartsTests {
    static func main() {
        let minutes = [128,165,104,197,174,276,240]
        let scale = WeeklyRingScale(seconds: [], minutes: minutes)
        precondition(abs(scale.slices.reduce(0) { $0 + $1.percent } - 100) < 1e-8)
        precondition(scale.day(at: CGPoint(x: 100, y: 100), side: 200) == nil)
        for (day, slice) in scale.slices.enumerated() {
            let p = CGPoint(x: 100 + sin(slice.center) * 79, y: 100 - cos(slice.center) * 79)
            precondition(scale.day(at: p, side: 200) == day)
            precondition(slice.start + slice.gap < slice.end - slice.gap)
        }
        let zeros = [Int](repeating: 0, count: 7)
        let empty = WeeklyRingScale(seconds: [], minutes: zeros)
        precondition(empty.empty && empty.day(at: CGPoint(x: 100, y: 5), side: 200) == nil)
        let short = WeeklyRingScale(seconds: [0,0,0,0.2,0,0,0], minutes: zeros)
        precondition(short.day(at: CGPoint(x: 95, y: 4), side: 200) == 3)
        precondition(short.slices[3].percent == 100)
        for width: CGFloat in [100, 206, 214, 247.8, 320, 350, 412, 700] {
            let geometry = WeeklyHourGrid(width: width)
            precondition(WeeklyHourGrid.cellCount == 168)
            for i in 0..<168 {
                let rect = geometry.rect(i)
                precondition(rect.width == rect.height && rect.width > 0)
                precondition(rect.maxX <= width + 1e-6 && rect.maxY <= geometry.height + 1e-6)
                precondition(geometry.index(at: CGPoint(x: rect.midX, y: rect.midY)) == i)
            }
            precondition(geometry.index(at: CGPoint(x: -10, y: -50)) == 0)
            precondition(geometry.index(at: CGPoint(x: width + 100, y: 2000)) == 167)
        }
        var grid = Array(repeating: Array(repeating: 0, count: 24), count: 7)
        precondition(WeeklyHourGrid.initialIndex(grid: grid, peak: 0) == 0)
        grid[6][23] = 15
        precondition(WeeklyHourGrid.initialIndex(grid: grid, peak: 23) == 167)
        precondition(WeeklyHourGrid.intensity(0, maximum: 0) == 0)
        precondition(WeeklyHourGrid.intensity(2, maximum: 4) == 0.57)
        let rows: [(String, Double, Int)] = [("b", 20, 2), ("c", 20.25, 1), ("a", 20, 2), ("d", 20, 3)]
        let byCount = rows.sorted { WeeklyRankSort.plays.precedes($0, $1, descending: true) }
        let byTime = rows.sorted { WeeklyRankSort.minutes.precedes($0, $1, descending: false) }
        precondition(byCount.map { $0.0 } == ["d", "a", "b", "c"])
        precondition(byTime.map { $0.0 } == ["a", "b", "d", "c"])
        print("Weekly charts: 7 arcs, 168 cells, boundaries and ranking order passed")
    }
}
