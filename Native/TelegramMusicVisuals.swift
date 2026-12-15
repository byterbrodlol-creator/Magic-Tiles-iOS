import SwiftUI

// Vector paths from the approved V8 prototype; no system symbol assets.
enum TelegramGlyph: String, CaseIterable {
    case plane, code, lock, channel, verification, check, arrow, back, eye, search, download, play, note, record
}

struct TelegramVectorIcon: View {
    let glyph: TelegramGlyph
    var size: CGFloat = 20
    var body: some View {
        TelegramGlyphShape(glyph: glyph)
            .stroke(style: StrokeStyle(lineWidth: size * (glyph == .check ? 0.095 : 0.073),
                                       lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private struct TelegramGlyphShape: Shape {
    let glyph: TelegramGlyph
    func path(in rect: CGRect) -> Path {
        var p = Path()
        func line(_ points: [(CGFloat,CGFloat)], close: Bool = false) {
            guard let first = points.first else { return }
            p.move(to: CGPoint(x:first.0,y:first.1))
            for point in points.dropFirst() { p.addLine(to:CGPoint(x:point.0,y:point.1)) }
            if close { p.closeSubpath() }
        }
        func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
            p.addEllipse(in: CGRect(x:x-r,y:y-r,width:r*2,height:r*2))
        }
        switch glyph {
        case .plane:
            line([(3,10),(21,3),(17,21),(11,14),(7,18),(8,12),(21,3)])
            line([(8,12),(11,14)])
        case .code:
            p.addRect(CGRect(x:4,y:5,width:16,height:14))
            for x:CGFloat in [8,12,16] { line([(x,9),(x,15)]) }
        case .lock:
            p.addRect(CGRect(x:5,y:10,width:14,height:11))
            p.move(to:CGPoint(x:8,y:10));p.addLine(to:CGPoint(x:8,y:7))
            p.addQuadCurve(to:CGPoint(x:16,y:7),control:CGPoint(x:12,y:-1))
            p.addLine(to:CGPoint(x:16,y:10));line([(12,14),(12,17)])
        case .channel:
            line([(3,10),(20,4),(20,19),(3,15)],close:true)
            line([(7,16),(9,21),(13,21),(11,17)])
        case .verification:
            circle(10,10,6);line([(15,15),(21,21)]);line([(7,10),(9,12),(13,8)])
        case .check: line([(4,12),(9,17),(20,6)])
        case .arrow: line([(3,12),(20,12)]);line([(14,6),(20,12),(14,18)])
        case .back: line([(15,4),(7,12),(15,20)])
        case .eye:
            p.move(to:CGPoint(x:2,y:12));p.addQuadCurve(to:CGPoint(x:22,y:12),control:CGPoint(x:12,y:-2))
            p.addQuadCurve(to:CGPoint(x:2,y:12),control:CGPoint(x:12,y:26));circle(12,12,3)
        case .search: circle(10,10,6);line([(15,15),(21,21)])
        case .download:
            line([(12,3),(12,15)]);line([(7,10),(12,15),(17,10)])
            line([(4,17),(4,21),(20,21),(20,17)])
        case .play: line([(8,4),(20,12),(8,20)],close:true)
        case .note:
            line([(8,18),(8,5),(21,2),(21,15)])
            circle(5.5,18,2.5);circle(18.5,15,2.5)
        case .record: circle(12,12,10);circle(12,12,6);circle(12,12,2)
        }
        return p.applying(CGAffineTransform(scaleX:rect.width/24,y:rect.height/24))
            .applying(CGAffineTransform(translationX:rect.minX,y:rect.minY))
    }
}

private struct TelegramDiagonalBands: Shape {
    var near: Bool
    var narrow: Bool = false
    func path(in rect: CGRect) -> Path {
        let scale = rect.width / 320
        let spacing: CGFloat = near ? 116 : 170
        let width: CGFloat = narrow ? 8 : (near ? 44 : 95)
        var p = Path()
        for i in -5...4 {
            let x = CGFloat(i) * spacing + (near ? 42 : 10) + (narrow ? 56 : 0)
            p.move(to:CGPoint(x:x*scale,y:rect.height))
            p.addLine(to:CGPoint(x:(x+75)*scale,y:0))
            p.addLine(to:CGPoint(x:(x+75+width)*scale,y:0))
            p.addLine(to:CGPoint(x:(x+width)*scale,y:rect.height))
            p.closeSubpath()
        }
        return p
    }
}

private struct TelegramDiagonalLines: Shape {
    var near: Bool
    func path(in rect: CGRect) -> Path {
        let scale = rect.width/320
        let spacing: CGFloat = near ? 116 : 170
        var p = Path()
        for i in -5...4 {
            let x = CGFloat(i)*spacing+(near ? 68 : 0)
            p.move(to:CGPoint(x:x*scale,y:rect.height))
            p.addLine(to:CGPoint(x:(x+75)*scale,y:0))
        }
        return p
    }
}

private struct TelegramArtworkBrackets: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = rect.width/320
        func point(_ x:CGFloat,_ y:CGFloat)->CGPoint { CGPoint(x:x*scale,y:y*scale) }
        var p = Path()
        for points:[(CGFloat,CGFloat)] in [
            [(120,24),(107,24),(107,100),(120,100)],
            [(200,24),(213,24),(213,100),(200,100)],
            [(26,12),(12,12),(12,26)],
            [(294,112),(308,112),(308,98)]
        ] {
            p.move(to:point(points[0].0,points[0].1))
            for v in points.dropFirst() { p.addLine(to:point(v.0,v.1)) }
        }
        return p
    }
}

struct TelegramConnectionArtwork: View {
    let accent: Color
    let progress: Double
    let glyph: TelegramGlyph
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        GeometryReader { geo in
            let scale = max(geo.size.width/320,geo.size.height/124)
            ZStack {
                ZStack {
                    TelegramDiagonalBands(near:false).fill(accent.opacity(0.025))
                    TelegramDiagonalLines(near:false).stroke(accent.opacity(0.08),lineWidth:1)
                }.offset(x:CGFloat(progress)*126*scale)
                ZStack {
                    TelegramDiagonalBands(near:true)
                        .fill(LinearGradient(colors:[accent.opacity(0.19),accent.opacity(0.02)],startPoint:.leading,endPoint:.trailing))
                    TelegramDiagonalBands(near:true,narrow:true).fill(accent.opacity(0.09))
                    TelegramDiagonalLines(near:true).stroke(accent.opacity(0.17),lineWidth:1)
                }.offset(x:CGFloat(progress)*252*scale)
                TelegramArtworkBrackets().stroke(accent.opacity(0.4),lineWidth:1)
                ZStack {
                    Rectangle().fill(SpectrumStyle.mix(accent,SpectrumStyle.base,0.92))
                    Rectangle().strokeBorder(accent.opacity(0.65),lineWidth:1)
                    Rectangle().strokeBorder(accent.opacity(0.18),lineWidth:1).padding(6*scale)
                    ZStack {
                        ForEach(TelegramGlyph.allCases, id:\.self) { item in
                            TelegramVectorIcon(glyph:item,size:42*scale)
                                .opacity(item == glyph ? 1:0)
                                .offset(y:item == glyph || reduced ? 0:5*scale)
                        }
                    }.foregroundStyle(accent)
                }.frame(width:68*scale,height:68*scale)
            }.frame(width:320*scale,height:124*scale)
                .frame(width:geo.size.width,height:geo.size.height)
                .clipped()
                .animation(reduced ? nil:SpectrumStyle.motion(0.65),value:progress)
                .animation(reduced ? nil:SpectrumStyle.motion(0.38),value:glyph)
        }.frame(height:124)
            .background(SpectrumStyle.mix(accent,SpectrumStyle.base,0.96))
            .accessibilityHidden(true)
    }
}

