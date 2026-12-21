import SwiftUI

private struct WeeklyBounds: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

struct WeeklyTravel: PreferenceKey {
    static var defaultValue: CGFloat { 0 }
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct WeeklyProgress: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var weeklyProgress: CGFloat {
        get { self[WeeklyProgress.self] }
        set { self[WeeklyProgress.self] = newValue }
    }
}

extension View {
    func weeklyBanner() -> some View {
        anchorPreference(key: WeeklyBounds.self, value: .bounds) { ["banner": $0] }
            .padding(.bottom, 44)
    }

    func weeklyFace() -> some View {
        modifier(WeeklyFaceAnchor())
    }

    func weeklyReveal(profile: AccountProfile?, enabled: Bool = true) -> some View {
        modifier(WeeklyReveal(profile: profile, enabled: enabled))
    }
}

private struct WeeklyFaceAnchor: ViewModifier {
    @Environment(\.weeklyProgress) private var progress
    func body(content: Content) -> some View {
        content.opacity(progress > 0 ? 0 : 1)
            .anchorPreference(key: WeeklyBounds.self, value: .bounds) { ["face": $0] }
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

    func gesture(span: CGFloat, theme: WeeklyTheme, motion: Bool, toggle: Bool) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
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
                if abs(dy) < 5 { if toggle { open.toggle() } }
                else if settled { open = !(dy < -min(59, span * 0.19) || (dy < -12 && speed < -65) || value < 0.55) }
                else { open = dy > min(60, span * 0.2) || (dy > 12 && speed > 65) || value > 0.53 }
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
    @StateObject private var pull = WeeklyPull()
    @StateObject private var model = WeeklyReportModel()
    @AppStorage(MusicAppearance.key) private var appearance = MusicAppearance.spectrum
    @AppStorage(WeeklyPreference.motion) private var animate = true
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    @State private var calendar = false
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
            .environment(\.weeklyProgress, progress)
            .allowsHitTesting(progress == 0)
            .accessibilityHidden(progress > 0)
            .opacity(1 - min(1, Double(fade) * 1.45))
            .overlayPreferenceValue(WeeklyBounds.self) { bounds in
                GeometryReader { geo in
                    if enabled, let anchor = bounds["banner"] {
                        let banner = geo[anchor]
                        let face = bounds["face"].map { geo[$0] } ?? .zero
                        overlay(geo.size, banner: banner, face: face)
                    }
                }
            }
            .preference(key: WeeklyTravel.self, value: progress)
            .onAppear { if enabled { model.refresh() } }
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

    private func overlay(_ size: CGSize, banner: CGRect, face: CGRect) -> some View {
        let landscape = size.height <= 510 && size.width >= 540
        let width = min(size.width, landscape ? 900 : 510)
        let inset = (size.width - width) / 2
        let leading = inset + theme.pad(width, landscape: landscape)
        let start = min(banner.maxY - 1, size.height - 70)
        let span = max(1, size.height - 45 - start)
        let edge = start + progress * span
        let top = start + (64 - start) * fade
        let clip = max(0, min(size.height - 64, edge - top + 51 * pow(fade, 5)))
        let close = { settle(false) }
        return ZStack(alignment: .topLeading) {
            if progress > 0 {
                theme.base.opacity(Double(fade)).ignoresSafeArea().allowsHitTesting(false)
                if theme.glass {
                    WeeklyArt(id: model.week.track.dropFirst().first?.trackID ?? model.week.track.first?.trackID)
                        .saturation(1.7).blur(radius: 56).opacity(0.37 * Double(fade))
                        .overlay(LinearGradient(colors: [.clear, .black.opacity(0.83)], startPoint: .top, endPoint: .bottom))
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
                WeeklyHeader(theme: theme, width: width, landscape: landscape, close: close)
                    .frame(width: width, height: 64)
                    .overlay(alignment: .leading) {
                        // Keep the drag area separate from the trailing close button.
                        Color.clear.frame(width: max(0, width - theme.pad(width, landscape: landscape) - 48))
                            .contentShape(Rectangle())
                            .gesture(pull.gesture(span: span, theme: theme, motion: motion, toggle: false))
                            .accessibilityHidden(true)
                    }
                    .opacity(Double(max(0, (fade - 0.65) / 0.35))).offset(x: inset)
                    .allowsHitTesting((progress == 1 || pull.pressed) && !calendar)
                    .accessibilityHidden(progress < 1 || calendar)
                avatar(36).overlay(Circle().stroke(.white, lineWidth: 1))
                    .scaleEffect(1 + (max(36, face.width) / 36 - 1) * (1 - fade))
                    .position(x: face.midX * (1 - fade) + (leading + 18) * fade,
                              y: face.midY * (1 - fade) + 32 * fade)
                    .opacity(face.isEmpty ? Double(fade) : 1).allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            // Applying a gesture after position() expands its accessibility
            // frame to the full overlay. Move the bounded control as a unit.
            WeeklyHandle(theme: theme, motion: motion, pressed: pull.pressed, raised: progress > 0.82)
                .frame(width: 148, height: 48)
                .contentShape(Rectangle())
                .gesture(pull.gesture(span: span, theme: theme, motion: motion, toggle: true))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(progress > 0.5 ? L10n.text("Close weekly recap") : L10n.text("Weekly recap"))
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("weekly.handle")
                .accessibilityAction { model.refresh(); settle(progress < 0.5) }
                .opacity((banner.maxY < 0 || banner.maxY > size.height) && progress == 0 ? 0 : 1)
                .allowsHitTesting(!calendar)
                .accessibilityHidden(calendar)
                .offset(x: banner.midX * (1 - fade) + size.width * 0.5 * fade - 74, y: edge)
            if calendar {
                WeeklyPicker(model: model, theme: theme) {
                    withAnimation(motion ? SpectrumStyle.closeMotion : nil) { calendar = false }
                }.frame(width: width, height: size.height).offset(x: inset)
                    .transition(.opacity.combined(with: .offset(y: 48)))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .accessibilityAction(.escape) { if calendar { calendar = false } else { close() } }
    }
}

struct WeeklyHeader: View {
    let theme: WeeklyTheme
    let width: CGFloat
    let landscape: Bool
    let close: () -> Void
    @AccessibilityFocusState private var focused: Bool
    var body: some View {
        HStack(spacing: width <= 370 ? 8 : 12) {
            Color.clear.frame(width: 36, height: 36)
            Text(L10n.text("Weekly recap")).textCase(theme.apple ? nil : .uppercase)
                .font(theme.font(theme == .classic ? 18 : min(24, max(19, width * 0.056)), .bold, display: true))
                .tracking(-0.45).lineLimit(1).minimumScaleFactor(0.65)
                .frame(maxWidth: .infinity, alignment: theme == .classic ? .center : .leading)
                .accessibilityAddTraits(.isHeader).accessibilityFocused($focused)
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 17, weight: .medium))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
                    .weeklyMaterial(theme, radius: theme.apple ? 22 : 0, fill: theme.panel, interactive: true)
            }.buttonStyle(.plain).accessibilityLabel(L10n.text("Close weekly recap"))
                .accessibilityIdentifier("weekly.close")
                .keyboardShortcut(.cancelAction)
        }.padding(.horizontal, theme.pad(width, landscape: landscape)).foregroundStyle(.white)
            .task {
                try? await Task.sleep(nanoseconds: 450_000_000)
                if !Task.isCancelled { focused = true }
            }
    }
}
