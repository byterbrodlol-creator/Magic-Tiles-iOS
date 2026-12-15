import SwiftUI
import UIKit

/// A common interpolation for native fills and Canvas layers. Keeping the blend
/// inside each graphic avoids invalidating the entire player during theme swaps.
enum OfflineAccentMotion {
    typealias Channels = AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>>
    static let transition = Animation.easeInOut(duration: 0.50)

    static func components(_ color: Color) -> Channels {
        let value = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        _ = value.getRed(&red, green: &green, blue: &blue, alpha: nil)
        return Channels(red, AnimatablePair(green, blue))
    }

    static func color(_ channels: Channels) -> Color {
        func byte(_ value: CGFloat) -> Double { Double(min(1, max(0, value))) }
        return Color(red: byte(channels.first), green: byte(channels.second.first), blue: byte(channels.second.second))
    }
}

/// Sparse weights retain the actual endpoints when a skip crosses nonadjacent
/// tracks, or when another skip interrupts a partially completed transition.
struct OfflineTrackWeights: VectorArithmetic {
    var values: [Int: Double] = [:]

    static var zero: Self { Self() }
    static func + (lhs: Self, rhs: Self) -> Self {
        Self(values: lhs.values.merging(rhs.values, uniquingKeysWith: +))
    }
    static func - (lhs: Self, rhs: Self) -> Self {
        lhs + Self(values: rhs.values.mapValues { -$0 })
    }
    mutating func scale(by rhs: Double) { values = values.mapValues { $0 * rhs } }
    var magnitudeSquared: Double { values.values.reduce(0) { $0 + $1 * $1 } }

    init(values: [Int: Double] = [:]) { self.values = values }

    init(current: Int?, destination: Int, fraction: Double) {
        guard let current else { return }
        let progress = min(1, max(0, fraction))
        if destination == current { values = [current: 1] }
        else { values = [current: 1 - progress, destination: progress] }
    }
}

/// A single drawing layer; width and tint morph from the same animated weights.
struct OfflineTrackStrip: View, Animatable {
    let count: Int
    var weights: OfflineTrackWeights
    var channels: OfflineAccentMotion.Channels

    init(count: Int, weights: OfflineTrackWeights, accent: Color) {
        self.count = count
        self.weights = weights
        channels = OfflineAccentMotion.components(accent)
    }

    var animatableData: AnimatablePair<OfflineTrackWeights, OfflineAccentMotion.Channels> {
        get { AnimatablePair(weights, channels) }
        set { weights = newValue.first; channels = newValue.second }
    }

    var body: some View {
        Canvas { context, size in
            guard count > 0, size.width > 0 else { return }
            let gap = min(3, size.width / CGFloat(count) * 0.2)
            let available = size.width - gap * CGFloat(count - 1)
            let extra: CGFloat = count == 1 ? 0 : min(26, available * 0.23)
            let valid = weights.values.filter { (0..<count).contains($0.key) && $0.value > 0 }
            let total = max(1, valid.values.reduce(0, +))
            let expansion = valid.values.reduce(0, +) / total
            let base = (available - extra * CGFloat(expansion)) / CGFloat(count)
            var x: CGFloat = 0
            var inactive = Path()
            var overlays: [(CGRect, Double)] = []
            for n in 0..<count {
                let weight = (valid[n] ?? 0) / total
                let width = base + extra * CGFloat(weight)
                let rect = CGRect(x: x, y: 0, width: width, height: size.height)
                inactive.addRect(rect)
                if weight > 0 { overlays.append((rect, weight)) }
                x += width + gap
            }
            context.fill(inactive, with: .color(.white.opacity(0.16)))
            for (rect, weight) in overlays {
                context.fill(Path(rect), with: .color(OfflineAccentMotion.color(channels).opacity(weight)))
            }
        }.accessibilityHidden(true)
    }
}

/// Keeps intrinsic label width out of the SwiftUI layout. Core Animation owns
/// the loop, and layout recalculates only when text or viewport width changes.
struct OfflineMarqueeTitle: UIViewRepresentable {
    let text: String
    let vinyl: Bool
    let running: Bool

    func makeUIView(context: Context) -> MarqueeView { MarqueeView(frame: .zero) }
    func updateUIView(_ uiView: MarqueeView, context: Context) {
        uiView.configure(text: text, vinyl: vinyl, running: running)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: MarqueeView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 0, height: proposal.height ?? 39)
    }

    static func dismantleUIView(_ uiView: MarqueeView, coordinator: ()) { uiView.stop() }

    final class MarqueeView: UIView {
        private let label = UILabel()
        private var title = ""
        private var vinyl = false
        private var running = false
        private var renderedWidth: CGFloat = -1
        private let animationKey = "spectrum.marquee"

        override init(frame: CGRect) {
            super.init(frame: frame)
            clipsToBounds = true
            isAccessibilityElement = true
            accessibilityTraits = [.staticText, .header]
            label.isAccessibilityElement = false
            label.numberOfLines = 1
            label.textColor = UIColor(red: 244.0/255, green: 244.0/255, blue: 241.0/255, alpha: 1)
            addSubview(label)
        }

        required init?(coder: NSCoder) { return nil }

        func configure(text: String, vinyl: Bool, running: Bool) {
            guard title != text || self.vinyl != vinyl || self.running != running else { return }
            title = text
            self.vinyl = vinyl
            self.running = running
            label.text = text
            accessibilityLabel = text
            let font = UIFont.systemFont(ofSize: 30, weight: vinyl ? .bold : .heavy)
            if !vinyl, let slanted = font.fontDescriptor.withSymbolicTraits(.traitItalic) {
                label.font = UIFont(descriptor: slanted, size: 30)
            } else { label.font = font }
            renderedWidth = -1
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.width > 0, renderedWidth != bounds.width else { return }
            renderedWidth = bounds.width
            stop()
            let textWidth = ceil(label.intrinsicContentSize.width) + 2
            label.frame = CGRect(x: 0, y: 0, width: max(bounds.width, textWidth), height: bounds.height)
            let overflow = max(0, textWidth - bounds.width)
            guard overflow > 2, running else { return }
            let pause = 0.95
            let travel = max(0.60, Double(overflow) / 30)
            let duration = 2 * (pause + travel)
            let animation = CAKeyframeAnimation(keyPath: "transform.translation.x")
            animation.values = [0, 0, -Double(overflow), -Double(overflow), 0]
            animation.keyTimes = [0, pause / duration, 0.5, (2 * pause + travel) / duration, 1].map { NSNumber(value: $0) }
            animation.duration = duration
            animation.calculationMode = .linear
            animation.repeatCount = .infinity
            label.layer.add(animation, forKey: animationKey)
        }

        func stop() { label.layer.removeAnimation(forKey: animationKey) }
    }
}