struct TelegramProgressRail: View {
    let accent:Color
    let values:[Double]
    let current:Int
    @Environment(\.accessibilityReduceMotion) private var reduced
    private let names = ["Telegram stage login","Telegram stage subscription","Telegram stage verification"]
    var body:some View {
        HStack(alignment:.top,spacing:5) {
            ForEach(0..<3) { index in
                let value = min(1,max(0,values[index]))
                VStack(alignment:.leading,spacing:8) {
                    GeometryReader { geo in
                        ZStack(alignment:.leading) {
                            Rectangle().fill(SpectrumStyle.mix(accent,SpectrumStyle.surface,0.94))
                            Rectangle().fill(accent).frame(width:geo.size.width*CGFloat(value))
                        }
                    }.frame(height:5)
                    HStack(spacing:3) {
                        Text("0\(index+1) "+L10n.text(names[index])).font(.system(size:10,weight:.semibold))
                            .lineLimit(1).minimumScaleFactor(0.75)
                        Spacer(minLength:0)
                        if value == 1 { TelegramVectorIcon(glyph:.check,size:12) }
                    }.foregroundStyle(value == 1 ? accent : current == index ? Color.white:Color.white.opacity(0.48))
                }.accessibilityElement(children:.combine)
            }
        }.animation(reduced ? nil:SpectrumStyle.motion(0.46),value:values)
    }
}

