import ImageIO
import SwiftUI
import UIKit
import QuartzCore
import UIKit.UIGestureRecognizerSubclass

private enum SemanticLyricPaint {
    static var enabled:Bool{GamePreferences.semanticHighlighting || GamePreferences.colorWords}
    static func emphasis(_ opacity:Double)->Double{LyricAccentVisibility.colored(opacity,enabled:enabled)}
    static func normalInk(_ ink:Color,opacity:Double)->Color{
        ink.opacity(LyricAccentVisibility.normalRatio(opacity,enabled:enabled))
    }
    static func vivid(_ color:Color,saturation:Double=0.82,value:Double=0.88)->Color{
        var h:CGFloat=0,s:CGFloat=0,b:CGFloat=0,a:CGFloat=0
        guard UIColor(color).getHue(&h,saturation:&s,brightness:&b,alpha:&a) else{return color}
        if s<0.08{return color}
        return Color(hue:Double(h),saturation:max(saturation,Double(s)),brightness:max(value,Double(b)))
    }
    static func colors(theme:String,clock:Double=0,reactiveColorFrame:BeatReactiveColorFrame?=nil)->[Color]{
        if theme=="Classic"{
            // Preserve substantially more of the backdrop hue, while
            // keeping it darker than the background itself.
            let background=reactiveColorFrame.map{TileBackdrop.reactiveDisplayPalette(theme:theme,frame:$0)} ?? TileBackdrop.backgroundPalette(clock:clock,theme:theme,scale:0.86)
            return background.map{vivid($0,saturation:0.86,value:0.83)}
        }
        if theme=="Neon"{
            return [Color(red:0.23,green:0.065,blue:0.40),
                    Color(red:0.135,green:0.035,blue:0.29)]
        }
        let palette=ThemeStyle.palette(theme)
        // Do not discard the entire semantic palette because its two
        // endpoints are close to one of the moving background colors.
        // On light backgrounds darken the actual theme colors enough to
        // distinguish them; on dark backgrounds brighten them instead.
        let lightInk = !ThemeStyle.darkLyrics(theme)
        func adjusted(_ color:Color,amount:Double)->Color{
            var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0
            guard UIColor(color).getRed(&r,green:&g,blue:&b,alpha:&a) else{return color}
            let target:Double=lightInk ? 1:0
            return Color(red:Double(r)*(1-amount)+target*amount,
                         green:Double(g)*(1-amount)+target*amount,
                         blue:Double(b)*(1-amount)+target*amount)
        }
        // Keep hue and the two theme-derived endpoints. No extra opacity,
        // shadow, mask animation, or new view around the word.
        return [vivid(adjusted(palette.accent,amount:lightInk ? 0.06:0.10),saturation:0.70,value:0.79),
                vivid(adjusted(palette.accentDeep,amount:lightInk ? 0.02:0.17),saturation:0.75,value:0.74)]
    }
    // A named color is painted from the first visible frame. It never
    // waits for a second timestamp, starts a new reveal, or flashes the screen.
    private static func mix(_ a:Color,_ b:Color,_ amount:Double)->Color{
        var ar:CGFloat=0,ag:CGFloat=0,ab:CGFloat=0,aa:CGFloat=0
        var br:CGFloat=0,bg:CGFloat=0,bb:CGFloat=0,ba:CGFloat=0
        guard UIColor(a).getRed(&ar,green:&ag,blue:&ab,alpha:&aa),UIColor(b).getRed(&br,green:&bg,blue:&bb,alpha:&ba) else{return a}
        let f=CGFloat(min(1,max(0,amount)))
        return Color(red:Double(ar+(br-ar)*f),green:Double(ag+(bg-ag)*f),blue:Double(ab+(bb-ab)*f))
    }
    private static func nearby(_ color:Color,offset:Double)->Color{
        var h:CGFloat=0,s:CGFloat=0,b:CGFloat=0,a:CGFloat=0
        guard UIColor(color).getHue(&h,saturation:&s,brightness:&b,alpha:&a) else{return color}
        let hue=Double(h)+offset
        return Color(hue:hue-floor(hue),saturation:max(0.35,Double(s)),brightness:Double(b))
    }
    private static func fitNeon(_ color:Color)->Color{
        guard GamePreferences.theme=="Neon" else{return color}
        var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0
        guard UIColor(color).getRed(&r,green:&g,blue:&b,alpha:&a) else{return color}
        let rgb=CoverHarmony.RGB(r:Double(r),g:Double(g),b:Double(b))
        let dark=CoverHarmony.bounded(rgb,maximum:0.035)
        return Color(red:dark.r,green:dark.g,blue:dark.b)
    }
    static func literal(_ kind:LyricColorWord,semantic:[Color],clock:Double,reduced:Bool)->[Color]{
        let first=semantic.first ?? ThemeStyle.current.accent
        let last=semantic.last ?? first
        if kind == .rainbow{
            // Three separated, saturated hues in a narrow arc centered
            // on the theme. They drift together; no muddy cross-mixing.
            let anchor=vivid(first,saturation:0.90,value:0.98)
            return LyricAccentVisibility.rainbowOffsets(clock:clock,reduced:reduced).map{
                fitNeon(nearby(anchor,offset:$0))
            }
        }
        let hex=kind.hex
        let named=Color(red:Double((hex>>16)&255)/255,green:Double((hex>>8)&255)/255,blue:Double(hex&255)/255)
        // The named shade is recognizable, but its gradient still belongs
        // to the current theme. No opacity or reveal changes.
        return [mix(first,named,0.28),mix(last,named,0.84)].map{fitNeon(vivid($0,saturation:0.82,value:0.91))}
    }
    static func palette(semantic:[Color],selected:Bool,literal kind:LyricColorWord?,clock:Double,reduced:Bool)->[Color]{
        if GamePreferences.colorWords,let kind=kind{return literal(kind,semantic:semantic,clock:clock,reduced:reduced)}
        return selected && GamePreferences.semanticHighlighting ? semantic:[]
    }
    static func shade(_ colors:[Color],from:CGPoint,to:CGPoint)->GraphicsContext.Shading{
        if colors.count==1{return .color(colors[0])}
        return .linearGradient(Gradient(colors:colors),startPoint:from,endPoint:to)
    }
    static func mask(_ text:String,selected:Set<Int>)->Text{
        // Preserve original whitespace, punctuation, and glyph advances.
        var out=Text(verbatim:"")
        var chunk="",wordIndex=0,space:Bool?
        func flush(){
            guard !chunk.isEmpty,let s=space else{return}
            let visible = !s && selected.contains(wordIndex)
            out=out+Text(verbatim:chunk).foregroundColor(visible ? .white:.clear)
            if !s{wordIndex+=1}
            chunk=""
        }
        for char in text{
            let s=char.isWhitespace
            if let old=space,old != s{flush()}
            space=s;chunk.append(char)
        }
        flush()
        return out
    }
}

