import SwiftUI
import UIKit

/// A single drawing layer, including the interpolated selection during a swipe.
struct OfflineTrackStrip: View, Animatable {
    let count: Int
    let current: Int?
    let destination: Int
    var fraction: CGFloat
    let accent: Color

    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    var body: some View {
        Canvas { context, size in
            guard count > 0, size.width > 0 else { return }
            let gap = min(3, size.width / CGFloat(count) * 0.2)
            let available = size.width - gap * CGFloat(count - 1)
            let extra: CGFloat = count == 1 || current == nil ? 0 : min(26, available * 0.23)
            let base = (available - extra) / CGFloat(count)
            let progress = min(1, max(0, fraction))
            var x: CGFloat = 0
            var inactive = Path()
            var active = Path()
            for n in 0..<count {
                let weight = (current == n ? 1 - progress : 0) +
                    (current != nil && destination == n ? progress : 0)
                let width = base + extra * weight
                let rect = CGRect(x: x, y: 0, width: width, height: size.height)
                if weight > 0 { active.addRect(rect) } else { inactive.addRect(rect) }
                x += width + gap
            }
            context.fill(inactive, with: .color(.white.opacity(0.16)))
            context.fill(active, with: .color(accent))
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
