import SwiftUI

/// Shared with the weekly ticket. The sleeve pivot is near the lower edge,
/// so the covers fan out above the label instead of rotating around the centre.
struct WeeklyReel: View {
    let front: UIImage?
    let back: UIImage?
    let theme: WeeklyTheme
    let tone: Color
    let elapsed: Double
    let story: Bool

    private var classic: Bool { theme == .classic }
    private let pivot = UnitPoint(x: 0.45, y: 0.88)

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let size = side * (classic ? 0.93 : 0.9)
            let slide = WeeklyStoryTimeline.phase(elapsed, 0.1, 0.55, spring: true)
            let open = WeeklyStoryTimeline.phase(elapsed, 0.06, 0.54, spring: true)
            ZStack(alignment: .topLeading) {
                sleeve(back ?? front, size)
                    .rotationEffect(.degrees(classic ? 9 : -18), anchor: pivot)
                    .offset(x: size * ((classic ? 0.05 : -0.08) + (1 - slide) * 0.19),
                            y: size * ((classic ? -0.03 : -0.02) + (1 - slide) * 0.23))
                    .opacity(Double(min(1, slide)))
                if !classic { record(side) }
                sleeve(front, size)
                    .scaleEffect(0.8 + open * 0.2, anchor: pivot)
                    .rotationEffect(.degrees(9 - Double(open) * (classic ? 9 : 18)), anchor: pivot)
                    .offset(x: size * (1 - open) * 0.1, y: size * (1 - open) * 0.12)
                    .opacity(Double(min(1, open)))
            }
            .offset(x: side * (classic ? 0.02 : -0.02), y: side * (classic ? 0.05 : 0.03))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func sleeve(_ image: UIImage?, _ size: CGFloat) -> some View {
        let mask = RoundedRectangle(cornerRadius: theme == .spectrum ? 0 : 7)
        return StoryPhoto(image: image)
            .frame(width: size, height: size)
            .clipShape(mask)
            .overlay(mask.strokeBorder(.white.opacity(story ? 1 : 0.45),
                                        lineWidth: story ? 2 : theme == .spectrum ? 1 : 0))
            .shadow(color: .black.opacity(0.33), radius: 9.5, y: 10)
            .shadow(color: .black.opacity(0.2), radius: 1.5, y: 2)
    }

    private func record(_ side: CGFloat) -> some View {
        let reveal = WeeklyStoryTimeline.phase(elapsed, 0.09, 0.74, spring: true)
        let spin = story && elapsed.isFinite && elapsed >= 0.83 ? elapsed * 45 : 0
        let diameter = side * 0.96
        return WeeklyRecord(tone: tone, printLayout: false)
            .frame(width: diameter, height: diameter)
            .rotationEffect(.degrees(-48 + Double(reveal) * 63 + spin))
            .offset(x: side * 0.33 - diameter * (1 - reveal) * 0.44, y: -side * 0.03)
            .shadow(color: .black.opacity(0.33), radius: 5, x: 2, y: 3)
    }
}

struct WeeklyRecord: View {
    let tone: Color
    let printLayout: Bool

    private var sheen: AngularGradient {
        let colors = [0x101012, 0x515158, 0x080808, 0x080808, 0x444444, 0x060609, 0x060609, 0x5f6065, 0x0a0a0c]
        let stops: [CGFloat] = [0, 0.09, 0.14, 0.34, 0.43, 0.50, 0.79, 0.88, 1]
        return AngularGradient(stops: zip(colors, stops).map {
            Gradient.Stop(color: .storyRGB($0.0), location: $0.1)
        }, center: .center, angle: .degrees(-90))
    }

    var body: some View {
        ZStack {
            if printLayout {
                Circle().fill(LinearGradient(
                    colors: [0x09090a, 0x55555d, 0x0b0b0c, 0x050506, 0x494950, 0x070708].map { .storyRGB($0) },
                    startPoint: UnitPoint(x: 0.207, y: 0.043), endPoint: UnitPoint(x: 0.793, y: 0.957)))
            } else {
                Circle().fill(sheen)
                Circle().strokeBorder(Color.storyRGB(0x282629), lineWidth: 1)
            }
            Canvas { context, size in
                let maxRadius = size.width / 2
                var grooves = Path()
                for r in stride(from: printLayout ? CGFloat(31) : 1, to: maxRadius, by: printLayout ? 1.9 : 2) {
                    grooves.addEllipse(in: CGRect(x: maxRadius - r, y: maxRadius - r, width: r * 2, height: r * 2))
                }
                context.stroke(grooves, with: .color(.white.opacity(printLayout ? 0.16 : 0.13)),
                               lineWidth: printLayout ? 0.46 : 0.32)
            }
            Circle().fill(tone).scaleEffect(printLayout ? 29 / 94 : 0.36)
            Circle().fill(Color.storyRGB(0x111111)).scaleEffect(printLayout ? 2.4 / 94 : 0.022)
        }
    }
}

extension Color {
    static func storyRGB(_ rgb: Int) -> Color {
        Color(red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

/// Preserve object-position for portraits and keep deleted/missing artwork
/// representable without a network fetch.
struct StoryPhoto: View {
    let image: UIImage?
    var anchor: CGFloat = 0.5

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            if let image, image.size.width > 0, image.size.height > 0 {
                let scale = max(size.width / image.size.width, size.height / image.size.height)
                let w = image.size.width * scale
                let h = image.size.height * scale
                Image(uiImage: image).resizable().interpolation(.high)
                    .frame(width: w, height: h)
                    .offset(x: (size.width - w) / 2, y: (size.height - h) * anchor)
            } else {
                ZStack {
                    LinearGradient(colors: [.storyRGB(0x454451), .storyRGB(0x18181a)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note")
                        .font(.system(size: min(size.width, size.height) * 0.32, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                }
            }
        }
        .clipped().accessibilityHidden(true)
    }
}