// A real renderer preview, not a separately styled mockup. Uses the same
// glyph shading as Kinetic and Cinematic at normal opacity so the selected
// theme colors can be checked in Settings without playing a song.
struct SemanticHighlightPreview:View{
    let theme:String
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body:some View{
        TimelineView(.animation(minimumInterval:1.0/20,paused:reduced)){timeline in
            let t=timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:120)
            Canvas{context,size in
                let colors=SemanticLyricPaint.colors(theme:theme,clock:t)
                let ink:Color=ThemeStyle.darkLyrics(theme) ? .black:.white
                let words=GamePreferences.colorWords ? ["LOVE","RED","RAINBOW"]:["I CAN","LOVE"]
                let resolved=words.map{word in
                    SemanticPaintedWord(word,context:context,base:19,ink:SemanticLyricPaint.normalInk(ink,opacity:GamePreferences.lyricOpacity),selected:word=="LOVE" ? [0]:[],colors:colors,literal:LyricColorWord.plan(word),clock:t,reduced:reduced)
                }
                let gap:CGFloat=8
                let total=resolved.reduce(CGFloat(0)){$0+$1.measured.width}+gap*CGFloat(max(0,resolved.count-1))
                let scale=min(1,max(0.01,(size.width-12)/max(1,total)))
                var x=(size.width-total*scale)/2
                for word in resolved{
                    var item=context
                    item.translateBy(x:x+word.measured.width*scale/2,y:size.height/2)
                    item.scaleBy(x:scale,y:scale)
                    item.opacity*=SemanticLyricPaint.emphasis(GamePreferences.lyricOpacity)
                    word.draw(in:item)
                    x+=(word.measured.width+gap)*scale
                }
            }
            .background(LinearGradient(colors:TileBackdrop.backgroundPalette(clock:t,theme:theme),startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:8))
        }
        .accessibilityLabel("Lyric color preview")
    }
}

