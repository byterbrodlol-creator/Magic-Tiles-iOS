import SwiftUI
import UIKit
import QuartzCore

enum OfflinePlayerPalette {
    static let background = Color(red: 20.0 / 255, green: 21.0 / 255, blue: 25.0 / 255)
    static let surface = Color(red: 27.0 / 255, green: 29.0 / 255, blue: 33.0 / 255)
}

/// Player-specific vector glyphs, drawn in a 24-point design grid.
struct OfflineGlyph: View {
    let name: String
    var size: CGFloat = 24
    init(_ name: String, size: CGFloat = 24) { self.name = name; self.size = size }
    var body: some View {
        let filled = ["play.fill", "pause.fill", "skip.triangle", "heart.fill", "ellipsis", "forward.end.fill"].contains(name)
        return Group {
            if ["heart", "heart.fill", "chevron.left", "chevron.down", "xmark", "plus", "music.note.list", "checkmark", "arrow.up.left.and.arrow.down.right"].contains(name) {
                SpectrumIcon(symbol: name, size: size)
            } else if name == "shuffle" || name == "repeat" {
                ZStack {
                    OfflineArrowShape(shuffle: name == "shuffle", second: false).stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    OfflineArrowShape(shuffle: name == "shuffle", second: true).stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                }
            } else if filled { OfflineGlyphShape(name: name).fill() }
            else { OfflineGlyphShape(name: name).stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)) }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

private struct OfflineGlyphShape: Shape {
    let name: String
    func path(in r: CGRect) -> Path {
        var p = Path()
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width / 24, y: r.minY + y * r.height / 24) }
        func move(_ x: CGFloat, _ y: CGFloat) { p.move(to: pt(x,y)) }
        func line(_ x: CGFloat, _ y: CGFloat) { p.addLine(to: pt(x,y)) }
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { p.addRect(CGRect(x: pt(x,y).x, y: pt(x,y).y, width: w * r.width / 24, height: h * r.height / 24)) }
        func circle(_ x: CGFloat, _ y: CGFloat, _ d: CGFloat) { p.addEllipse(in: CGRect(x: pt(x-d/2,y-d/2).x, y: pt(x-d/2,y-d/2).y, width: d*r.width/24, height: d*r.height/24)) }
        switch name {
        case "play.fill": move(5,3); line(22,12); line(5,21); p.closeSubpath()
        case "skip.triangle": move(2,3); line(22,12); line(2,21); p.closeSubpath()
        case "pause.fill": rect(5,4,5,16); rect(14,4,5,16)
        case "forward.end.fill": move(3,5); line(16,12); line(3,19); p.closeSubpath(); rect(18,5,3,14)
        case "heart", "heart.fill":
            move(12,21)
            p.addCurve(to: pt(2.5,8), control1: pt(9,18), control2: pt(2.5,13))
            p.addCurve(to: pt(12,7), control1: pt(2.5,2), control2: pt(9,1.5))
            p.addCurve(to: pt(21.5,8), control1: pt(15,1.5), control2: pt(21.5,2))
            p.addCurve(to: pt(12,21), control1: pt(21.5,13), control2: pt(15,18)); p.closeSubpath()
        case "chevron.left": move(15,4); line(7,12); line(15,20)
        case "chevron.down": move(4,8); line(12,16); line(20,8)
        case "xmark": move(5,5); line(19,19); move(19,5); line(5,19)
        case "plus", "plus.circle": move(5,12); line(19,12); move(12,5); line(12,19)
        case "ellipsis": rect(3,10,4,4); rect(10,10,4,4); rect(17,10,4,4)
        case "checkmark": move(4,12); line(9,17); line(20,6)
        case "line.3.horizontal": move(5,7); line(19,7); move(5,12); line(19,12); move(5,17); line(19,17)
        case "list.bullet": for y in [CGFloat(5),12,19] { move(3,y); line(4,y); move(8,y); line(21,y) }
        case "music.note.list": move(3,6); line(12,6); move(3,11); line(10,11); move(3,16); line(8,16); move(17,17); line(17,4); line(21,6); circle(14,18,5)
        case "arrow.up.left.and.arrow.down.right": move(4,10); line(4,4); line(10,4); move(4,4); line(10,10); move(20,14); line(20,20); line(14,20); move(20,20); line(14,14)
        default: move(10,18); line(10,4); line(20,2); line(20,15); circle(7,19,5); circle(17,16,5)
        }
        return p
    }
}

