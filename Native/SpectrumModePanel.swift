import SwiftUI
import UIKit

/// Persistent navigation below the clipped scene viewport. No playback state.
struct SpectrumModePanel: View {
    let musicMode: Bool
    let selectedTab: Int
    let accent: Color
    let canSwitchMode: Bool
    let onSelect: (Int) -> Void
    let onSwitchMode: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var tracking = false

    private var titles: [String] {
        [L10n.text(musicMode ? "Music library" : "Profile"),
         L10n.text(musicMode ? "Player" : "Play"), L10n.text("Settings")]
    }

    private func face(_ i: Int) -> some View {
        VStack(spacing: 4) {
            ModeVector(index: i, progress: musicMode ? 1 : 0)
                .frame(width: 21, height: 21)
                .animation(reduced ? nil : .timingCurve(1.0/3, 0, 2.0/3, 1, duration: 0.44), value: musicMode)
            Text(verbatim: titles[i]).font(.system(size: 12, weight: .bold))
                .lineLimit(1).minimumScaleFactor(0.75)
                .id(titles[i]).transition(.asymmetric(insertion: .offset(y: 3).combined(with: .opacity), removal: .identity))
                .animation(reduced ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.17), value: musicMode)
        }
        .foregroundColor(selectedTab == i ? SpectrumStyle.base : Color(red: 0.773, green: 0.776, blue: 0.765))
        .animation(reduced ? nil : .easeInOut(duration: 0.2), value: selectedTab)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    private func center(_ width: CGFloat) -> some View {
        ZStack {
            ModeHoldButton(accent: accent, selected: selectedTab == 1, enabled: canSwitchMode,
                           reduced: reduced, tracking: $tracking, select: { onSelect(1) }, commit: onSwitchMode)
            face(1).allowsHitTesting(false)
        }
        .frame(width: width)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: titles[1]))
        .accessibilityAddTraits(selectedTab == 1 ? [.isButton, .isSelected] : [.isButton])
        .accessibilityAction { onSelect(1) }
        .accessibilityAction(named: Text(verbatim: L10n.text(musicMode ? "Return to game" : "Open player"))) {
            if canSwitchMode { onSwitchMode() }
        }
    }

    private func side(_ i: Int, width: CGFloat) -> some View {
        Button { if !tracking { onSelect(i) } } label: { face(i) }
            .buttonStyle(.plain)
            .frame(width: width)
            .accessibilityAddTraits(selectedTab == i ? .isSelected : [])
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width / 3
            ZStack(alignment: .leading) {
                SpectrumStyle.surface
                SpectrumSlant(left: selectedTab == 0 ? 0 : 0.18, right: selectedTab == 2 ? 0 : 0.18)
                    .fill(accent)
                    .animation(reduced ? nil : .easeInOut(duration: 0.42), value: accent)
                    .frame(width: max(0, width - 8), height: 50)
                    .animation(reduced ? nil : .easeInOut(duration: 0.24), value: selectedTab)
                    .offset(x: width * CGFloat(selectedTab) + 4)
                    .animation(reduced ? nil : .timingCurve(0.16, 0.76, 0.25, 1, duration: 0.28), value: selectedTab)
                HStack(spacing: 0) {
                    side(0, width: width)
                    center(width)
                    side(2, width: width)
                }
            }
        }
        .frame(height: 62).padding(.horizontal, 8).padding(.vertical, 2)
    }
}

