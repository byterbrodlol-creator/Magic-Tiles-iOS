import SwiftUI

/// Two independently moving optical finishes. No album pixels are modified.
struct OfflineOpticalCoating: View {
    let repeatMode: OfflineQueue.RepeatMode
    let shuffle: Bool
    let reduced: Bool
    let visible: Bool
    let border: Bool

    private var strength: Double {
        switch repeatMode {
        case .off: return 0
        case .all: return 0.62
        case .one: return 0.98
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0,
                      paused: reduced || !visible || (repeatMode == .off && !shuffle))) { timeline in
            let time = reduced ? 0 : timeline.date.timeIntervalSinceReferenceDate
            GeometryReader { geo in
                let diameter = min(geo.size.width, geo.size.height)
                ZStack {
                    if repeatMode != .off {
                        surface(prism(angle: .degrees((time * 9).truncatingRemainder(dividingBy: 360))), diameter: diameter)
                            .opacity(strength)
                    }
                    if shuffle {
                        surface(crosslight(angle: .degrees((time * 23).truncatingRemainder(dividingBy: 360))), diameter: diameter)
                            .opacity(0.82)
                        surface(crosslight(angle: .degrees((-time * 19 + 164).truncatingRemainder(dividingBy: 360))), diameter: diameter)
                            .opacity(0.73)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .animation(reduced ? nil : .easeInOut(duration: 0.65), value: repeatMode.rawValue)
                .animation(reduced ? nil : .easeInOut(duration: 0.65), value: shuffle)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func surface(_ finish: AngularGradient, diameter: CGFloat) -> some View {
        if border {
            Rectangle().strokeBorder(finish, lineWidth: 2)
        } else {
            Circle().strokeBorder(finish, lineWidth: diameter * 0.30)
        }
    }

    private func prism(angle: Angle) -> AngularGradient {
        let pastel = repeatMode == .all
        let blue = pastel ? Color(red: 0.62, green: 0.72, blue: 0.90) : Color(red: 0.38, green: 0.54, blue: 0.99)
        let cyan = pastel ? Color(red: 0.75, green: 0.91, blue: 0.94) : Color(red: 0.58, green: 0.94, blue: 0.98)
        let mint = pastel ? Color(red: 0.78, green: 0.90, blue: 0.85) : Color(red: 0.66, green: 0.99, blue: 0.82)
        let pink = pastel ? Color(red: 0.87, green: 0.74, blue: 0.84) : Color(red: 0.97, green: 0.59, blue: 0.78)
        return AngularGradient(stops: [
            .init(color: .clear, location: 0), .init(color: .clear, location: 0.085),
            .init(color: blue.opacity(0.18), location: 0.112),
            .init(color: blue, location: 0.135),
            .init(color: cyan, location: 0.158),
            .init(color: mint, location: 0.174),
            .init(color: Color(red: 0.94, green: 0.91, blue: 0.68), location: 0.187),
            .init(color: pink.opacity(0.68), location: 0.203),
            .init(color: .clear, location: 0.235), .init(color: .clear, location: 0.525),
            .init(color: pink.opacity(0.20), location: 0.548),
            .init(color: pink, location: 0.569),
            .init(color: Color(red: 0.79, green: 0.63, blue: 0.95), location: 0.582),
            .init(color: blue.opacity(0.86), location: 0.603),
            .init(color: cyan.opacity(0.46), location: 0.625),
            .init(color: .clear, location: 0.665), .init(color: .clear, location: 1)
        ], center: .center, angle: angle)
    }

    private func crosslight(angle: Angle) -> AngularGradient {
        AngularGradient(stops: [
            .init(color: .clear, location: 0), .init(color: .clear, location: 0.370),
            .init(color: Color(red: 0.57, green: 0.65, blue: 0.89).opacity(0.14), location: 0.402),
            .init(color: Color(red: 0.76, green: 0.85, blue: 0.98).opacity(0.55), location: 0.426),
            .init(color: .white.opacity(0.96), location: 0.446),
            .init(color: Color(red: 0.78, green: 0.90, blue: 1).opacity(0.56), location: 0.461),
            .init(color: .clear, location: 0.492), .init(color: .clear, location: 1)
        ], center: .center, angle: angle)
    }
}