private struct SemanticPaintedWord {
    private struct Segment{
        let rect:CGRect
        let text:GraphicsContext.ResolvedText
    }
    private let normal:GraphicsContext.ResolvedText
    private let segments:[Segment]
    let measured:CGSize
    init(_ text:String,context:GraphicsContext,base:CGFloat,ink:Color,selected:Set<Int>,colors:[Color],literal:[Int:LyricColorWord]=[:],clock:Double=0,reduced:Bool=false){
        func font(_ value:String)->Text{
            Text(value).font(.system(size:base,weight:.heavy)).fontWidth(.condensed).tracking(-0.45)
        }
        // Resolve the original explicitly colored text for all normal
        // glyphs and measurements. Resolve an UNCOLORED Text separately
        // for selected glyphs: ResolvedText.shading is the default
        // paint and cannot replace an explicit foregroundColor run.
        let resolved=context.resolve(font(text).foregroundColor(ink))
        let size=resolved.measure(in:CGSize(width:4000,height:200))
        measured=size
        let named=GamePreferences.colorWords ? literal:[:]
        guard (!selected.isEmpty && !colors.isEmpty) || !named.isEmpty else{
            normal=resolved;segments=[];return
        }
        let words=SemanticHighlighting.tokens(text)
        guard !words.isEmpty else{normal=resolved;segments=[];return}
        let left = -size.width/2
        let top = -size.height/2
        func palette(_ i:Int)->[Color]{
            SemanticLyricPaint.palette(semantic:colors,selected:selected.contains(i),literal:named[i],clock:clock,reduced:reduced)
        }
        if words.count==1 || (named.isEmpty && selected.count==words.count){
            let paintColors=palette(0)
            guard !paintColors.isEmpty else{normal=resolved;segments=[];return}
            var painted=context.resolve(font(text))
            painted.shading=SemanticLyricPaint.shade(paintColors,from:CGPoint(x:left,y:top),to:CGPoint(x:-left,y:-top))
            normal=painted;segments=[];return
        }
        // A speech segment may contain several original words. Keep its
        // cue and shaped Text intact, but clip the glyph paint per token.
        guard let regex=try? NSRegularExpression(pattern:#"\S+"#) else{normal=resolved;segments=[];return}
        let ranges=regex.matches(in:text,range:NSRange(text.startIndex...,in:text)).compactMap{Range($0.range,in:text)}
        guard ranges.count==words.count else{normal=resolved;segments=[];return}
        func x(_ end:String.Index)->CGFloat{
            if end==text.startIndex{return left}
            if end==text.endIndex{return -left}
            return left+context.resolve(font(String(text[..<end]))).measure(in:CGSize(width:4000,height:200)).width
        }
        var pieces:[Segment]=[]
        var start=left-3
        for i in ranges.indices{
            let end=i+1<ranges.count ? (x(ranges[i].upperBound)+x(ranges[i+1].lowerBound))/2:-left+3
            var paint=resolved
            let paintColors=palette(i)
            if !paintColors.isEmpty{
                paint=context.resolve(font(text))
                paint.shading=SemanticLyricPaint.shade(paintColors,from:CGPoint(x:x(ranges[i].lowerBound),y:top),to:CGPoint(x:x(ranges[i].upperBound),y:-top))
            }
            pieces.append(Segment(rect:CGRect(x:start,y:top-4,width:max(0,end-start),height:size.height+8),text:paint))
            start=end
        }
        normal=resolved;segments=pieces
    }
    func draw(in ctx:GraphicsContext){
        if segments.isEmpty{ctx.draw(normal,at:.zero);return}
        for segment in segments{
            var layer=ctx
            layer.clip(to:Path(segment.rect))
            layer.draw(segment.text,at:.zero)
        }
    }
}

struct LyricTicker {
    let glyphs:[String]
    let starts:[Double]
    let widths:[Double]
    let length:Double
    let tokenIndices:[Int]
    let tokenSpans:[Int:ClosedRange<Double>]
    static let fontSize:CGFloat=17
    init?(_ lyrics:String){
        let cleaned=lyrics.split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")
        guard !cleaned.isEmpty else{return nil}
        let chars=Array((String(cleaned.prefix(6000))+" · ").map{String($0)})
        let font=UIFont.systemFont(ofSize:Self.fontSize,weight:.semibold)
        var cached:[String:Double]=[:],positions:[Double]=[],sizes:[Double]=[]
        var length=0.0
        var token=0,inWord=false,indices:[Int]=[],spans:[Int:ClosedRange<Double>]=[:]
        for char in chars{
            let width=cached[char] ?? max(2,Double((char as NSString).size(withAttributes:[.font:font]).width)+0.65)
            if char.allSatisfy({$0.isWhitespace}){
                indices.append(-1)
                if inWord{token+=1;inWord=false}
            }else{
                inWord=true;indices.append(token)
                spans[token]=(spans[token]?.lowerBound ?? length)...(length+width)
            }
            cached[char]=width;positions.append(length);sizes.append(width);length+=width
        }
        guard length>0 else{return nil}
        glyphs=chars;starts=positions;widths=sizes;self.length=length
        tokenIndices=indices;tokenSpans=spans
    }
    func index(at position:Double)->Int{
        var lo=0,hi=starts.count
        while lo<hi{
            let mid=(lo+hi)/2
            if starts[mid]+widths[mid]<=position{lo=mid+1}else{hi=mid}
        }
        return min(glyphs.count-1,lo)
    }
}
struct LyricTimeline {
    let lines:[TimedLyricLine]
    private let tickers:[LyricTicker?]
    private let wordSchedules:[[TimedLyricWord]]
    private let exactWordTiming:[Bool]
    private let wordHighlights:[[Set<Int>]]
    private let lineHighlights:[Set<Int>]
    private let lineLiteralColors:[[Int:LyricColorWord]]
    private let wordLiteralColors:[[[Int:LyricColorWord]]]
    private let kineticSchedule:[KineticTransition]
    let isTimed:Bool
    let linkedWordCount:Int
    let totalWordCount:Int
    let semanticWordCount:Int
    var wordTimingSummary:String{
        if !isTimed{return "Plain lyrics need timestamps before playback."}
        if linkedWordCount==0{return "Line timing only · original visual word sequence, not recognized word times. Improve timing locally to link audio."}
        return "Word timestamps: \(linkedWordCount)/\(totalWordCount) · unlinked lines use original visual sequence."
    }
    init?(_ text:String){
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return nil}
        let parsed=TimedLyrics.parse(text)
        lines=parsed
        isTimed=TimedLyrics.hasWords(parsed)
        tickers=parsed.map{LyricTicker($0.text)}
        kineticSchedule=KineticTransition.shuffledSchedule(count:parsed.count)
        let verified=parsed.indices.map{LyricWords.displaySchedule(parsed[$0],end:TimedLyrics.displayEnd($0,in:parsed))}
        let schedules=parsed.indices.map{LyricWords.legacyAnimationSchedule(parsed[$0],end:TimedLyrics.displayEnd($0,in:parsed))}
        wordSchedules=schedules
        linkedWordCount=verified.reduce(0){$0+$1.filter{$0.linked}.count}
        totalWordCount=verified.reduce(0){$0+$1.count}
        exactWordTiming=parsed.indices.map{LyricWords.exactSchedule(parsed[$0],end:TimedLyrics.displayEnd($0,in:parsed)) != nil}
        let plan=SemanticHighlighting.plan(parsed.map{$0.text})
        semanticWordCount=plan.count
        wordHighlights=parsed.indices.map{i in
            SemanticHighlighting.cueHighlights(plan.highlights[i],words:schedules[i].map{$0.text})
        }
        // Wave/Slide Up show entire rows, including previews. Their
        // color plan must already be present when the row first appears.
        lineHighlights=plan.highlights
        let literalPlan=parsed.indices.map{i in LyricColorWord.plan(parsed[i].text).filter{plan.highlights[i].contains($0.key)}}
        lineLiteralColors=literalPlan
        wordLiteralColors=parsed.indices.map{i in
            LyricColorWord.cuePlan(literalPlan[i],words:schedules[i].map{$0.text})
        }
    }
    struct WordFrame {
        let line:Int
        let words:[TimedLyricWord]
        let previous:[TimedLyricWord]
        let time:Double
        let rate:Double
        let transition:Double
        let visibility:Double
        let reduced:Bool
        let incremental:Bool
        var exactWords:Bool = false
        let start:Double
        let end:Double
        var autoEffect:KineticTransition = .split
        var currentHighlights:[Set<Int>] = []
        var previousHighlights:[Set<Int>] = []
        var currentLiteralColors:[[Int:LyricColorWord]] = []
        var previousLiteralColors:[[Int:LyricColorWord]] = []
    }
    func wordFrame(at time:Double,rate:Double,reduced:Bool,incremental:Bool)->WordFrame?{
        guard isTimed,let line=TimedLyrics.visibleIndex(at:time,in:lines) else{return nil}
        let words=wordSchedules[line]
        guard !words.isEmpty else{return nil}
        let old=TimedLyrics.connected(line-1,line,in:lines) ? wordSchedules[line-1]:[]
        let start=lines[line].time,end=TimedLyrics.displayEnd(line,in:lines)
        let elapsed=max(0,time-start)
        let gap=max(0.001,end-start)
        let transition=reduced ? 1:KineticMotion.curve(elapsed/KineticMotion.duration(window:gap,rate:rate,preferred:0.68))
        return WordFrame(line:line,words:words,previous:old,time:time,rate:rate,transition:transition,visibility:TimedLyrics.visibility(at:time,index:line,in:lines,rate:rate,reduced:reduced),reduced:reduced,incremental:incremental,exactWords:exactWordTiming[line],start:start,end:end,autoEffect:kineticSchedule[line],currentHighlights:wordHighlights[line],previousHighlights:old.isEmpty ? []:wordHighlights[line-1],currentLiteralColors:wordLiteralColors[line],previousLiteralColors:old.isEmpty ? []:wordLiteralColors[line-1])
    }
    struct Slot:Identifiable {
        let id:Int
        let text:String
        let ticker:LyricTicker
        let position:Double
        let emphasis:Double
        let active:Bool
        let highlighted:Set<Int>
        let literalColors:[Int:LyricColorWord]
    }
    struct Display {
        let slots:[Slot]
        let activeText:String
        let progress:Double
    }
    func display(at time:Double,rate:Double,reduced:Bool)->Display?{
        guard isTimed,time>=0,time.isFinite,
              let current=TimedLyrics.visibleIndex(at:time,in:lines),
              let frame=LyricMotion.frame(at:time,rate:rate,lines:lines) else{return nil}
        let visibility=TimedLyrics.visibility(at:time,index:current,in:lines,rate:rate,reduced:reduced)
        let hasPrevious=TimedLyrics.connected(current-1,current,in:lines)
        let hasNext=TimedLyrics.connected(current,current+1,in:lines)
        var slots:[Slot]=[]
        for relative in -2...1{
            let i=current+relative
            guard lines.indices.contains(i),let ticker=tickers[i] else{continue}
            // Never leak nearby words across an instrumental gap.
            if relative == -2 && (!hasPrevious || !TimedLyrics.connected(current-2,current-1,in:lines)){continue}
            if relative == -1 && !hasPrevious{continue}
            if relative == 1 && !hasNext{continue}
            let delay=Double(relative+2)*0.08
            let progress=reduced ? 1:LyricMotion.eased(frame.progress,delay:delay)
            let old=hasPrevious ? LyricMotion.emphasis(relative+1):0
            let new=LyricMotion.emphasis(relative)
            let emphasis=(old+(new-old)*progress)*visibility
            if emphasis<=0.001{continue}
            slots.append(Slot(id:i,text:lines[i].text,ticker:ticker,position:Double(relative)+1-progress,emphasis:emphasis,active:relative==0,highlighted:lineHighlights[i],literalColors:lineLiteralColors[i]))
        }
        return Display(slots:slots,activeText:lines[current].text,progress:reduced ? 1:frame.progress)
    }
}
struct BackgroundLyrics:View {
    let timeline:LyricTimeline
    let clock:Double
    let backgroundClock:Double
    let rate:Double
    let opacity:Double
    let theme:String
    let style:String
    var reactiveColorFrame:BeatReactiveColorFrame?=nil
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var ink:Color{
        ThemeStyle.darkLyrics(theme) ? .black:.white
    }
    var body:some View {
        GeometryReader{geo in
            if let display=timeline.display(at:clock,rate:rate,reduced:reduced){
                let semanticColors=SemanticLyricPaint.colors(theme:theme,clock:backgroundClock,reactiveColorFrame:reactiveColorFrame)
                Group{
                    if style=="Kinetic"{
                        if let phrase=timeline.wordFrame(at:clock,rate:rate,reduced:reduced,incremental:GamePreferences.lyricWords){
                            KineticWordView(frame:phrase,ink:ink,opacity:opacity,semanticColors:semanticColors)
                                .frame(width:geo.size.width*0.96,height:min(geo.size.height*0.34,270))
                        }
                    }else if style=="Cinematic"{
                        if let phrase=timeline.wordFrame(at:clock,rate:rate,reduced:reduced,incremental:GamePreferences.lyricWords){
                            CinematicLyricView(frame:phrase,ink:ink,opacity:opacity,accent:ThemeStyle.accent(theme),selection:GamePreferences.cinematicEffect,semanticColors:semanticColors)
                                .frame(width:geo.size.width*0.94,height:min(geo.size.height*0.34,270))
                        }
                    }else if style=="Slide Up"{
                        LyricsSlideUp(display:display,ink:ink,opacity:opacity,semanticColors:semanticColors,clock:clock,reduced:reduced)
                            .frame(width:geo.size.width*0.92,height:138)
                    }else{
                        LyricsWave(display:display,clock:clock,ink:ink,opacity:opacity,reduced:reduced,semanticColors:semanticColors)
                            .frame(width:geo.size.width,height:138)
                    }
                }
                .position(x:geo.size.width/2,y:geo.size.height*0.43)
                .accessibilityElement(children:.ignore)
                .accessibilityLabel(Text(display.activeText))
            }
        }.allowsHitTesting(false)
    }
}
private struct LyricsSlideUp:View {
    let display:LyricTimeline.Display
    let ink:Color
    let opacity:Double
    let semanticColors:[Color]
    let clock:Double
    let reduced:Bool
    private let rowHeight:CGFloat=46
    private func styled(_ text:Text)->some View{
        text.font(.system(size:19,weight:.semibold,design:.rounded))
            .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.68)
            .frame(maxWidth:.infinity).frame(height:rowHeight)
    }
    var body:some View{
        ZStack{
            ForEach(display.slots){slot in
                let named=GamePreferences.colorWords ? slot.literalColors:[:]
                let semantic=slot.highlighted.subtracting(Set(named.keys))
                let selected=Set(named.keys).union(GamePreferences.semanticHighlighting ? semantic:[])
                styled(Text(slot.text)).foregroundStyle(SemanticLyricPaint.normalInk(ink,opacity:opacity))
                    .mask(styled(SemanticLyricPaint.mask(slot.text,selected:Set(SemanticHighlighting.tokens(slot.text).indices).subtracting(selected))))
                    .overlay{
                        ZStack{
                            if GamePreferences.semanticHighlighting && !semanticColors.isEmpty && !semantic.isEmpty{
                                LinearGradient(colors:semanticColors.count==1 ? [semanticColors[0],semanticColors[0]]:semanticColors,startPoint:.topLeading,endPoint:.bottomTrailing)
                                    .mask(styled(SemanticLyricPaint.mask(slot.text,selected:semantic)))
                            }
                            // Every literal word uses its own named color
                            // from the first visible row frame.
                            ForEach(Array(Set(named.values)).sorted{$0.hex<$1.hex},id:\.self){kind in
                                let tokens=Set(named.compactMap{$0.value==kind ? $0.key:nil})
                                let colors=SemanticLyricPaint.literal(kind,semantic:semanticColors,clock:clock,reduced:reduced)
                                LinearGradient(colors:colors.count==1 ? [colors[0],colors[0]]:colors,startPoint:.topLeading,endPoint:.bottomTrailing)
                                    .mask(styled(SemanticLyricPaint.mask(slot.text,selected:tokens)))
                            }
                        }
                    }
                    .compositingGroup()
                    .opacity(SemanticLyricPaint.emphasis(opacity)*slot.emphasis)
                    .offset(y:CGFloat(slot.position)*rowHeight)
                    .accessibilityHidden(true)
            }
        }
        .frame(height:rowHeight*3)
        .clipped()
        // The text enters and exits behind soft, invisible edges.
        .mask(LinearGradient(stops:[.init(color:.clear,location:0),.init(color:.black,location:0.18),.init(color:.black,location:0.82),.init(color:.clear,location:1)],startPoint:.top,endPoint:.bottom))
    }
}
private struct LyricsWave:View{
    let display:LyricTimeline.Display
    let clock:Double
    let ink:Color
    let opacity:Double
    let reduced:Bool
    let semanticColors:[Color]
    var body:some View {
        Canvas { ctx,size in
            guard size.width>0,size.height>0 else{return}
            let width=Double(size.width)
            let amplitude=min(14,width*0.04)
            let period=max(280,width*1.12)
            let k=2*Double.pi/period
            let step=36.0
            // One stable path per row. All text travels with the original
            // audio clock; switching phrases never restarts the motion.
            for slot in display.slots{
                let base=Double(size.height)/2+slot.position*step
                func y(_ x:Double)->Double{base+amplitude*sin(x*k-0.8)}
                let alpha=opacity*slot.emphasis
                if alpha<=0.001{continue}
                var path=Path()
                path.move(to:CGPoint(x:0,y:y(0)))
                for x in stride(from:0.0,through:width+4,by:4){path.addLine(to:CGPoint(x:x,y:y(x)))}
                ctx.stroke(path,with:.color(ink.opacity(alpha*0.38)),lineWidth:0.8)
                let ticker=slot.ticker
                let named=GamePreferences.colorWords ? slot.literalColors:[:]
                // One palette per token, not per glyph. The selection is
                // stable as the ticker scrolls and loops.
                var paints:[Int:[Color]]=[:]
                for token in slot.highlighted.union(Set(named.keys)){
                    let colors=SemanticLyricPaint.palette(semantic:semanticColors,selected:slot.highlighted.contains(token),literal:named[token],clock:clock,reduced:reduced)
                    if !colors.isEmpty{paints[token]=colors}
                }
                let position=reduced ? 0:(max(0,clock)*32).truncatingRemainder(dividingBy:ticker.length)
                var index=ticker.index(at:position)
                var x=ticker.starts[index]-position
                while x<width+25 {
                    let advance=ticker.widths[index]
                    let center=x+advance/2
                    let char=ticker.glyphs[index]
                    if center > -25,char != " "{
                        let slope=amplitude*k*cos(center*k-0.8)
                        var glyph=ctx
                        glyph.translateBy(x:CGFloat(center),y:CGFloat(y(center)-10))
                        glyph.rotate(by:.radians(atan(slope)))
                        let token=ticker.tokenIndices[index]
                        if let paint=paints[token],let span=ticker.tokenSpans[token]{
                            let local=ticker.starts[index]+advance/2
                            var painted=glyph.resolve(Text(char).font(.system(size:LyricTicker.fontSize,weight:.semibold)))
                            painted.shading=SemanticLyricPaint.shade(paint,from:CGPoint(x:span.lowerBound-local,y:-Double(LyricTicker.fontSize)/2),to:CGPoint(x:span.upperBound-local,y:Double(LyricTicker.fontSize)/2))
                            glyph.opacity*=SemanticLyricPaint.emphasis(opacity)*slot.emphasis
                            glyph.draw(painted,at:.zero)
                        }else{
                            glyph.draw(Text(char).font(.system(size:LyricTicker.fontSize,weight:.semibold)).foregroundColor(ink.opacity(alpha)),at:.zero)
                        }
                    }
                    x+=advance
                    index=(index+1)%ticker.glyphs.count
                }
            }
        }.clipped().accessibilityHidden(true)
    }
}