struct OfflineArrowShape: Shape {
    let shuffle: Bool
    let second: Bool
    func path(in r: CGRect) -> Path {
        var p = Path()
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width / 24, y: r.minY + y * r.height / 24) }
        func move(_ x: CGFloat, _ y: CGFloat) { p.move(to: pt(x,y)) }
        func line(_ x: CGFloat, _ y: CGFloat) { p.addLine(to: pt(x,y)) }
        if shuffle {
            let y: CGFloat = second ? 19 : 5, end = 24-y
            move(2,y); line(5,y)
            p.addCurve(to: pt(19,end), control1: pt(11,y), control2: pt(13,end))
            line(22,end); move(18,end-4); line(22,end); line(18,end+4)
        } else if second {
            move(21,13); line(21,14); p.addQuadCurve(to: pt(17,18), control: pt(21,18)); line(3,18)
            move(7,14); line(3,18); line(7,22)
        } else {
            move(3,11); line(3,10); p.addQuadCurve(to: pt(7,6), control: pt(3,6)); line(21,6)
            move(17,2); line(21,6); line(17,10)
        }
        return p
    }
}

struct OfflinePlayerSettings: View {
    @Binding var theme: String
    @Binding var vinylStyle: Bool
    @Binding var vinylMotion: Bool
    let accent: Color
    let sleepMinutes: Int
    let setSleep: (Int) -> Void
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.text("Settings")).font(.system(size: 26, weight: .bold))
                Spacer()
                Button(action: close) { OfflineGlyph("xmark", size: 20).frame(width: 44, height: 44) }.buttonStyle(.plain).accessibilityLabel(L10n.text("Close"))
            }
            Rectangle().fill(.white.opacity(0.14)).frame(height: 1)
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    switchRow("Offline vinyl style", value: $vinylStyle)
                    switchRow("Offline vinyl animations", value: $vinylMotion)
                    Text(L10n.text("Theme")).font(.caption.bold()).foregroundStyle(.secondary).padding(.top, 18)
                    ForEach(ThemeStyle.builtInThemes + ThemeStyle.savedThemes.map(\.key), id: \.self) { key in
                        Button { theme = key } label: {
                            HStack {
                                Rectangle().fill(ThemeStyle.accent(key)).frame(width: 14, height: 14)
                                Text(key.hasPrefix("Custom:") ? ThemeStyle.title(key) : L10n.text(ThemeStyle.title(key)))
                                Spacer()
                                if theme == key { OfflineGlyph("checkmark", size: 19).foregroundStyle(accent) }
                            }.frame(minHeight: 48).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Rectangle().fill(.white.opacity(0.10)).frame(height: 1)
                    }
                    Text(L10n.text("Offline sleep timer")).font(.caption.bold()).foregroundStyle(.secondary).padding(.top, 18)
                    ForEach([0,5,15,30,60], id: \.self) { minutes in
                        Button { setSleep(minutes) } label: {
                            HStack {
                                Text(minutes == 0 ? L10n.text("Offline timer off") : L10n.format("Offline minutes %lld", Int64(minutes)))
                                Spacer()
                                if sleepMinutes == minutes { OfflineGlyph("checkmark", size: 19).foregroundStyle(accent) }
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }.padding(16).background(OfflinePlayerPalette.surface)
            .overlay(alignment: .top) { Rectangle().fill(accent).frame(height: 2) }
    }
    private func switchRow(_ title: String, value: Binding<Bool>) -> some View {
        Button { value.wrappedValue.toggle() } label: {
            HStack {
                Text(L10n.text(title)).font(.subheadline.bold())
                Spacer()
                ZStack(alignment: value.wrappedValue ? .trailing : .leading) {
                    Capsule().fill(value.wrappedValue ? accent : .white.opacity(0.18))
                    Circle().fill(value.wrappedValue ? OfflinePlayerPalette.background : .white).frame(width: 18, height: 18).padding(3)
                }.frame(width: 42, height: 24).animation(reduced ? nil : .easeOut(duration: 0.25), value: value.wrappedValue)
            }.frame(minHeight: 52).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityValue(Text(L10n.text(value.wrappedValue ? "On" : "Off")))
    }
}


/// A fixed viewport whose long text moves on the compositor, never in the
/// parent's layout. The text begins at its leading edge and rests at both ends.
struct OfflineMarqueeTitle: UIViewRepresentable {
    let title: String
    let italic: Bool
    let reduced: Bool
    func makeUIView(context: Context) -> TitleView { TitleView(frame: .zero) }
    func updateUIView(_ uiView: TitleView, context: Context) {
        uiView.configure(title: title, italic: italic, reduced: reduced)
    }
    static func dismantleUIView(_ uiView: TitleView, coordinator: ()) {
        uiView.stop()
    }

    final class TitleView: UIView {
        private let label = UILabel()
        private var value = ""
        private var italicStyle = false
        private var motionDisabled = false
        private var lastWidth: CGFloat = -1
        private var dirty = true

        override init(frame: CGRect) {
            super.init(frame: frame)
            clipsToBounds = true
            isUserInteractionEnabled = false
            label.numberOfLines = 1
            label.textColor = .white
            label.isAccessibilityElement = false
            addSubview(label)
        }
        required init?(coder: NSCoder) { return nil }

        func configure(title: String, italic: Bool, reduced: Bool) {
            guard dirty || value != title || italicStyle != italic || motionDisabled != reduced else { return }
            value = title; italicStyle = italic; motionDisabled = reduced
            let font = UIFont.systemFont(ofSize: 30, weight: .bold)
            if italic, let descriptor = font.fontDescriptor.withSymbolicTraits(.traitItalic) {
                label.font = UIFont(descriptor: descriptor, size: 30)
            } else { label.font = font }
            label.text = title
            dirty = true
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.width > 0, bounds.height > 0 else { return }
            guard dirty || abs(lastWidth - bounds.width) > 0.5 else { return }
            dirty = false
            lastWidth = bounds.width
            stop()
            let textWidth = ceil(label.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: bounds.height)).width)
            let travel = max(0, textWidth - bounds.width)
            label.lineBreakMode = motionDisabled ? .byTruncatingTail : .byClipping
            label.frame = CGRect(x: 0, y: 0, width: motionDisabled ? bounds.width : max(bounds.width, textWidth), height: bounds.height)
            guard !motionDisabled, travel > 1, window != nil else { return }
            let rest = 0.95
            let run = max(0.6, Double(travel) / 30)
            let total = 2 * (rest + run)
            let animation = CAKeyframeAnimation(keyPath: "transform.translation.x")
            animation.values = [0, 0, -travel, -travel, 0]
            animation.keyTimes = [0, NSNumber(value: rest / total), NSNumber(value: (rest + run) / total), NSNumber(value: (2 * rest + run) / total), 1]
            animation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .linear), count: 4)
            animation.duration = total
            animation.repeatCount = .infinity
            label.layer.add(animation, forKey: "offline.marquee")
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { stop() }
            else { dirty = true; setNeedsLayout() }
        }

        func stop() { label.layer.removeAnimation(forKey: "offline.marquee") }
    }
}