/// Four sourced polylines, the outlined play glyph, and three split slider rails.
private struct ModeVector: View, Animatable {
    let index: Int
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    private static let profile: [[CGFloat]] = [
        [5,8,8,3,16,3,19,8], [19,8,16,13,8,13,5,8],
        [3,21,3,17,8,14,16,14,21,17,21,21,3,21],
        [16,14,16,14,21,17,21,21,21,21,21,21,21,21]
    ]
    private static let library: [[CGFloat]] = [
        [3,5,8,5,16,5,21,5], [21,10,16,10,8,10,3,10],
        [3,20,3,15,8,15,16,15,21,15,21,20,3,20],
        [16,15,16,15,16,15,16,20,16,20,16,20,16,20]
    ]
    private func line(_ values: [CGFloat], close: Bool = false) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: values[0], y: values[1]))
        for i in stride(from: 2, to: values.count, by: 2) {
            path.addLine(to: CGPoint(x: values[i], y: values[i+1]))
        }
        if close { path.closeSubpath() }
        return path
    }

    var body: some View {
        Canvas { ctx, size in
            ctx.scaleBy(x: size.width / 24, y: size.height / 24)
            let stroke = StrokeStyle(lineWidth: 1.7, lineCap: .square, lineJoin: .miter)
            let t = min(1, max(0, progress))
            if index == 0 {
                for i in Self.profile.indices {
                    let points = zip(Self.profile[i], Self.library[i]).map { a, b in a + (b-a)*t }
                    if i == 3 { ctx.opacity = Double(t) }
                    ctx.stroke(line(points), with: .foreground, style: stroke)
                }
            } else if index == 1 {
                let triangle = line([6-t,3,21,12,6-t,21], close: true)
                ctx.opacity = Double(max(0,(t-0.35)/0.65))
                ctx.fill(triangle, with: .foreground)
                ctx.opacity = 1
                ctx.stroke(triangle, with: .foreground, style: stroke)
                ctx.opacity = Double(min(1,(1-t)/0.35))
                let x = 2+3*t
                ctx.stroke(line([x,6-3*t,x,18+3*t]), with: .foreground, style: stroke)
            } else {
                let starts: [CGFloat] = [7,15,7]
                let ends: [CGFloat] = [14,5,12]
                for i in starts.indices {
                    let x = starts[i] + (ends[i]-starts[i])*t
                    let y = CGFloat(6+i*6)
                    ctx.stroke(line([3,y,x,y]), with: .foreground, style: stroke)
                    ctx.stroke(line([x+5,y,21,y]), with: .foreground, style: stroke)
                    ctx.stroke(Path(CGRect(x: x, y: y-3, width: 5, height: 6)), with: .foreground, style: stroke)
                }
            }
        }
    }
}

struct ModeHoldButton: UIViewRepresentable {
    let accent: Color
    let selected: Bool
    let enabled: Bool
    let reduced: Bool
    @Binding var tracking: Bool
    let select: () -> Void
    let commit: () -> Void
    var glass = false
    @Environment(\.accessibilityReduceTransparency) private var solid

    func makeUIView(context: Context) -> ModeHoldControl { ModeHoldControl(frame: .zero) }
    func updateUIView(_ ui: ModeHoldControl, context: Context) {
        ui.glass = glass
        if glass {
            ui.tint = UIColor.white.withAlphaComponent(solid ? 0.30 : 0.18)
        } else {
            let color = selected ? SpectrumStyle.mix(accent, .white, 0.4) : SpectrumStyle.mix(accent, SpectrumStyle.base, 0.6)
            ui.tint = UIColor(color)
        }
        ui.reduced = reduced
        ui.select = select
        ui.commit = commit
        ui.stateChanged = { tracking = $0 }
        ui.canHold = enabled
    }
    static func dismantleUIView(_ ui: ModeHoldControl, coordinator: ()) { ui.stop() }
}

