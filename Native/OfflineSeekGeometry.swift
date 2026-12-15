import Foundation

/// Geometry and normalization shared by the native seek surface and its tests.
enum OfflineSeekGeometry {
    static let peakCount = 104
    static let railPadding: CGFloat = 6

    static func downsample(_ samples: [Float]) -> [CGFloat] {
        let count = min(peakCount, samples.count)
        guard count > 0 else { return [] }
        return (0..<count).map { index in
            let start = index * samples.count / count
            let end = (index + 1) * samples.count / count
            let peak = samples[start..<end].lazy.filter(\.isFinite).max() ?? 0
            return CGFloat(pow(Double(max(0, min(1, peak))), 1.35))
        }
    }

    static func fraction(_ x: CGFloat, pad: CGFloat, width: CGFloat) -> Double {
        guard width > 0, width.isFinite, x.isFinite else { return 0 }
        return Double(min(1, max(0, (x - pad) / width)))
    }

    static func barYAndHeight(peak: CGFloat, height: CGFloat, morph: CGFloat, centered: Bool) -> (y: CGFloat, height: CGFloat) {
        let railY = (height - 3) / 2
        let waveHeight = max(3, peak * (height - 4))
        let waveY = centered ? (height - waveHeight) / 2 : height - waveHeight
        return (railY * (1 - morph) + waveY * morph, 3 * (1 - morph) + waveHeight * morph)
    }
}