// Condensed, uppercase lyric compositions inspired by the supplied motion
// typography reference. The effect never changes the actual background or
// interferes with touch input; no full-screen flashes or VHS glitches.
struct LyricStyleIllustration:View{
    let style:String
    var body:some View{
        ZStack{
            LinearGradient(colors:[Color(red:0.28,green:0.33,blue:0.47),Color(red:0.13,green:0.17,blue:0.25)],startPoint:.topLeading,endPoint:.bottomTrailing)
            if style=="Kinetic"{
                GeometryReader{geo in
                    KineticWordView(frame:.init(line:1,words:["DESIGN","BEYOND","THE","OBVIOUS"].enumerated().map{TimedLyricWord(time:Double($0.offset),text:$0.element)},previous:[],time:5,rate:1,transition:1,visibility:1,reduced:true,incremental:false,start:0,end:6),ink:.white,opacity:0.86)
                        .frame(width:geo.size.width*0.9,height:geo.size.height*0.85)
                        .position(x:geo.size.width/2,y:geo.size.height/2)
                }
            }else if style=="Cinematic"{
                ZStack{
                    Text("FEEL THE").font(.system(size:12,weight:.heavy)).fontWidth(.condensed).foregroundStyle(.cyan.opacity(0.65)).offset(x:-1.5,y:-9)
                    Text("FEEL THE").font(.system(size:12,weight:.heavy)).fontWidth(.condensed).foregroundStyle(.white).offset(y:-9)
                    Text("MOMENT").font(.system(size:17,weight:.heavy)).fontWidth(.condensed).foregroundStyle(.pink.opacity(0.65)).offset(x:2,y:7)
                    Text("MOMENT").font(.system(size:17,weight:.heavy)).fontWidth(.condensed).foregroundStyle(.white).offset(y:7)
                }.rotationEffect(.degrees(-7))
            }else if style=="Slide Up"{
                VStack(spacing:4){
                    Text("IN THE QUIET").opacity(0.28)
                    Text("FOLLOW THE LIGHT").opacity(0.9)
                    Text("KEEP MOVING").opacity(0.28)
                }.font(.system(size:10,weight:.semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.5)
            }else{
                Canvas{ctx,size in
                    let words=Array("FOLLOW THE LIGHT · FOLLOW THE LIGHT")
                    let width=Double(size.width)
                    let k=2*Double.pi/max(1,width)
                    for (i,char) in words.enumerated(){
                        let x=Double(i)*5.5-10
                        if x<0 || x>width{continue}
                        let y=Double(size.height)*0.5+7*sin(x*k)
                        var layer=ctx
                        layer.translateBy(x:CGFloat(x),y:CGFloat(y))
                        layer.rotate(by:.radians(atan(7*k*cos(x*k))))
                        layer.draw(Text(String(char)).font(.system(size:9,weight:.semibold)).foregroundColor(.white.opacity(0.8)),at:.zero)
                    }
                }
            }
        }.accessibilityHidden(true)
    }
}




// Measured typography with stable final glyph positions. All motion is driven
// by the audio clock; no timers, random state, or independent animations.
// Use the original SwiftUI font and the original resolved word throughout.
// Cached normalized letter boundaries are only needed for emphasized words.
private final class KineticLetterCuts:NSObject {
    let edges:[CGFloat]
    init(_ edges:[CGFloat]){self.edges=edges}
    private static let cache:NSCache<NSString,KineticLetterCuts>={
        let cache=NSCache<NSString,KineticLetterCuts>()
        cache.countLimit=256
        return cache
    }()
    static func edges(_ word:String,context:GraphicsContext,width:CGFloat,base:CGFloat,ink:Color)->[CGFloat]?{
        let chars=Array(word)
        guard chars.count>=3,chars.count<=14,width>0,
              word.unicodeScalars.allSatisfy({$0.value>=0x20 && $0.value<=0x052F}) else{return nil}
        if let stored=cache.object(forKey:word as NSString){return stored.edges}
        var edges:[CGFloat]=[0]
        for i in 1..<chars.count {
            let prefix=String(chars.prefix(i))
            let text=Text(prefix).font(.system(size:base,weight:.heavy)).fontWidth(.condensed).tracking(-0.45).foregroundColor(ink)
            let measured=context.resolve(text).measure(in:CGSize(width:4000,height:200)).width
            let previous=edges.last ?? 0
            edges.append(min(1,max(previous,measured/width)))
        }
        edges.append(1)
        cache.setObject(KineticLetterCuts(edges),forKey:word as NSString)
        return edges
    }
}

private struct KineticWordView:View {
    let frame:LyricTimeline.WordFrame
    let ink:Color
    let opacity:Double
    var semanticColors:[Color]=[]

