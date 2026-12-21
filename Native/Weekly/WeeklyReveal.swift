import SwiftUI
import UIKit

private struct WeeklyBounds: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

// Hide just the source (including its border) in the frame that the
// moving avatar takes over. The anchor must remain in the layout.
struct WeeklyDrag: EnvironmentKey {
    let fraction: CGFloat
    let distance: CGFloat
    static let defaultValue = WeeklyDrag(fraction: 0, distance: 0)
}

extension EnvironmentValues {
    var weeklyDrag: WeeklyDrag {
        get { self[WeeklyDrag.self] }
        set { self[WeeklyDrag.self] = newValue }
    }
}

struct WeeklyFollowingSettings: ViewModifier {
    @Environment(\.weeklyDrag) private var drag
    func body(content: Content) -> some View {
        content.offset(y: drag.distance).opacity(max(0, 1 - 1.95 * Double(drag.fraction)))
    }
}

private struct WeeklySourceFace: ViewModifier {
    @Environment(\.weeklyDrag) private var drag
    let key: String

    func body(content: Content) -> some View {
        content.opacity(drag.fraction > 0 ? 0 : 1)
            .anchorPreference(key: WeeklyBounds.self, value: .bounds) { [key: $0] }
    }
}

struct WeeklyTravel: PreferenceKey {
    static var defaultValue: CGFloat { 0 }
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

extension View {
    func weeklyBanner() -> some View {
        // Writing a new preference here would discard the nested avatar
        // anchor and put the moving image at its destination on frame one.
        transformAnchorPreference(key: WeeklyBounds.self, value: .bounds) { bounds, banner in
            bounds["banner"] = banner
        }.padding(.bottom, 44)
    }

    func weeklyFace(inBanner: Bool = false) -> some View {
        modifier(WeeklySourceFace(key: inBanner ? "bannerFace" : "face"))
    }

    func weeklyReveal(profile: AccountProfile?, enabled: Bool = true) -> some View {
        modifier(WeeklyReveal(profile: profile, enabled: enabled))
    }
}

/// Keep the presentation value during a spring so a new gesture can interrupt it.
@MainActor private final class WeeklyPull: NSObject, ObservableObject {
    @Published var value: CGFloat = 0
    @Published var pressed = false
    private var initial: CGFloat = 0
    private var target: CGFloat = 0
    private var settled = false
    private var spring: CADisplayLink?
    private var velocity: CGFloat = 0
    private var frequency: CGFloat = 0
    private var last: CFTimeInterval = 0

    func gesture(span: CGFloat, theme: WeeklyTheme, motion: Bool, minimumDistance: CGFloat = 0) -> some Gesture {
        DragGesture(minimumDistance: minimumDistance, coordinateSpace: .global)
            .onChanged { [weak self] event in
                guard let self else { return }
                if !pressed {
                    stop()
                    pressed = true
                    initial = value
                    settled = target == 1
                }
                let delta = event.translation.height
                if abs(delta) > 4 { value = min(1, max(0, initial + delta / span)) }
            }
            .onEnded { [weak self] event in
                guard let self else { return }
                let dy = event.translation.height
                let speed = event.predictedEndTranslation.height - dy
                var open = settled
                if abs(dy) >= 5 {
                    if settled {
                        open = !(dy < -min(59, span * 0.19) || (dy < -12 && speed < -65) || value < 0.55)
                    } else {
                        open = dy > min(60, span * 0.2) || (dy > 12 && speed > 65) || value > 0.53
                    }
                }
                settle(open, theme: theme, motion: motion)
            }
    }

