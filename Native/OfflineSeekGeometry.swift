import Foundation

/// Geometry and normalization shared by the native seek surface and its tests.
enum OfflineSeekGeometry {
    static let peakCount = 104
    static let railPadding: CGFloat = 6

    static func downsample(_ samples: [Float]) -> [CGFloat] {
        let count = min(peakCount, samples.count)
        guard count > 0 else { return [] }
        let levels: [Double] = (0..<count).map { index in
            let start = index * samples.count / count
            let end = (index + 1) * samples.count / count
            let power = samples[start..<end].reduce(0.0) { sum, sample in
                guard sample.isFinite else { return sum }
                let amplitude = min(1, max(0, Double(sample)))
                return sum + amplitude * amplitude
            }
            return sqrt(power / Double(end - start))
        }
        let peak = levels.max() ?? 0
        guard peak > 0 else { return levels.map { _ in 0 } }
        // Give mastered tracks visible contrast without inventing motion.
        // Equal real levels remain equal and silence remains at the floor.
        return levels.map { level in
            let ratio = level / peak
            let contrast = pow(ratio, 2.45)
            return CGFloat(contrast)
        }
    }

    /// Idempotent directional disclosure: an upward pull can never close
    /// the waveform and a downward pull can never reopen it.
    static func expandedAfterVerticalPull(_ travel: CGFloat) -> Bool? {
        guard travel.isFinite else { return nil }
        if travel < -18 { return true }
        if travel > 18 { return false }
        return nil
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