    private var effect:KineticTransition {
        KineticTransition(rawValue:KineticTransition.normalizedSelection(GamePreferences.kineticTransition)) ?? frame.autoEffect
    }

    private func render(_ original:GraphicsContext,size:CGSize,words:[TimedLyricWord],line:Int,old:Bool,style:KineticTransition,face:Bool=false){
        guard !words.isEmpty,size.width>0,size.height>0 else{return}
        let width=size.width,height=size.height
        let rows=KineticLayout.rows(words.map{$0.text})
        guard !rows.isEmpty else{return}
        let variant=((line%4)+4)%4
        let phase=frame.transition
        let leaving=old ? phase:0
        var context=original
        // Render opaque letters first; apply lyric opacity once to the complete layer.
        context.opacity=1
        if old && !face {context.opacity*=1-KineticMotion.curve(leaving/0.75)}
        context.translateBy(x:width/2,y:height/2)
        if !frame.reduced && !face && old{
            context.translateBy(x:0,y:-CGFloat(leaving)*height*0.055)
            let shrink=1-CGFloat(leaving)*0.035
            context.scaleBy(x:shrink,y:shrink)
        }
        let maxWidth=width*0.94
        let maxHeight=height*0.88
        let base:CGFloat=48
        let gap:CGFloat=3
        let highlights=old ? frame.previousHighlights:frame.currentHighlights
        let named=old ? frame.previousLiteralColors:frame.currentLiteralColors
        let resolved=words.enumerated().map{i,word in
            SemanticPaintedWord(word.text.uppercased(),context:context,base:base,ink:SemanticLyricPaint.normalInk(ink,opacity:opacity),
                selected:highlights.indices.contains(i) ? highlights[i]:[],colors:semanticColors,
                literal:named.indices.contains(i) ? named[i]:[:],clock:frame.time,reduced:frame.reduced)
        }
        let measures=resolved.map{$0.measured}
        let accented=KineticMotion.accentIndices(words.map{$0.text},limit:GamePreferences.kineticAccentLimit)
        let totals=rows.map{row in row.indices.reduce(CGFloat(0)){$0+measures[$1].width}+CGFloat(max(0,row.indices.count-1))*base*0.17}
        let rawScales=rows.enumerated().map{idx,row in
            min(maxWidth/max(1,totals[idx]),CGFloat(row.emphasis ? 2.45:1.55))
        }
        let rawHeights=rows.enumerated().map{idx,row in
            (row.indices.map{measures[$0].height}.max() ?? base)*rawScales[idx]
        }
        let scale=min(1,maxHeight/max(1,rawHeights.reduce(0,+)+gap*CGFloat(max(0,rows.count-1))))
        let heights=rawHeights.map{$0*scale}
        let blockHeight=heights.reduce(0,+)+gap*CGFloat(max(0,rows.count-1))*scale
        var y = -blockHeight/2
        // Intentionally no floating ornaments: the animation is the typography.
        for (rowIndex,row) in rows.enumerated(){
            let rowScale=rawScales[rowIndex]*scale
            let rowWidth=totals[rowIndex]*rowScale
            let align:CGFloat=variant==2 ? -1:variant==3 ? 1:0
            let center=align*(maxWidth-rowWidth)/2
            var x=center-rowWidth/2
            for index in row.indices{
                let word=words[index]
                let measured=measures[index]
                let next=index+1<words.count ? words[index+1].time:frame.end
                // Keep the legacy whole-phrase schedule for all other
                // transitions. Spring gets enough room between synthetic cues.
                let stagger=style == .spring
                    ? min(0.34*frame.rate,max(0.001,(frame.end-frame.start)*0.90/Double(max(1,words.count))))
                    : min(0.09*frame.rate,max(0.001,(frame.end-frame.start)*0.42/Double(max(1,words.count))))
                let begin=frame.incremental ? word.time:frame.start+Double(index)*stagger
                let available=frame.incremental ? max(0.001,next-begin):max(0.001,frame.end-begin)
                var wordStyle=accented.contains(index) ? style:.split
                let window=max(0.001,min(frame.end-begin,max(available*1.35,0.25*frame.rate)))
                let count=word.text.uppercased().count
                let duration:Double
                if style == .spring{
                    let nextCue=index+1<words.count
                        ? (frame.incremental ? next:frame.start+Double(index+1)*stagger)
                        : frame.end
                    let budget=KineticMotion.springCueWindow(start:begin,next:min(frame.end,nextCue),rate:frame.rate)
                    // Very short or simultaneous cues cannot contain readable
                    // letter animation: show the intact word instead.
                    if wordStyle == .spring && !KineticMotion.springCanAnimate(count:count,window:budget,rate:frame.rate){
                        wordStyle = .split
                    }
                    duration=wordStyle == .spring
                        ? KineticMotion.springDuration(count:count,window:budget,rate:frame.rate)
                        : min(budget,0.18*max(0.01,frame.rate))
                }else{
                    duration=KineticMotion.duration(window:window,rate:frame.rate,preferred:0.64)
                }
                let reveal=old || frame.reduced ? 1:duration<=0 ? (frame.time>=begin ? 1:0):min(1,max(0,(frame.time-begin)/duration))
                if reveal>0{
                    var item=context
                    let wordWidth=measured.width*rowScale
                    item.translateBy(x:x+wordWidth/2,y:y+heights[rowIndex]/2)
                    item.scaleBy(x:rowScale,y:rowScale)
                    drawWord(item,word:word.text.uppercased(),resolved:resolved[index],measured:measured,base:base,phase:reveal,style:wordStyle,index:index)
                }
                x+=(measured.width+base*0.17)*rowScale
            }
            y+=heights[rowIndex]+gap*scale
        }
    }