    func settle(_ open: Bool, theme: WeeklyTheme, motion: Bool) {
        stop()
        pressed = false
        target = open ? 1 : 0
        guard motion, value != target else { value = target; return }
        let duration: CGFloat = open ? (theme.glass ? 0.46 : 0.38) : 0.25
        frequency = 7.6 / (duration * (0.56 + 0.44 * abs(target - value)))
        last = CACurrentMediaTime()
        velocity = 0
        let link = CADisplayLink(target: self, selector: #selector(frame(_:)))
        spring = link
        link.add(to: .main, forMode: .common)
    }

    @objc private func frame(_ link: CADisplayLink) {
        let dt = min(0.06, max(0, CGFloat(link.targetTimestamp - last)))
        last = link.targetTimestamp
        // Closed-form critical damping is stable across 60/120 Hz and missed frames.
        let displacement = value - target
        let rate = velocity + frequency * displacement
        let decay = exp(-frequency * dt)
        velocity = (velocity - rate * frequency * dt) * decay
        let next = target + (displacement + rate * dt) * decay
        if abs(next - target) < 0.001 {
            value = target
            stop()
        } else { value = next }
    }
    private func stop() { spring?.invalidate(); spring = nil }
}

private struct WeeklyReveal: ViewModifier {
    let profile: AccountProfile?
    let enabled: Bool
    @Environment(\.weeklyProfilePalette) private var palette
    @StateObject private var pull = WeeklyPull()
    @StateObject private var model = WeeklyReportModel()
    @AppStorage(MusicAppearance.key) private var appearance = MusicAppearance.spectrum
    @AppStorage(WeeklyPreference.motion) private var animate = true
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    @State private var calendar = false
    @State private var distance: CGFloat = 0
#if SPECTRUM_VISUAL_CAPTURE
    @Environment(\.weeklyDragSample) private var sample
#endif
    private var theme: WeeklyTheme { appearance.effective }
    private var motion: Bool { animate && !reduced }
    private var progress: CGFloat { enabled ? pull.value : 0 }
    private var fade: CGFloat {
        let t = min(1, max(0, (progress - 0.1) / 0.9))
        return t * t * (3 - 2 * t)
    }
    private func avatar(_ size: CGFloat) -> ProfileAvatar {
        ProfileAvatar(symbol: profile?.avatar ?? "music.note", jpeg: profile?.avatarJpeg, size: size,
                      nickname: profile?.nickname, accountID: profile?.id)
    }
    private func settle(_ open: Bool) { pull.settle(open, theme: theme, motion: motion) }

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(progress == 0)
            .accessibilityHidden(progress > 0)
            .environment(\.weeklyDrag, WeeklyDrag(fraction: progress, distance: motion ? progress * distance : 0))
            .overlayPreferenceValue(WeeklyBounds.self) { bounds in
                GeometryReader { geo in
                    if enabled, let anchor = bounds["banner"] {
                        let banner = geo[anchor]
                        let source = bounds["bannerFace"] ?? bounds["face"]
                        overlay(geo.size, banner: banner, face: source.map { geo[$0] },
                                inBanner: bounds["bannerFace"] != nil)
                    }
                }
            }
            .preference(key: WeeklyTravel.self, value: progress)
            .onAppear {
#if SPECTRUM_VISUAL_CAPTURE
                if let sample {
                    model.fixture(sample.weeks, index: 4)
                    pull.value = sample.fraction
                    return
                }
#endif
                if enabled { model.refresh() }
            }
            .onReceive(NotificationCenter.default.publisher(for: SpectrumStatistics.didChange)) { _ in
                if progress > 0 { model.refresh() }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                if enabled { model.refresh() }
            }
            .onChange(of: pull.pressed) { pressed in if pressed && progress == 0 { model.refresh() } }
            .onChange(of: phase) { new in
                if new == .active && enabled { model.refresh() }
                if new != .active && pull.pressed { settle(progress >= 0.5) }
            }
            .onChange(of: enabled) { on in
                if !on { calendar = false; pull.settle(false, theme: theme, motion: false) }
            }
    }

