import SwiftUI

enum OfflinePlayerPalette {
    static let background = Color(red: 20.0 / 255, green: 21.0 / 255, blue: 25.0 / 255)
    static let text = Color(red: 244.0 / 255, green: 244.0 / 255, blue: 241.0 / 255)
    static let muted = Color(red: 166.0 / 255, green: 168.0 / 255, blue: 173.0 / 255)
    static let surface = Color(red: 27.0 / 255, green: 29.0 / 255, blue: 33.0 / 255)
}

/// Player-specific vector glyphs, drawn in a 24-point design grid.
struct OfflineGlyph: View {
    let name: String
    var size: CGFloat = 24
    init(_ name: String, size: CGFloat = 24) { self.name = name; self.size = size }
    var body: some View {
        let filled = ["play.fill", "pause.fill", "heart.fill", "ellipsis", "forward.end.fill", "vinyl.skip.triangle", "vinyl.skip.bar"].contains(name)
        return Group {
            if name == "shuffle" || name == "repeat" {
                ZStack {
                    OfflineArrowShape(shuffle: name == "shuffle", second: false).stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .square, lineJoin: .miter))
                    OfflineArrowShape(shuffle: name == "shuffle", second: true).stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .square, lineJoin: .miter))
                }
            } else if filled { OfflineGlyphShape(name: name).fill() }
            else { OfflineGlyphShape(name: name).stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .square, lineJoin: .miter)) }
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
        switch name {
        case "play.fill": move(5,3); line(22,12); line(5,21); p.closeSubpath()
        case "pause.fill": rect(5,4,5,16); rect(14,4,5,16)
        case "forward.end.fill", "vinyl.skip.triangle":
            move(3,5); line(16,12); line(3,19); p.closeSubpath()
            if name == "forward.end.fill" { rect(17.7,3.7,2.6,16.6) }
        case "vinyl.skip.bar": rect(17.7,3.7,2.6,16.6)
        case "heart", "heart.fill":
            move(12,21); line(3,12); line(3,6); line(7,3); line(12,7); line(17,3); line(21,6); line(21,13); p.closeSubpath()
        case "chevron.left": move(15,4); line(7,12); line(15,20)
        case "chevron.down": move(4,8); line(12,16); line(20,8)
        case "xmark": move(5,5); line(19,19); move(19,5); line(5,19)
        case "plus", "plus.circle": move(12,3); line(12,21); move(3,12); line(21,12)
        case "ellipsis": rect(3,10,4,4); rect(10,10,4,4); rect(17,10,4,4)
        case "checkmark": move(4,12); line(9,17); line(20,6)
        case "line.3.horizontal": for y in [CGFloat(6),12,18] { move(4,y); line(20,y) }
        case "list.bullet": for y in [CGFloat(5),12,19] { move(3,y); line(5,y); move(9,y); line(21,y) }
        case "music.note.list": move(3,4); line(21,4); move(3,9); line(16,9); move(3,14); line(12,14); move(3,19); line(9,19); move(16,19); line(16,9); line(22,7); line(22,16); move(13,19); line(16,16); line(19,19); line(16,22); p.closeSubpath()
        case "arrow.up.left.and.arrow.down.right": move(3,10); line(3,3); line(10,3); move(14,3); line(21,3); line(21,10); move(21,14); line(21,21); line(14,21); move(10,21); line(3,21); line(3,14); move(3,3); line(9,9); move(21,21); line(15,15)
        default: move(8,18); line(8,4); line(20,2); line(20,15); move(5,18); line(8,15); line(11,18); line(8,21); p.closeSubpath(); move(17,15); line(20,12); line(23,15); line(20,18); p.closeSubpath()
        }
        return p
    }
}

struct OfflineArrowShape: Shape {
    let shuffle: Bool
    let second: Bool
    var part: Int? = nil
    func path(in r: CGRect) -> Path {
        var p = Path()
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width / 24, y: r.minY + y * r.height / 24) }
        func move(_ x: CGFloat, _ y: CGFloat) { p.move(to: pt(x,y)) }
        func line(_ x: CGFloat, _ y: CGFloat) { p.addLine(to: pt(x,y)) }
        let x: CGFloat = shuffle ? 22 : (second ? 3 : 21)
        let y: CGFloat = shuffle != second ? 19 : 5
        if part == nil || part == 0 {
            if shuffle {
                let start = 24 - y
                move(2,start); line(5,start)
                p.addCurve(to: pt(19,y), control1: pt(11,start), control2: pt(13,y))
                line(x,y)
            } else if second {
                move(21,14); line(21,16); p.addQuadCurve(to: pt(18,19), control: pt(21,19)); line(x,y)
            } else {
                move(3,10); line(3,8); p.addQuadCurve(to: pt(6,5), control: pt(3,5)); line(x,y)
            }
        }
        let tip = x + (x == 3 ? 4 : -4)
        if part == nil || part == 1 { move(x,y); line(tip,y-4) }
        if part == nil || part == 2 { move(x,y); line(tip,y+4) }
        return p
    }
}

struct OfflinePlayerSettings: View {
    @AppStorage("offline.wordMode") private var wordMode = false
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
                Text(L10n.text("Appearance")).font(.system(size: 26, weight: .bold))
                Spacer()
                Button(action: close) { OfflineGlyph("chevron.down", size: 22).frame(width: 44, height: 44).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(L10n.text("Close"))
            }
            Rectangle().fill(.white.opacity(0.14)).frame(height: 1)
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    switchRow("Offline vinyl style", value: $vinylStyle)
                    switchRow("Offline vinyl animations", value: $vinylMotion)
                    Text(L10n.text("Lyrics")).font(.caption.bold()).foregroundStyle(.secondary).padding(.top, 18)
                    switchRow("Sync to word timestamps", value: $wordMode)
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
        }.padding(16).background(vinylStyle ? OfflinePlayerPalette.surface : SpectrumStyle.surface)
            .overlay(alignment: .top) { Rectangle().fill(accent).frame(height: 2) }
    }
    private func switchRow(_ title: String, value: Binding<Bool>) -> some View {
        Button { value.wrappedValue.toggle() } label: {
            HStack {
                Text(L10n.text(title)).font(.subheadline.bold())
                Spacer()
                ZStack(alignment: .leading) {
                    Rectangle().fill(value.wrappedValue ? accent : .white.opacity(0.18))
                    Rectangle().fill(value.wrappedValue ? OfflinePlayerPalette.background : .white).frame(width: 16, height: 16)
                        .offset(x: value.wrappedValue ? 22 : 4)
                }.frame(width: 42, height: 24).animation(reduced ? nil : .easeOut(duration: 0.25), value: value.wrappedValue)
            }.frame(minHeight: 52).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityValue(Text(L10n.text(value.wrappedValue ? "On" : "Off")))
    }
}