    private func drawWord(_ ctx:GraphicsContext,word:String,resolved:SemanticPaintedWord,measured:CGSize,base:CGFloat,phase:Double,style:KineticTransition,index:Int){
        let p=KineticMotion.curve(phase)
        let rest=CGFloat(1-p)
        if frame.reduced || phase>=1 {
            resolved.draw(in:ctx)
            return
        }
        switch style{
        case .spring:
            guard let edges=KineticLetterCuts.edges(word,context:ctx,width:measured.width,base:base,ink:ink) else{
                var item=ctx
                item.opacity*=p
                item.translateBy(x:0,y:rest*base*0.22)
                resolved.draw(in:item)
                return
            }
            let count=edges.count-1
            // Match the approved preview: identical local trajectories, each
            // letter delayed, 30% initial scale, damped overshoot to rest.
            // Fully opaque glyphs share the existing composited lyric layer.
            var completed=0
            for i in 0..<count{
                let local=KineticMotion.springLetterPhase(phase,index:i,count:count)
                if local>=1{completed+=1;continue}
                if local<=0{continue}
                let motion=KineticMotion.spring(local)
                let left=measured.width*(edges[i]-0.5)
                let right=measured.width*(edges[i+1]-0.5)
                let center=(left+right)/2
                let remaining=CGFloat(1-motion)
                var item=ctx
                // The displacement is relative to each glyph's own center,
                // never a single origin for the entire word.
                item.translateBy(x:center-base*(13.0/43.0)*remaining,y:base*(20.0/43.0)*remaining)
                item.rotate(by:.degrees(-25*(1-motion)))
                let scale=CGFloat(0.30+0.70*motion)
                item.scaleBy(x:scale,y:scale)
                item.translateBy(x:-center,y:0)
                let extraLeft:CGFloat=i==0 ? 3:0
                let extraRight:CGFloat=i==count-1 ? 3:0
                item.clip(to:Path(CGRect(x:left-extraLeft,y:-measured.height/2-4,width:max(0.01,right-left+extraLeft+extraRight),height:measured.height+8)))
                resolved.draw(in:item)
            }
            // Paint the completed prefix only once. No full-word crossfade
            // and no per-letter opacity buildup where moving letters touch.
            if completed>0{
                var settled=ctx
                let left = -measured.width/2-3
                let right=completed==count ? measured.width/2+3:measured.width*(edges[completed]-0.5)
                settled.clip(to:Path(CGRect(x:left,y:-measured.height/2-4,width:max(0,right-left),height:measured.height+8)))
                resolved.draw(in:settled)
            }

        default:
            var item=ctx
            item.opacity*=p
            item.translateBy(x:0,y:rest*min(11,measured.height*0.21))
            resolved.draw(in:item)
        }
    }