    private func overlay(_ size: CGSize, banner: CGRect, face: CGRect?, inBanner: Bool) -> some View {
        let landscape = size.height <= 510 && size.width >= 540
        let width = min(size.width, landscape ? 900 : 510)
        let inset = (size.width - width) / 2
        let padding = theme.pad(width, landscape: landscape)
        let leading = inset + padding
        let start = min(banner.maxY - 1, size.height - 70)
        let span = max(1, size.height - 45 - start)
        let edge = start + progress * span
        let top = start + (64 - start) * fade
        let clip = max(0, min(size.height - 64, edge - top + 51 * pow(fade, 5)))
        let close = { settle(false) }
        let headerFade = max(0, (fade - 0.65) / 0.35)
        let handleVisible = progress > 0 || (banner.maxY >= 0 && banner.maxY <= size.height)
        let avatarEnd = CGPoint(x: leading + 18, y: 32)
        let avatarStart = face.map { CGPoint(x: $0.midX, y: $0.midY) } ?? avatarEnd
        let travel = motion ? fade : (progress < 0.5 ? CGFloat.zero : 1)
        let profileRing = !inBanner && profile != nil && face != nil
        let insetAtSource: CGFloat = inBanner ? 4 : (profileRing ? 5 : 0)
        let sourceDiameter = max(1, (face?.width ?? 36) - 2 * insetAtSource)
        let diameter = sourceDiameter + (36 - sourceDiameter) * travel
        let sourceStroke: CGFloat = profileRing ? 1.5 : (inBanner && theme != .classic ? 2 : 0)
        let border: Color = profile != nil ? ProfileAppearance.decode(profile?.appearance).accent(palette) : .white
        return ZStack(alignment: .topLeading) {
            if progress > 0 {
                // Fade *over* the opaque settings/profile surface. Fading the
                // surface itself exposes the live player behind it mid-drag.
                theme.base.opacity(min(1, Double(fade) * 1.45))
                    .ignoresSafeArea().allowsHitTesting(false)
                if theme.glass {
                    WeeklyArt(id: model.week.track.dropFirst().first?.trackID ?? model.week.track.first?.trackID)
                        .saturation(1.7).blur(radius: 56).opacity(0.37)
                        .overlay(LinearGradient(colors: [.clear, .black.opacity(0.83)], startPoint: .top, endPoint: .bottom))
                        .compositingGroup().opacity(Double(fade))
                        .ignoresSafeArea().allowsHitTesting(false)
                }
                WeeklyReport(model: model, theme: theme, name: profile?.nickname ?? L10n.text("Profile"),
                             avatar: avatar(30), width: width, landscape: landscape, motion: motion,
                             progress: progress, calendar: $calendar)
                    .frame(width: width, height: max(0, size.height - 64))
                    .background(theme.glass ? Color.clear : theme.base)
                    .mask(alignment: .top) {
                        RoundedRectangle(cornerRadius: theme.radius * (1 - fade))
                            .frame(width: max(0, width - 2 * max(0, banner.minX - inset) * (1 - fade)), height: clip)
                    }
                    .offset(x: inset, y: top)
                    .allowsHitTesting(progress == 1 && !calendar)
                    .accessibilityHidden(progress < 1 || calendar)
                WeeklyHeader(theme: theme, width: width, landscape: landscape, close: close,
                             showsClose: false)
                    .frame(width: width, height: 64)
                    .opacity(Double(headerFade)).offset(x: inset)
                    .accessibilityHidden(progress < 1 || calendar)
                    .allowsHitTesting(false)
                Color.clear
                    .frame(width: max(0, width - padding - 48), height: 64)
                    .contentShape(Rectangle())
                    .gesture(pull.gesture(span: span, theme: theme, motion: motion))
                    .allowsHitTesting((progress == 1 || pull.pressed) && !calendar)
                    .accessibilityHidden(true)
                    .offset(x: inset)
                // Keep the native 44-point target above the report and out of
                // the drag recognizer's host. Its accessibility frame is real.
                WeeklyCloseChrome(theme: theme, close: close)
                    .frame(width: 44, height: 44)
                    .opacity(Double(headerFade))
                    .allowsHitTesting(progress == 1 && !calendar)
                    .accessibilityHidden(progress < 1 || calendar)
                    .offset(x: inset + width - padding - 44, y: 10)
                    .zIndex(calendar ? 0 : 1)
                avatar(diameter)
                    .padding(insetAtSource * (1 - travel))
                    .overlay(Circle().strokeBorder(border, lineWidth: sourceStroke + (1 - sourceStroke) * travel))
                    .position(x: avatarStart.x + (avatarEnd.x - avatarStart.x) * travel,
                              y: avatarStart.y + (avatarEnd.y - avatarStart.y) * travel)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            // Only the real 148 × 48 control owns drag and accessibility.
            // A window-wide accessibility action can hide the header close target.
            Button {
                if progress == 0 { model.refresh() }
                settle(progress < 0.5)
            } label: {
                WeeklyHandle(theme: theme, progress: progress)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(width: 148, height: 48)
            .highPriorityGesture(pull.gesture(span: span, theme: theme, motion: motion, minimumDistance: 5))
            .accessibilityLabel(progress > 0.5 ? L10n.text("Close weekly recap") : L10n.text("Weekly recap"))
            .accessibilityIdentifier("weekly.handle")
            .accessibilityAction(.escape) { if progress > 0 { close() } }
            .opacity(handleVisible ? 1 : 0)
            .allowsHitTesting(handleVisible && !calendar)
            .accessibilityHidden(!handleVisible || calendar)
            .offset(x: banner.midX * (1 - fade) + size.width * 0.5 * fade - 74, y: edge)
            if calendar {
                WeeklyPicker(model: model, theme: theme) {
                    withAnimation(motion ? SpectrumStyle.closeMotion : nil) { calendar = false }
                }.frame(width: width, height: size.height).offset(x: inset)
                    .transition(.opacity.combined(with: .offset(y: 48)))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .onAppear { distance = span }
        .onChange(of: span) { distance = $0 }
    }
}

struct WeeklyHeader: View {
    let theme: WeeklyTheme
    let width: CGFloat
    let landscape: Bool
    let close: () -> Void
    var showsClose = true
    @AccessibilityFocusState private var focused: Bool
    var body: some View {
        HStack(spacing: width <= 370 ? 8 : 12) {
            Color.clear.frame(width: 36, height: 36)
            Text(L10n.text("Weekly recap")).textCase(theme.apple ? nil : .uppercase)
                .font(theme.font(theme == .classic ? 18 : min(24, max(19, width * 0.056)), .bold, display: true))
                .tracking(-0.45).lineLimit(1).minimumScaleFactor(0.65)
                .frame(maxWidth: .infinity, alignment: theme == .classic ? .center : .leading)
                .accessibilityAddTraits(.isHeader).accessibilityFocused($focused)
            if showsClose {
                WeeklyCloseChrome(theme: theme, close: close)
            } else {
                Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
            }
        }.padding(.horizontal, theme.pad(width, landscape: landscape)).foregroundStyle(.white)
            .task {
                try? await Task.sleep(nanoseconds: 450_000_000)
                if !Task.isCancelled { focused = true }
            }
    }
}

private struct WeeklyCloseChrome: View {
    let theme: WeeklyTheme
    let close: () -> Void

    var body: some View {
        Button(action: close) {
            Image(systemName: "xmark").font(.system(size: 17, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .weeklyMaterial(theme, radius: theme.apple ? 22 : 0, fill: theme.panel, interactive: true)
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .overlay {
            WeeklyCloseInput(close: close)
                .frame(width: 44, height: 44)
        }
    }
}

private struct WeeklyCloseInput: UIViewRepresentable {
    let close: () -> Void

    func makeUIView(context: Context) -> Target {
        let button = Target(type: .custom)
        button.isAccessibilityElement = true
        button.accessibilityIdentifier = "weekly.close"
        button.accessibilityLabel = L10n.text("Close weekly recap")
        button.accessibilityTraits = .button
        button.addTarget(button, action: #selector(Target.activate), for: .touchUpInside)
        return button
    }

    func updateUIView(_ button: Target, context: Context) { button.close = close }

    final class Target: UIButton {
        var close: () -> Void = {}
        @objc func activate() { close() }
        override func accessibilityActivate() -> Bool { activate(); return true }
        override func accessibilityPerformEscape() -> Bool { activate(); return true }
    }
}