struct TelegramCodeCells: View {
    @Binding var code:String
    let length:Int
    let accent:Color
    let verified:Bool
    let editable:Bool
    @FocusState private var focused:Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body:some View {
        ZStack {
            let columns = min(6,max(1,length))
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:6),count:columns),spacing:6) {
                ForEach(0..<max(1,length),id:\.self) { i in
                    let digits = Array(code)
                    let filled = i < digits.count
                    let active = editable && i == digits.count
                    ZStack {
                        Rectangle().fill(active ? SpectrumStyle.mix(accent,SpectrumStyle.surface,0.92):SpectrumStyle.surface)
                        Rectangle().strokeBorder(active ? accent:Color.white.opacity(0.10),lineWidth:1)
                        if filled {
                            Text(String(digits[i])).font(.system(size:26,weight:.bold)).monospacedDigit()
                                .foregroundStyle(verified ? accent:Color.white)
                                .transition(.scale(scale:0.86).combined(with:.opacity))
                        } else if active {
                            Rectangle().fill(accent).frame(width:2,height:24)
                        } else { Text("·").font(.system(size:26)).foregroundStyle(.secondary) }
                        if filled { VStack { Spacer(minLength:0); Rectangle().fill(accent).frame(height:2) } }
                    }.frame(height:56)
                }
            }.allowsHitTesting(false).accessibilityHidden(true)
            TextField("",text:$code)
                .keyboardType(.numberPad).textContentType(.oneTimeCode)
                .foregroundStyle(Color.clear).tint(.clear)
                .focused($focused)
                .disabled(!editable)
                .opacity(0.025)
                .accessibilityLabel(L10n.text("Telegram login code"))
                .onChange(of:code) { value in
                    let normalized = String(value.filter { $0.isASCII && $0.isNumber }.prefix(length))
                    if normalized != value { code = normalized }
                }
        }.contentShape(Rectangle())
            .onTapGesture { if editable { focused = true } }
            .animation(reduced ? nil:.spring(response:0.26,dampingFraction:0.77),value:code.count)
            .onChange(of:editable) { value in if !value { focused = false } }
    }
}

struct TelegramActionButton: View {
    let title:String
    let accent:Color
    let busy:Bool
    let sweep:Int
    var disabled=false
    let action:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var visible=true
    var body:some View {
        Button(action:action) {
            GeometryReader { geo in
                ZStack {
                    SpectrumStyle.surface
                    ForEach(0..<4) { i in
                        Rectangle().fill(SpectrumStyle.mix(accent,SpectrumStyle.base,[0.70,0.48,0.24,0][i]))
                            .offset(x:visible ? 0:-geo.size.width*1.04)
                            .animation(reduced || !visible ? nil:SpectrumStyle.motion(0.43).delay(Double(i)*0.05),value:visible)
                    }
                    HStack {
                        Text(L10n.text(title)).font(.system(size:16,weight:.heavy)).italic()
                            .lineLimit(1).minimumScaleFactor(0.68)
                        Spacer(minLength:8)
                        if busy { ProgressView().tint(SpectrumStyle.ink(accent)) }
                        else { TelegramVectorIcon(glyph:.arrow) }
                    }.padding(.horizontal,16).foregroundStyle(SpectrumStyle.ink(accent))
                }.clipShape(SpectrumSlant(left:0,right:0.26))
            }.frame(height:52)
        }.buttonStyle(.plain)
            .disabled(disabled || busy).opacity(disabled && !busy ? 0.42:1)
            .task(id:sweep) {
                guard sweep > 0,!reduced else { visible=true;return }
                var transaction=Transaction(animation:nil); transaction.disablesAnimations=true
                withTransaction(transaction) { visible=false }
                try? await Task.sleep(nanoseconds:16_000_000)
                guard !Task.isCancelled else { return }
                visible=true
            }
    }
}