    private func face(_ words:[TimedLyricWord],line:Int,old:Bool,style:KineticTransition,face:Bool=false)->some View {
        Canvas{ctx,size in
            render(ctx,size:size,words:words,line:line,old:old,style:style,face:face)
        }
    }

    private func cube(size:CGSize,vertical:Bool)->some View{
        let p=frame.transition
        let angle=p*Double.pi/2
        let radius=(vertical ? size.height:size.width)/2
        // The faces meet along a single rotating edge. Their centers
        // converge on their final positions with zero end velocity.
        let oldOffset=radius*CGFloat(cos(angle)-sin(angle)-1)
        let newOffset=radius*CGFloat(cos(angle)+sin(angle)-1)
        let axis:(x:CGFloat,y:CGFloat,z:CGFloat)=vertical ? (1,0,0):(0,1,0)
        let direction:Double=vertical ? 1:-1
        let outgoingAnchor:UnitPoint=vertical ? .top:.leading
        let incomingAnchor:UnitPoint=vertical ? .bottom:.trailing
        return ZStack {
            if !frame.previous.isEmpty && p<1{
                face(frame.previous,line:frame.line-1,old:true,style:.split,face:true)
                    .rotation3DEffect(.degrees(direction*p*90),axis:axis,anchor:outgoingAnchor,perspective:0.30)
                    .opacity(max(0,cos(angle)))
                    .offset(x:vertical ? 0:oldOffset*0.10,y:vertical ? oldOffset*0.10:0)
            }
            face(frame.words,line:frame.line,old:false,style:.split,face:true)
                .rotation3DEffect(.degrees(direction*(p-1)*90),axis:axis,anchor:incomingAnchor,perspective:0.30)
                .opacity(min(1,sin(angle)*1.15))
                .offset(x:vertical ? 0:newOffset*0.10,y:vertical ? newOffset*0.10:0)
        }
    }
    var body:some View{
        GeometryReader{geo in
            let style=effect
            if !frame.reduced && !frame.previous.isEmpty && frame.transition<1 && (style == .cubeHorizontal || style == .cubeVertical){
                cube(size:geo.size,vertical:style == .cubeVertical)
            }else{
                Canvas{ctx,size in
                    if !frame.previous.isEmpty && frame.transition<1 && !frame.reduced{
                        render(ctx,size:size,words:frame.previous,line:frame.line-1,old:true,style:style)
                    }
                    render(ctx,size:size,words:frame.words,line:frame.line,old:false,style:style)
                }
            }
        }.compositingGroup().opacity(SemanticLyricPaint.emphasis(opacity)*frame.visibility).clipped().accessibilityHidden(true)
    }
}

// Independent cinematic lyric style. It never changes the game background,
// flashes the full screen, or draws anything outside the lyric region.
private struct CinematicLyricView:View {
    let frame:LyricTimeline.WordFrame
    let ink:Color
    let opacity:Double
    let accent:Color
    let selection:String
    var semanticColors:[Color]=[]