/// The glass dock already supplies the material. Grow a translucent selection
/// over it, keeping the slanted mask for the original Spectrum control.
final class ModeHoldControl: UIControl {
    private let fill = CAShapeLayer()
    private let slantMask = CALayer()
    private let lens = CAGradientLayer()
    private var reveal: CALayer { glass ? lens : slantMask }
    private var indicatorFrame: CGRect {
        glass ? bounds.insetBy(dx: 2.5, dy: 1) : bounds.insetBy(dx: 4, dy: 6)
    }
    private var origin: CGPoint?
    private var started: CFTimeInterval = 0
    private static let feedbackDelay: CFTimeInterval = 0.30
    private var pendingHold: Timer?
    private var full = false
    private var display: CADisplayLink?
    var glass = false { didSet { if oldValue != glass { setNeedsLayout() } } }
    var tint: UIColor = .clear {
        didSet {
            if glass { lens.backgroundColor = tint.cgColor }
            else { fill.fillColor = tint.cgColor }
        }
    }
    var select: () -> Void = {}
    var commit: () -> Void = {}
    var stateChanged: (Bool) -> Void = { _ in }
    var reduced = false
    var canHold = true {
        didSet {
            if oldValue && !canHold && origin != nil {
                cancelPress()
            }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        slantMask.backgroundColor = UIColor.white.cgColor
        slantMask.anchorPoint = .zero
        fill.mask = slantMask
        layer.addSublayer(fill)
        lens.anchorPoint = .zero
        lens.colors = [UIColor.white.withAlphaComponent(0.10).cgColor, UIColor.white.withAlphaComponent(0).cgColor]
        lens.borderColor = UIColor.white.withAlphaComponent(0.24).cgColor
        lens.borderWidth = 0.5
        layer.addSublayer(lens)
        NotificationCenter.default.addObserver(self, selector: #selector(cancelPress),
            name: UIApplication.willResignActiveNotification, object: nil)
    }
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lens.isHidden = !glass
        fill.isHidden = glass
        let frame = indicatorFrame
        if glass {
            lens.position = frame.origin
            lens.cornerRadius = frame.height / 2
        } else {
            fill.frame = frame
            fill.path = SpectrumSlant(left: 0.18, right: 0.18).path(in: fill.bounds).cgPath
        }
        reveal.bounds.size.height = frame.height
#if SPECTRUM_VISUAL_CAPTURE
        if glass && ProcessInfo.processInfo.environment["SPECTRUM_QA_CASE"] == "settings-hold-liquid" {
            width(frame.width * 0.68)
        }
#endif
        CATransaction.commit()
    }

    private func width(_ value: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        reveal.bounds.size.width = value
        CATransaction.commit()
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        guard origin == nil else { return false }
        origin = touch.location(in: nil)
        stateChanged(true)
        reveal.removeAnimation(forKey: "retract")
        guard canHold else { return true }
        started = CACurrentMediaTime()
        // A regular tab tap should never start a fill or a retraction.
        let timer = Timer(timeInterval: Self.feedbackDelay, target: self, selector: #selector(startHold(_:)),
                          userInfo: nil, repeats: false)
        pendingHold = timer
        RunLoop.main.add(timer, forMode: .common)
        return true
    }

    @objc private func startHold(_ timer: Timer) {
        guard timer === pendingHold else { return }
        pendingHold = nil
        guard canHold, origin != nil else { cancelPress(); return }
        let tick = CADisplayLink(target: self, selector: #selector(updateHold))
        display = tick
        tick.add(to: .main, forMode: .common)
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        guard let origin else { return false }
        let p = touch.location(in: nil)
        if hypot(p.x-origin.x,p.y-origin.y) > 24 {
            cancelPress()
            return false
        }
        return true
    }

    // Measure both thresholds from touch-down, including on a busy run loop.
    static func indicatorProgress(after elapsed: CFTimeInterval) -> CGFloat {
        let duration: CFTimeInterval = 0.65
        return CGFloat(min(1, max(0, (elapsed - feedbackDelay) / (duration - feedbackDelay))))
    }

    @objc private func updateHold() {
        guard canHold, origin != nil else { cancelPress(); return }
        if full { finish(confirmed: true); return }
        let fraction = Self.indicatorProgress(after: CACurrentMediaTime() - started)
        width(indicatorFrame.width * fraction)
        full = fraction >= 1
    }

    private func finish(confirmed: Bool) {
        guard origin != nil else { return }
        let from = reveal.bounds.width
        stop()
        if !reduced && from > 0 {
            let retract = CABasicAnimation(keyPath: "bounds.size.width")
            retract.fromValue = from
            retract.toValue = 0
            retract.duration = confirmed ? 0.24 : 0.18
            retract.timingFunction = CAMediaTimingFunction(controlPoints: 1.0/3, 2.0/3, 2.0/3, 1)
            reveal.add(retract, forKey: "retract")
        }
        stateChanged(false)
        if confirmed { commit() }
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        guard origin != nil else { return }
        let confirmed = full && canHold
        finish(confirmed: confirmed)
        if !confirmed { select() }
    }

    @objc private func cancelPress() { finish(confirmed: false) }
    override func cancelTracking(with event: UIEvent?) { cancelPress() }
    func stop() {
        pendingHold?.invalidate()
        pendingHold = nil
        display?.invalidate()
        display = nil
        origin = nil
        full = false
        reveal.removeAllAnimations()
        width(0)
    }
}
