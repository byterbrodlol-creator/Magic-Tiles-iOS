import SwiftUI

struct FirstExperienceGlobe: View {
    let accent: Color
    let language: InterfaceLanguage
    let confirmation: Double
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let radius = side * 0.355
            let russian = L10n.language(for: language) == "ru"
            ZStack {
                SpectrumStyle.mix(SpectrumStyle.base, accent, 0.065)
                Canvas { context, size in
                    var lines = Path()
                    for i in -5...20 {
                        let x = CGFloat(i) * 32
                        lines.move(to: CGPoint(x: x, y: size.height))
                        lines.addLine(to: CGPoint(x: x + size.height * 0.55, y: 0))
                    }
                    context.stroke(lines, with: .color(.white.opacity(0.055)), lineWidth: 0.5)
                }
                // Animate these same two circles; no extra waves or return.
                Circle().stroke(accent.opacity(0.23 * (1 - confirmation)), lineWidth: 1)
                    .frame(width: radius * 2.28, height: radius * 2.28)
                    .scaleEffect(1 + CGFloat(confirmation) * 1.05)
                Circle().stroke(accent.opacity(0.23 * (1 - confirmation)), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                    .frame(width: radius * 2.48, height: radius * 2.48)
                    .scaleEffect(1 + CGFloat(confirmation) * 1.05)
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduced || scenePhase != .active)) { timeline in
                    Canvas { context, size in
                        GlobeProjection.draw(context, size: size, accent: accent,
                            angle: reduced ? 0.5 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 26.4) * 2 * .pi / 26.4)
                    }
                }.frame(width: radius * 2, height: radius * 2)
                VStack {
                    HStack { mark("RU", active: russian); Spacer() }
                    Spacer()
                    HStack { Spacer(); mark("EN", active: !russian) }
                }.padding(.horizontal, 22).padding(.vertical, 30)
            }
        }.frame(height: 188).clipped().accessibilityHidden(true)
    }

    private func mark(_ title: String, active: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: title).font(.system(size: 16, weight: .heavy))
            Rectangle().frame(width: 32, height: active ? 2 : 1)
        }.foregroundStyle(accent.opacity(active ? 1 : 0.24))
         .animation(reduced ? nil : .easeInOut(duration: 0.26), value: active)
    }
}

private enum GlobeProjection {
    struct Point {
        let longitude: Double
        let latitude: Double
        init(_ longitude: Double, _ latitude: Double) {
            self.longitude = longitude * .pi / 180
            self.latitude = latitude * .pi / 180
        }
    }
    // Simplified decorative coastlines, not a geographical or political map.
    private static let outlines: [[(Int, Int)]] = [
        [(-168,66),(-145,70),(-120,72),(-95,77),(-65,64),(-60,48),(-80,27),(-98,18),(-116,30),(-124,45),(-148,59),(-168,66)],
        [(-82,10),(-65,11),(-48,1),(-35,-7),(-48,-25),(-57,-38),(-70,-55),(-76,-31),(-81,-8),(-82,10)],
        [(-12,36),(-9,47),(10,60),(28,71),(60,73),(100,77),(142,67),(174,63),(157,48),(140,35),(122,20),(108,9),(100,20),(80,8),(66,23),(48,30),(35,43),(18,39),(-12,36)],
        [(-17,32),(5,37),(30,31),(45,12),(39,-16),(28,-34),(12,-34),(0,-12),(-12,6),(-17,32)],
        [(112,-11),(137,-12),(153,-24),(151,-39),(126,-36),(113,-24),(112,-11)],
        [(-55,60),(-30,68),(-25,80),(-50,83),(-65,75),(-55,60)],
        [(47,-13),(50,-17),(45,-26),(43,-18),(47,-13)]
    ]
    static let coastlines = outlines.map { pairs in
        zip(pairs, pairs.dropFirst()).flatMap { pair -> [Point] in
            let (a, b) = pair
            let count = max(1, Int(ceil(hypot(Double(b.0 - a.0), Double(b.1 - a.1)) / 2)))
            return (0...count).map { index in
                let t = Double(index) / Double(count)
                return Point(Double(a.0) + Double(b.0 - a.0) * t, Double(a.1) + Double(b.1 - a.1) * t)
            }
        }
    }
    static let grid: [[Point]] =
        stride(from: -60, through: 60, by: 30).map { latitude in
            stride(from: 0, through: 360, by: 3).map { Point(Double($0), Double(latitude)) }
        } + stride(from: 0, to: 360, by: 30).map { longitude in
            stride(from: -90, through: 90, by: 3).map { Point(Double(longitude), Double($0)) }
        }

    static func draw(_ context: GraphicsContext, size: CGSize, accent: Color, angle: Double) {
        let radius = max(0, min(size.width, size.height) / 2 - 1)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let disk = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        context.fill(disk, with: .color(SpectrumStyle.base))
        var clipped = context
        clipped.clip(to: disk)
        let tilt = -0.27
        func path(_ points: [Point]) -> Path {
            var result = Path()
            var visible = false
            for point in points {
                let longitude = point.longitude + angle
                let x = cos(point.latitude) * sin(longitude)
                let y = sin(point.latitude)
                let z = cos(point.latitude) * cos(longitude)
                let projected = CGPoint(x: center.x + radius * CGFloat(x * cos(tilt) - y * sin(tilt)),
                                        y: center.y - radius * CGFloat(x * sin(tilt) + y * cos(tilt)))
                if z >= 0 {
                    if visible { result.addLine(to: projected) } else { result.move(to: projected) }
                    visible = true
                } else { visible = false }
            }
            return result
        }
        for line in grid { clipped.stroke(path(line), with: .color(accent.opacity(0.30)), lineWidth: 0.7) }
        for line in coastlines { clipped.stroke(path(line), with: .color(accent.opacity(0.85)), lineWidth: 1.15) }
        context.stroke(disk, with: .color(accent), lineWidth: 1.2)
    }
}