    private var effect:CinematicEffect{
        CinematicEffect(rawValue:selection) ?? CinematicEffect.auto(line:frame.line)
    }

    private func composition(_ words:[TimedLyricWord],old:Bool)->some View {
        Canvas{context,size in
            guard !words.isEmpty,size.width>0,size.height>0 else{return}
            let rows=KineticLayout.rows(words.map{$0.text})
            guard !rows.isEmpty else{return}
            let base:CGFloat=48
            let gap:CGFloat=4
            let highlights=old ? frame.previousHighlights:frame.currentHighlights
            let named=old ? frame.previousLiteralColors:frame.currentLiteralColors
            let resolved=words.enumerated().map{i,word in
                SemanticPaintedWord(word.text.uppercased(),context:context,base:base,ink:SemanticLyricPaint.normalInk(ink,opacity:opacity),
                    selected:highlights.indices.contains(i) ? highlights[i]:[],colors:semanticColors,
                    literal:named.indices.contains(i) ? named[i]:[:],clock:frame.time,reduced:frame.reduced)
            }
            let measures=resolved.map{$0.measured}
            let totals=rows.map{row in row.indices.reduce(CGFloat(0)){$0+measures[$1].width}+CGFloat(max(0,row.indices.count-1))*base*0.17}
            let scales=rows.enumerated().map{i,row in
                min(size.width*0.90/max(1,totals[i]),CGFloat(row.emphasis ? 2.45:1.55))
            }
            let heights=rows.enumerated().map{i,row in
                (row.indices.map{measures[$0].height}.max() ?? base)*scales[i]
            }
            let fit=min(1,size.height*0.78/max(1,heights.reduce(0,+)+gap*CGFloat(max(0,rows.count-1))))
            let h=heights.reduce(0,+)*fit+gap*fit*CGFloat(max(0,rows.count-1))
            var y=(size.height-h)/2
            for (rowIndex,row) in rows.enumerated(){
                let scale=scales[rowIndex]*fit
                let height=heights[rowIndex]*fit
                var x=(size.width-totals[rowIndex]*scale)/2
                for index in row.indices{
                    let begin=frame.incremental ? words[index].time:frame.start+Double(index)*0.06*frame.rate
                    let window=max(0.001,frame.end-begin)
                    let duration=KineticMotion.duration(window:window,rate:frame.rate,preferred:0.48)
                    let p=old || frame.reduced ? 1:KineticMotion.curve((frame.time-begin)/duration)
                    if p>0{
                        var item=context
                        item.translateBy(x:x+measures[index].width*scale/2,y:y+height/2)
                        item.scaleBy(x:scale,y:scale)
                        item.opacity*=p
                        if !frame.reduced && !old && effect == .burst{
                            let energy=CGFloat(1-p)
                            let offset=energy*3.2
                            let font=Text(words[index].text.uppercased()).font(.system(size:base,weight:.heavy)).fontWidth(.condensed).tracking(-0.45)
                            var glow=item
                            glow.opacity*=0.30*Double(energy)
                            glow.addFilter(.blur(radius:2.5))
                            glow.draw(glow.resolve(font.foregroundColor(accent)),at:.zero)
                            var warm=item
                            warm.opacity*=0.55*Double(energy)
                            warm.draw(warm.resolve(font.foregroundColor(accent)),at:CGPoint(x:offset,y:0))
                            var cool=item
                            cool.opacity*=0.45*Double(energy)
                            cool.draw(cool.resolve(font.foregroundColor(.cyan)),at:CGPoint(x:-offset,y:0))
                        }
                        resolved[index].draw(in:item)
                    }
                    x+=(measures[index].width+base*0.17)*scale
                }
                y+=height+gap*fit
            }
        }
    }

    var body:some View {
        let p=frame.reduced ? 1:frame.transition
        let r=1-p
        let exit=KineticMotion.curve(p)
        ZStack{
            if !frame.previous.isEmpty && p<1 && !frame.reduced{
                composition(frame.previous,old:true)
                    .scaleEffect(effect == .burst ? 1+0.12*p:1-0.045*p)
                    .rotation3DEffect(.degrees(effect == .perspective ? -35*p:0),axis:(x:0.25,y:1,z:0),perspective:0.35)
                    .offset(x:effect == .perspective ? -18*p:0,y:-8*p)
                    .blur(radius:effect == .morph ? 5*p:0)
                    .opacity(1-exit)
            }
            composition(frame.words,old:false)
                .scaleEffect(effect == .burst ? 0.78+0.22*p:effect == .morph ? 1+0.09*r:0.92+0.08*p)
                .rotation3DEffect(.degrees(effect == .perspective ? 48*r:0),axis:(x:0.25,y:1,z:0),perspective:0.35)
                .rotationEffect(.degrees(effect == .burst ? -5*r:effect == .perspective ? 4*r:0))
                .offset(x:effect == .perspective ? 20*r:0,y:effect == .morph ? 8*r:0)
                .blur(radius:effect == .morph ? 5*r:0)
        }.opacity(SemanticLyricPaint.emphasis(opacity)*frame.visibility).clipped().accessibilityHidden(true)
    }
}

// Modal fits its actual content, using scrolling only on a short screen.
// The background and panel are outside the clipped playfield.
