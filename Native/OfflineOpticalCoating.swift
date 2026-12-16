import SwiftUI

/// The Spectrum material-lab finishes, in CSS conic coordinates (0° = 12 o'clock,
/// clockwise). Keep material, reflected light, and vinyl grooves separate.
struct OfflineOpticalCoating: View {
    let repeatMode: OfflineQueue.RepeatMode
    let shuffle: Bool
    let reduced: Bool
    let visible: Bool
    let border: Bool
    var accent: Color = .white
    @State private var epoch = Date()

    private var enabled: Bool { repeatMode != .off || shuffle }
    private var running: Bool { enabled && visible && !reduced }
    private var one: Bool { repeatMode == .one }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !running)) { tick in
            let t = reduced ? 0 : max(0, tick.date.timeIntervalSince(epoch))
            let rotation = t.truncatingRemainder(dividingBy: 16) * 360 / 16
            let reflection = t.truncatingRemainder(dividingBy: 11) * -360 / 11
            // Two opposed sweeps, not two continuous rotating wedges.
            let swing = (1 - cos(t.truncatingRemainder(dividingBy: 7) * 2 * .pi / 7)) / 2
            ZStack {
                if border {
                    Rectangle().strokeBorder(accent, lineWidth: 2)
                        .opacity(shuffle ? 0.62 : 1)
                } else {
                    surface(Self.gradient(Self.base, from: 25 + t.truncatingRemainder(dividingBy: 18) * 20))
                        .opacity(enabled ? 1 : 0)
                }

                ZStack {
                    surface(Self.gradient(border ? Self.borderPrism : Self.prism, from: 10 + rotation))
                        .saturation(one ? 1 : 0.38)
                        .opacity(one ? 1 : 0.72)
                    // Narrow independently drifting specular lines.
                    surface(Self.gradient(Self.specular, from: 90 + reflection))
                        .saturation(one ? 1 : 0.45)
                        .opacity(one ? 0.70 : 0.47)
                        .blendMode(.screen)
                }
                .opacity(repeatMode == .off ? 0 : 1)

                ZStack {
                    surface(Self.gradient(Self.crossA, from: 40 - 55 + 160 * swing))
                    surface(Self.gradient(Self.crossB, from: 130 + 100 - 180 * swing))
                        .blendMode(.screen)
                }
                .compositingGroup()
                .blendMode(.screen)
                .opacity(shuffle ? 0.95 : 0)

                if !border {
                    // Local diffraction rings, confined to two thin angular patches.
                    Canvas { context, size in
                        let d = min(size.width, size.height)
                        let unit = d / 300
                        guard unit > 0 else { return }
                        for index in 0..<12 {
                            let radius = unit * (8.5 + 13 * CGFloat(index))
                            guard radius >= d * 0.18 && radius < d * 0.495 else { continue }
                            func ring(_ r: CGFloat, _ color: Color) {
                                let rect = CGRect(x: size.width / 2 - r, y: size.height / 2 - r,
                                                  width: r * 2, height: r * 2)
                                context.stroke(Path(ellipseIn: rect), with: .color(color), lineWidth: unit * 0.5)
                            }
                            ring(radius, Color(red: 146 / 255.0, green: 191 / 255.0, blue: 1).opacity(0.133))
                            ring(radius + unit * 0.5, Color(red: 1, green: 224 / 255.0, blue: 227 / 255.0).opacity(0.094))
                        }
                    }
                    .mask(Circle().fill(Self.gradient(Self.ringMask, from: rotation)))
                    .blendMode(.screen)
                    .opacity(repeatMode == .off ? 0 : (one ? 1 : 0.19))
                }
            }
            .animation(reduced ? nil : .easeInOut(duration: 0.28), value: repeatMode.rawValue)
            .animation(reduced ? nil : .easeInOut(duration: 0.28), value: shuffle)
        }
        .onChange(of: enabled) { active in
            if active { epoch = Date() }
        }
        .onChange(of: visible) { active in
            if active { epoch = Date() }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func surface(_ finish: AngularGradient) -> some View {
        if border {
            // The original two-point square outline is the only affected area.
            Rectangle().strokeBorder(finish, lineWidth: 2)
        } else {
            Circle().fill(finish)
        }
    }

    // Explicit, nonuniform stops from the approved lab; do not broaden them
    // into evenly spaced rainbow colours. 8-bit RGB values stay in sRGB.
    private struct Stop {
        let angle: Double
        let rgb: UInt32
        let alpha: Double
        init(_ angle: Double, _ rgb: UInt32, _ alpha: Double = 1) {
            self.angle = angle; self.rgb = rgb; self.alpha = alpha
        }
        var color: Color {
            Color(.sRGB, red: Double((rgb >> 16) & 255) / 255,
                  green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255, opacity: alpha)
        }
    }

    private static func gradient(_ stops: [Stop], from: Double) -> AngularGradient {
        AngularGradient(stops: stops.map { .init(color: $0.color, location: CGFloat($0.angle / 360)) },
                        center: .center, angle: .degrees(from - 90))
    }

    private static let base: [Stop] = [
        .init(0, 0x111215), .init(39.6, 0x292b30), .init(82.8, 0x141519),
        .init(147.6, 0x191a1e), .init(216, 0x34363b), .init(255.6, 0x17181b),
        .init(360, 0x111215)
    ]
    private static let prism: [Stop] = [
        .init(0, 0x111317), .init(18, 0x111317), .init(30, 0x211f34),
        .init(38, 0x534389), .init(43, 0x698cf2), .init(47, 0x9acaf1),
        .init(50, 0xa8eee3), .init(53, 0xd9e8b3), .init(57, 0xbd8e83),
        .init(62, 0x763f69), .init(72, 0x251d31), .init(86, 0x111317),
        .init(155, 0x17191e), .init(171, 0x292536), .init(181, 0x8b6898),
        .init(187, 0xdfb4d2), .init(191, 0x98bad2), .init(198, 0x4a537a),
        .init(215, 0x121419), .init(360, 0x111317)
    ]
    // Do not paint the dark vinyl substrate over a theme outline.
    private static let borderPrism: [Stop] = [
        .init(0, 0x211f34, 0), .init(18, 0x211f34, 0), .init(30, 0x211f34, 0.15),
        .init(38, 0x534389, 0.8), .init(43, 0x698cf2), .init(47, 0x9acaf1),
        .init(50, 0xa8eee3), .init(53, 0xd9e8b3), .init(57, 0xbd8e83),
        .init(62, 0x763f69, 0.88), .init(72, 0x251d31, 0.1), .init(86, 0x111317, 0),
        .init(155, 0x17191e, 0), .init(171, 0x292536, 0.1), .init(181, 0x8b6898),
        .init(187, 0xdfb4d2), .init(191, 0x98bad2), .init(198, 0x4a537a, 0.85),
        .init(215, 0x121419, 0), .init(360, 0x111317, 0)
    ]
    private static let specular: [Stop] = [
        .init(0, 0xffffff, 0), .init(27, 0xffffff, 0),
        .init(35, 0xa7d8ff, 17/255.0), .init(37, 0xd8f6ff, 136/255.0),
        .init(40, 0xa1cfff, 34/255.0), .init(48, 0xffffff, 0),
        .init(206, 0xffffff, 0), .init(214, 0xd8d1ff, 68/255.0),
        .init(218, 0xffffff, 0), .init(360, 0xffffff, 0)
    ]
    private static let crossA: [Stop] = [
        .init(0, 0xffffff, 0), .init(12, 0xffffff, 0),
        .init(22, 0xa5baff, 13/255.0), .init(28, 0xc7e8ff, 68/255.0),
        .init(32, 0xe1f1ff, 181/255.0), .init(34, 0xf7faff, 223/255.0),
        .init(37, 0xd2e5ff, 85/255.0), .init(43, 0x788fab, 24/255.0),
        .init(56, 0xffffff, 0), .init(192, 0xffffff, 0),
        .init(208, 0xb3c9f8, 51/255.0), .init(214, 0xe1f5ff, 102/255.0),
        .init(224, 0xffffff, 0), .init(360, 0xffffff, 0)
    ]
    private static let crossB: [Stop] = [
        .init(0, 0xffffff, 0), .init(9, 0xffffff, 0),
        .init(18, 0x92a4d5, 17/255.0), .init(25, 0xc8cbf2, 80/255.0),
        .init(28, 0xeeeaff, 159/255.0), .init(32, 0xe6eeff, 68/255.0),
        .init(45, 0xffffff, 0), .init(193, 0xffffff, 0),
        .init(206, 0xb1c8e8, 85/255.0), .init(211, 0xecefff, 136/255.0),
        .init(217, 0xffffff, 0), .init(360, 0xffffff, 0)
    ]
    private static let ringMask: [Stop] = [
        .init(0, 0xffffff, 0), .init(28.8, 0xffffff, 0), .init(50.4, 0xffffff),
        .init(82.8, 0xffffff, 0), .init(216, 0xffffff, 0), .init(234, 0xffffff),
        .init(280.8, 0xffffff, 0), .init(360, 0xffffff, 0)
    ]
}

/// Repeat the lab's engraved dark/bright groove pair above all optical layers.
/// At rest keep the original vinyl rendering.
struct OfflineVinylGrooves: View {
    let coated: Bool

    var body: some View {
        Canvas { context, size in
            let d = min(size.width, size.height)
            guard d > 0 else { return }
            func ring(_ radius: CGFloat, _ color: Color, _ width: CGFloat) {
                let rect = CGRect(x: size.width / 2 - radius, y: size.height / 2 - radius,
                                  width: 2 * radius, height: 2 * radius)
                context.stroke(Path(ellipseIn: rect), with: .color(color), lineWidth: width)
            }
            if coated {
                let unit = d / 300
                for i in 0..<35 {
                    let r = CGFloat(i) * 4.3 * unit
                    guard r >= d * 0.18 && r + 3.5 * unit < d * 0.498 else { continue }
                    ring(r + 2.9 * unit, .black.opacity(0.47), unit * 0.8)
                    ring(r + 3.5 * unit, .white.opacity(0.078), unit * 0.55)
                }
            } else {
                for i in 0..<18 {
                    ring(d * (0.20 + CGFloat(i) * 0.016),
                         .white.opacity(i % 3 == 0 ? 0.12 : 0.055), 0.7)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
