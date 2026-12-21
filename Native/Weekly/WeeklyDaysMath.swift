import Foundation
import CoreGraphics

/// All chart positions use Monday first, including days with no sessions.
struct WeeklyRingScale {
    struct Slice {
        let start: Double
        let end: Double
        var center: Double { (start + end) / 2 }
        var gap: Double { min(0.024, (end - start) / 8) }
        var percent: Double { 100 * (end - start) / (2 * .pi) }
    }
    let slices: [Slice]
    let empty: Bool

    init(seconds: [Double], minutes: [Int]) {
        let values = seconds.count == 7 && seconds.contains(where: { $0 > 0 })
            ? seconds : minutes.map(Double.init)
        let total = values.reduce(0, +)
        var cursor = 0.0
        empty = total == 0
        slices = values.map { value in
            let start = cursor
            if total > 0 { cursor += 2 * .pi * value / total }
            return Slice(start: start, end: cursor)
        }
    }

    /// Keep the gaps tappable, but don't change the selection through the label in the middle.
    func day(at point: CGPoint, side: CGFloat) -> Int? {
        guard side > 0 else { return nil }
        let x = Double(point.x / side) - 0.5
        let y = Double(point.y / side) - 0.5
        guard hypot(x, y) >= 0.215 else { return nil }
        let angle = atan2(x, -y)
        let clockwise = angle < 0 ? angle + 2 * .pi : angle
        return slices.firstIndex { clockwise < $0.end }
    }
}

struct WeeklyHourGrid {
    static let hourCount = 24
    static let dayCount = 7
    static let cellCount = hourCount * dayCount
    let side: CGFloat
    let pitch: CGFloat
    var height: CGFloat { pitch * CGFloat(Self.dayCount - 1) + side }

    init(width: CGFloat) {
        let gap = max(0, min(2, width / 48))
        side = max(0, (width - gap * CGFloat(Self.hourCount - 1)) / CGFloat(Self.hourCount))
        pitch = side + gap
    }

    func rect(_ index: Int) -> CGRect {
        let column: Int = index % Self.hourCount
        let row: Int = index / Self.hourCount
        let origin = CGPoint(x: CGFloat(column) * pitch, y: CGFloat(row) * pitch)
        return CGRect(origin: origin, size: CGSize(width: side, height: side))
    }

    func index(at point: CGPoint) -> Int {
        guard pitch > 0 else { return 0 }
        let halfGap = (pitch - side) / 2
        let column = max(0, min(Self.hourCount - 1, Int((point.x + halfGap) / pitch)))
        let row = max(0, min(Self.dayCount - 1, Int((point.y + halfGap) / pitch)))
        return row * Self.hourCount + column
    }

    static func initialIndex(grid: [[Int]], peak: Int) -> Int {
        let day = (0..<dayCount).max { grid[$0][peak] < grid[$1][peak] } ?? 0
        return day * hourCount + peak
    }

    static func intensity(_ value: Int, maximum: Int) -> Double {
        guard value > 0, maximum > 0 else { return 0 }
        return (14 + 86 * Double(value) / Double(maximum)).rounded() / 100
    }
}

enum WeeklyRankSort {
    case minutes, plays

    func precedes(_ lhs: (id: String, seconds: Double, plays: Int),
                  _ rhs: (id: String, seconds: Double, plays: Int),
                  descending: Bool) -> Bool {
        let a = self == .minutes ? (lhs.seconds, Double(lhs.plays)) : (Double(lhs.plays), lhs.seconds)
        let b = self == .minutes ? (rhs.seconds, Double(rhs.plays)) : (Double(rhs.plays), rhs.seconds)
        if a == b { return lhs.id < rhs.id }
        return descending ? a > b : a < b
    }
}
