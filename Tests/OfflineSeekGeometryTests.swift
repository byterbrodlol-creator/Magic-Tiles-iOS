import Foundation

@main struct OfflineSeekGeometryTests {
    static func main() {
        precondition(OfflineSeekGeometry.downsample([]).isEmpty)
        precondition(OfflineSeekGeometry.downsample([.nan, 0, 1.2]) == [0, 0, 1])
        let isolatedPeak = [Float](repeating: 0, count: 511) + [1]
        let downsampled = OfflineSeekGeometry.downsample(isolatedPeak)
        precondition(downsampled.count == 104 && downsampled.last == 1)
        precondition(downsampled.dropLast().allSatisfy { $0 == 0 })
        let mastered = (0..<512).map { Float($0 < 128 ? 0.60 : $0 < 256 ? 0.78 : $0 < 384 ? 0.92 : 1) }
        let contrast = OfflineSeekGeometry.downsample(mastered)
        precondition(contrast[10] < 0.35 && contrast[36] < 0.60 && contrast[66] < 0.85)
        precondition(contrast[100] == 1)
        let uniform = OfflineSeekGeometry.downsample(Array(repeating: 0.7, count: 512))
        precondition(uniform.allSatisfy { abs($0 - 1) < 1e-8 })
        precondition(OfflineSeekGeometry.fraction(-10, pad: 6, width: 100) == 0)
        precondition(OfflineSeekGeometry.fraction(56, pad: 6, width: 100) == 0.5)
        precondition(OfflineSeekGeometry.fraction(116, pad: 6, width: 100) == 1)
        precondition(OfflineSeekGeometry.fraction(.nan, pad: 6, width: 100) == 0)
        precondition(OfflineSeekGeometry.expandedAfterVerticalPull(-30) == true)
        precondition(OfflineSeekGeometry.expandedAfterVerticalPull(30) == false)
        for travel: CGFloat in [-18, 0, 18, .nan, .infinity] {
            precondition(OfflineSeekGeometry.expandedAfterVerticalPull(travel) == nil)
        }
        for i in 0...10 {
            let f = CGFloat(i) / 10
            let rail = OfflineSeekGeometry.barYAndHeight(peak: 0.8, height: 64, morph: f, centered: true)
            let spectrum = OfflineSeekGeometry.barYAndHeight(peak: 0.8, height: 64, morph: f, centered: false)
            precondition(abs(rail.y + rail.height / 2 - 32) < 1e-9)
            precondition(spectrum.y + spectrum.height <= 64.000001)
            if i == 0 { precondition(rail.height == 3 && rail.y == spectrum.y) }
            if i == 10 { precondition(abs(spectrum.y + spectrum.height - 64) < 1e-9) }
        }
        print("Offline seek geometry tests passed")
    }
}
