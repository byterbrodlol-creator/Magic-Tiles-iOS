import SwiftUI
import UIKit
import QuartzCore

struct CrownMark:Shape {
    func path(in r:CGRect)->Path {
        func p(_ x:CGFloat,_ y:CGFloat)->CGPoint{CGPoint(x:r.minX+r.width*x,y:r.minY+r.height*y)}
        var a=Path()
        a.move(to:p(0.06,0.12));a.addLine(to:p(0.31,0.43));a.addLine(to:p(0.50,0.02))
        a.addLine(to:p(0.69,0.43));a.addLine(to:p(0.94,0.12));a.addLine(to:p(0.79,0.78))
        a.addLine(to:p(0.21,0.78));a.closeSubpath()
        a.move(to:p(0.21,0.91));a.addLine(to:p(0.79,0.91))
        return a
    }
}
struct MedalMark:View {
    let crown:Bool
    let earned:Bool
    var size:CGFloat=23
    var body:some View {
        Group {
            if crown {CrownMark().stroke(earned ? Color.yellow:Color.white.opacity(0.85),style:StrokeStyle(lineWidth:max(1.3,size*0.075),lineCap:.square,lineJoin:.miter,miterLimit:8))}
            else{Image(systemName:"star.fill").resizable().scaledToFit().foregroundStyle(earned ? Color.yellow:Color.white.opacity(0.85))}
        }.frame(width:size,height:size).accessibilityLabel(crown ? "Crown":"Star")
    }
}
struct RollingDigit:View,Animatable {
    var position:Double
    var size:CGFloat
    var animatableData:Double {get{position}set{position=newValue}}
    var body:some View {
        let h=size*1.16
        let base=Int(floor(position))
        let fraction=position-Double(base)
        ZStack {
            ForEach(-1...2,id:\.self){offset in
                Text(String(((base+offset)%10+10)%10)).font(.system(size:size,weight:.heavy,design:.rounded)).monospacedDigit()
                    .frame(width:size*0.67,height:h).offset(y:CGFloat(Double(offset)-fraction)*h)
            }
        }.frame(width:size*0.67,height:h).clipped()
    }
}
struct RollingPlace:View {
    let digit:Int
    let size:CGFloat
    let delay:Double
    @Environment(\.accessibilityReduceMotion) var reduced
    @State private var position=0.0
    var body:some View {
        Group {
            if reduced {
                Text(String(digit)).font(.system(size:size,weight:.heavy,design:.rounded)).monospacedDigit()
                    .frame(width:size*0.67,height:size*1.16).id(digit).transition(.opacity).animation(.easeInOut(duration:0.16),value:digit)
            }else{RollingDigit(position:position,size:size)}
        }.onAppear{position=Double(digit)}
        .onChange(of:digit){v in
            var delta=v-((Int(position.rounded())%10+10)%10)
            if delta>5{delta-=10};if delta < -5{delta+=10}
            if delta != 0{withAnimation(.easeInOut(duration:0.32).delay(delay)){position += Double(delta)}}
        }
    }
}
struct RollingNumber:View {
    let value:Int
    var size:CGFloat=45
    var grouped=false
    var animateEntry=false
    @State private var ready=false
    var body:some View{
        let digits=Array(String(max(0,value)).reversed()).compactMap{$0.wholeNumberValue}
        HStack(spacing:0){
            ForEach(Array(digits.indices.reversed()),id:\.self){i in
                RollingPlace(digit:animateEntry && !ready ? 0:digits[i],size:size,delay:Double(min(5,i))*0.025)
                if grouped && i>0 && i%3==0{Text(",").font(.system(size:size,weight:.heavy,design:.rounded))}
            }
        }.fixedSize(horizontal:true,vertical:false).accessibilityElement(children:.ignore).accessibilityLabel(Text(String(value)))
        .onAppear{if animateEntry{DispatchQueue.main.async{ready=true}}else{ready=true}}
    }
}
struct PressWave:Identifiable {
    let id=UUID()
    let point:CGPoint
    let time:Date
}
struct RippleLayer:View {
    let waves:[PressWave]
    let color:Color
    let reduced:Bool
    var body:some View {
        if !waves.isEmpty{
            TimelineView(.animation(minimumInterval:1.0/60)){timeline in
                Canvas{ctx,size in
                    for wave in waves{
                        let t=max(0,min(1,timeline.date.timeIntervalSince(wave.time)/0.48))
                        if t<1{
                            let a=0.44*pow(1-t,1.1)
                            if reduced{ctx.fill(Path(CGRect(origin:.zero,size:size)),with:.color(color.opacity(a)))}
                            else{
                                let radius=max(1,CGFloat(1-pow(1-t,2))*hypot(size.width,size.height))
                                let r=CGRect(x:wave.point.x-radius,y:wave.point.y-radius,width:radius*2,height:radius*2)
                                ctx.fill(Path(ellipseIn:r),with:.radialGradient(Gradient(colors:[color.opacity(a),color.opacity(a*0.90),color.opacity(a*0.25),.clear]),center:wave.point,startRadius:0,endRadius:radius))
                            }
                        }
                    }
                }
            }.allowsHitTesting(false)
        }
    }
}
struct RippleButtonStyle:ButtonStyle {
    var radius:CGFloat=12
    var color:Color?=nil
    func makeBody(configuration:Configuration)->some View {
        RippleButtonBody(configuration:configuration,radius:radius,color:color ?? ThemeStyle.accent(GamePreferences.theme))
    }
}
private struct RippleButtonBody:View {
    let configuration:ButtonStyle.Configuration
    let radius:CGFloat
    let color:Color
    @Environment(\.accessibilityReduceMotion) var reduced
    @State private var progress:CGFloat=1
    @State private var generation=0
    var body:some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduced ? 0.95:1)
            .animation(.easeOut(duration:0.12),value:configuration.isPressed)
            .contentShape(Rectangle())
            .overlay {
                GeometryReader{geo in
                    ZStack {
                        RoundedRectangle(cornerRadius:radius).fill(color.opacity(configuration.isPressed ? 0.23:0))
                        if reduced{
                            RoundedRectangle(cornerRadius:radius).fill(color.opacity(Double(1-progress)*0.32))
                        }else{
                            Circle().fill(color.opacity(0.48))
                                .frame(width:max(1,hypot(geo.size.width,geo.size.height)*2),height:max(1,hypot(geo.size.width,geo.size.height)*2))
                                .scaleEffect(max(0.04,progress))
                                .opacity(Double(1-progress))
                                .position(x:geo.size.width/2,y:geo.size.height/2)
                        }
                    }
                }.clipShape(RoundedRectangle(cornerRadius:radius))
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .onChange(of:configuration.isPressed){pressed in
                if pressed {
                    generation+=1
                    let token=generation
                    var tx=Transaction();tx.disablesAnimations=true
                    withTransaction(tx){progress=0.07}
                    DispatchQueue.main.async {
                        guard token==generation else{return}
                        withAnimation(.easeOut(duration:0.46)){progress=1}
                    }
                }
            }
    }
}
struct SelectedSongOutline:View {
    let theme:String
    @Environment(\.accessibilityReduceMotion) var reduced
    var body:some View{
        TimelineView(.animation(minimumInterval:1.0/30,paused:reduced)){timeline in
            let angle=reduced ? 0:timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:7)/7*360
            RoundedRectangle(cornerRadius:21).stroke(AngularGradient(colors:ThemeStyle.ring(theme),center:.center,angle:.degrees(angle)),lineWidth:1.8).padding(-4)
        }.allowsHitTesting(false)
    }
}
struct AddSongPlaylist:View {
    @ObservedObject var game:Game
    let track:SavedTrack
    @Environment(\.dismiss) var dismiss
    var body:some View{
        NavigationStack{
            List{
                Section(track.displayTitle){
                    if game.playlists.isEmpty{Text("Create a playlist in Settings → Manage playlists first.").foregroundStyle(.secondary)}
                    ForEach(game.playlists){list in
                        Button{if !list.fingerprints.contains(track.fingerprint){game.togglePlaylistTrack(list.id,track.fingerprint)}}label:{
                            HStack{Image(systemName:"music.note.list");Text(list.name);Spacer();Image(systemName:list.fingerprints.contains(track.fingerprint) ? "checkmark.circle.fill":"plus.circle")}
                        }.disabled(list.fingerprints.contains(track.fingerprint))
                    }
                }
            }.navigationTitle("Add to playlist").toolbar{ToolbarItem(placement:.confirmationAction){Button("Done"){dismiss()}}}
        }.tint(ThemeStyle.accent(GamePreferences.theme))
    }
}
struct FailurePanel:View {
    let track:SavedTrack?
    let title:String
    let mode:String
    let score:Int
    let best:Int
    let record:PlayRecord?
    let newRecord:Bool
    let continueGame:()->Void
    let retry:()->Void
    let quit:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var appeared=false
    @State private var leaving=false
    private var accent:Color{ThemeStyle.accent(GamePreferences.theme)}
    private var muted:Color{Color.white.opacity(0.68)}
    var body:some View{
        VStack(spacing:13){
            HStack(alignment:.top,spacing:15){
                if let track=track{SongArtwork(track:track,size:94)}
                else{RoundedRectangle(cornerRadius:9).fill(accent.opacity(0.16)).frame(width:94,height:94).overlay{Image(systemName:"music.note").font(.largeTitle)}}
                VStack(alignment:.leading,spacing:10){
                    Text(title).font(.system(size:20,weight:.bold)).lineLimit(2).fixedSize(horizontal:false,vertical:true)
                    Text(mode.uppercased()).font(.system(size:12,weight:.heavy)).tracking(1).padding(.horizontal,11).padding(.vertical,6).background(accent.opacity(0.27),in:RoundedRectangle(cornerRadius:6))
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            VStack(spacing:1){
                Text("SCORE").font(.system(size:13,weight:.heavy)).tracking(1).foregroundStyle(muted)
                RollingNumber(value:score,size:57,grouped:true,animateEntry:true)
                    .overlay{if newRecord && !reduced{RecordConfetti().allowsHitTesting(false).accessibilityHidden(true)}}
                if newRecord{Text("NEW BEST").font(.caption.bold()).tracking(1).foregroundStyle(.yellow)}
                Text(String(format:"%.1f%% ACCURACY",record?.accuracy ?? 0)).font(.system(size:17,weight:.bold)).foregroundStyle(muted)
            }
            HStack(spacing:13){ForEach(0..<6){i in MedalMark(crown:i>=3,earned:i<3 ? i<(record?.stars ?? 0):i-3<(record?.crowns ?? 0),size:24)}}
            Divider()
            HStack(spacing:0){
                metric("PERFECT",record?.perfect ?? 0,.yellow);line
                metric("GREAT",record?.great ?? 0,Color(red:0.31,green:0.89,blue:0.47));line
                metric("COOL",record?.cool ?? 0,Color(red:0.52,green:0.86,blue:1));line
                metric("MAX COMBO",record?.maxCombo ?? 0,.white)
            }
            Divider()
            HStack(spacing:12){
                VStack(alignment:.leading,spacing:7){
                    Label(String(format:"%.2f× max speed",record?.maxRate ?? 1),systemImage:"bolt.fill")
                    Label(String(format:"%.0f s",record?.seconds ?? 0),systemImage:"clock")
                    if let r=record,r.timingCount>0{Label(String(format:"Mean timing %+.0f ms",r.timingSum/Double(r.timingCount)),systemImage:"waveform")}
                }.font(.system(size:11,weight:.semibold)).frame(maxWidth:.infinity,alignment:.leading)
                HStack(spacing:8){
                    Image(systemName:"trophy.fill").font(.title2)
                    VStack(alignment:.leading,spacing:2){
                        Text("BEST").font(.caption.bold()).foregroundStyle(muted)
                        RollingNumber(value:best,size:24,grouped:true,animateEntry:true)
                    }
                }.padding(10).background(.white.opacity(0.045),in:RoundedRectangle(cornerRadius:9))
                .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(.white.opacity(0.17),lineWidth:1))
            }
            VStack(spacing:11){
                FailureRippleButton("Continue",color:.black,action:{if !leaving{leaving=true;continueGame()}}){
                    VStack(spacing:4){
                        Label("CONTINUE",systemImage:"play.fill").font(.system(size:21,weight:.heavy))
                        Text("2s shield · Score resets to 0").font(.caption.bold()).foregroundStyle(.black.opacity(0.66))
                    }.frame(maxWidth:.infinity).padding(.vertical,15).foregroundStyle(.black).background(Color(red:0.93,green:0.94,blue:0.97),in:RoundedRectangle(cornerRadius:8))
                }
                FailureRippleButton("Retry",color:.white,action:{if !leaving{leaving=true;retry()}}){
                    Label("RETRY",systemImage:"arrow.clockwise").font(.system(size:18,weight:.heavy)).frame(maxWidth:.infinity).padding(.vertical,13).overlay(RoundedRectangle(cornerRadius:8).strokeBorder(.white.opacity(0.38),lineWidth:1))
                }
                FailureRippleButton("Quit",color:.white,action:{if !leaving{leaving=true;quit()}}){Text("QUIT").font(.system(size:15,weight:.heavy)).tracking(1).foregroundStyle(muted).frame(maxWidth:.infinity).padding(.vertical,5)}
            }
        }.padding(17).foregroundStyle(.white).background(Color(red:0.065,green:0.065,blue:0.09).opacity(0.94),in:RoundedRectangle(cornerRadius:13))
        .overlay{RoundedRectangle(cornerRadius:13).strokeBorder(.white.opacity(0.38),lineWidth:1).allowsHitTesting(false)}
        .offset(y:appeared || reduced ? 0:-38)
        .opacity(appeared || reduced ? 1:0)
        .onAppear{if reduced{appeared=true}else{withAnimation(.easeOut(duration:0.28)){appeared=true}}}
    }
    var line:some View{Rectangle().fill(.white.opacity(0.12)).frame(width:1,height:40)}
    func metric(_ name:String,_ value:Int,_ color:Color)->some View{
        VStack(spacing:4){RollingNumber(value:value,size:22,animateEntry:true);Text(name).font(.system(size:9,weight:.heavy)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.75)}.frame(maxWidth:.infinity)
    }
}

extension ThemeStyle {
    static func card(_ theme:String)->Color {
        switch theme {
        case "Glass":return Color(red:0.105,green:0.12,blue:0.16)
        case "Neon":return Color(red:0.065,green:0.10,blue:0.12)
        case "Minimal":return Color(white:0.17)
        default:return Color(red:0.09,green:0.105,blue:0.13)
        }
    }
    // Selecting a song never changes its base hue.
    static func selectedCard(_ theme:String)->Color{card(theme)}
}
struct ReferenceCard:ViewModifier {
    @AppStorage("MT.theme") private var theme="Classic"
    var radius:CGFloat=13
    func body(content:Content)->some View {
        content.background(ThemeStyle.card(theme),in:RoundedRectangle(cornerRadius:radius))
            .overlay{RoundedRectangle(cornerRadius:radius).strokeBorder(.white.opacity(0.10),lineWidth:1).allowsHitTesting(false)}
    }
}
extension View {
    func referenceCard(_ radius:CGFloat=13)->some View {modifier(ReferenceCard(radius:radius))}
}

// A short wave on selection; individual characters retain their baseline widths.
struct WavySongTitle:View {
    let title:String
    let selected:Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var began:Date?
    private let font=UIFont.systemFont(ofSize:14,weight:.semibold)
    private func measure(_ text:String)->CGFloat{ceil((text as NSString).size(withAttributes:[.font:font]).width)}
    private func display(_ width:CGFloat)->[String]{
        let parts=title.map{String($0)}
        if parts.reduce(CGFloat(0),{$0+measure($1)})<=width{return parts}
        var result:[String]=[];var used=measure("…")
        for part in parts {let w=measure(part);if used+w>width{break};result.append(part);used+=w}
        return result+["…"]
    }
    var body:some View {
        GeometryReader{geo in
            TimelineView(.animation(minimumInterval:1.0/60,paused:reduced || began==nil)){timeline in
                let age=began.map{timeline.date.timeIntervalSince($0)} ?? 10
                HStack(spacing:0){
                    ForEach(Array(display(geo.size.width).enumerated()),id:\.offset){entry in
                        let phase=age-Double(entry.offset)*0.035
                        let bob=(!reduced && phase>0 && phase<0.65) ? -4*pow(sin(phase/0.65*Double.pi),2):0
                        Text(entry.element).font(.system(size:14,weight:.semibold)).fixedSize()
                            .frame(width:measure(entry.element),height:20)
                            .offset(y:CGFloat(bob))
                    }
                }.frame(width:geo.size.width,height:20,alignment:.leading)
            }
        }.frame(height:20).frame(maxWidth:.infinity,alignment:.leading)
        .accessibilityElement(children:.ignore).accessibilityLabel(Text(title))
        .onChange(of:selected){v in
            if v && !reduced {
                let start=Date();began=start
                DispatchQueue.main.asyncAfter(deadline:.now()+1.8){if began==start{began=nil}}
            }else{began=nil}
        }
    }
}

struct HeadlineWipe:View {
    let title:String
    @Environment(\.accessibilityReduceMotion) private var reduced
    private let font=UIFont.systemFont(ofSize:20,weight:.bold)
    private func lines(_ width:CGFloat)->[String] {
        let fit:(String)->Bool={($0 as NSString).size(withAttributes:[.font:font]).width<=max(1,width)}
        let words=title.split(separator:" ").map(String.init)
        var lines:[String]=[];var current=""
        for word in words{
            let next=current.isEmpty ? word:current+" "+word
            if fit(next){current=next}
            else if current.isEmpty{current=word}
            else{lines.append(current);current=word}
        }
        if !current.isEmpty{lines.append(current)}
        if lines.isEmpty{return [""]}
        if lines.count>2{lines=Array(lines.prefix(2));lines[1]+="…"}
        return lines.map{line in
            if fit(line){return line}
            var result=line
            while !result.isEmpty && !fit(result+"…"){result.removeLast()}
            return result+"…"
        }
    }
    var body:some View{
        GeometryReader{geo in
            VStack(alignment:.leading,spacing:2){
                ForEach(Array(lines(geo.size.width).enumerated()),id:\.offset){item in
                    WipeLine(text:item.element,delay:Double(item.offset)*0.12,reduced:reduced)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }.frame(height:50)
        .accessibilityElement(children:.ignore).accessibilityLabel(Text(title))
    }
}
private struct WipeLine:View {
    let text:String
    let delay:Double
    let reduced:Bool
    @State private var reveal:CGFloat=0
    var body:some View{
        Text(text).font(.system(size:20,weight:.bold)).lineLimit(1).fixedSize(horizontal:true,vertical:false)
            .mask(alignment:.leading){GeometryReader{geo in Rectangle().frame(width:geo.size.width*(reduced ? 1:reveal))}}
            .onAppear{if reduced{reveal=1}else{withAnimation(.easeOut(duration:0.38).delay(delay)){reveal=1}}}
    }
}

// These native controls own their activation. No simultaneous SwiftUI
// drag recognizer competes with the button, and the ripple never hit-tests.
private final class NativeRippleControl:UIButton {
    var pressed:((CGPoint)->Void)?
    var highlightChanged:((Bool)->Void)?
    var rippleColor:UIColor = .white
    var rippleRadius:CGFloat=8
    var reducedMotion=false
    private var lastPulse:CFTimeInterval = -100
    override var isHighlighted:Bool {
        didSet {
            if oldValue != isHighlighted {highlightChanged?(isHighlighted)}
        }
    }
    override func layoutSubviews(){
        super.layoutSubviews()
        layer.cornerRadius=rippleRadius
        layer.masksToBounds=true
    }
    func playRipple(at point:CGPoint){
        guard bounds.width>0,bounds.height>0 else{return}
        lastPulse=CACurrentMediaTime()
        let ripple=CAShapeLayer()
        let distance=max(hypot(point.x,point.y),hypot(bounds.width-point.x,point.y),
                         hypot(point.x,bounds.height-point.y),hypot(bounds.width-point.x,bounds.height-point.y))
        let diameter=max(2,distance*2)
        ripple.bounds=reducedMotion ? bounds:CGRect(x:0,y:0,width:diameter,height:diameter)
        ripple.position=reducedMotion ? CGPoint(x:bounds.midX,y:bounds.midY):point
        ripple.path=reducedMotion ? UIBezierPath(roundedRect:ripple.bounds,cornerRadius:rippleRadius).cgPath:UIBezierPath(ovalIn:ripple.bounds).cgPath
        ripple.fillColor=rippleColor.cgColor
        ripple.opacity=0
        layer.addSublayer(ripple)
        let fade=CABasicAnimation(keyPath:"opacity")
        fade.fromValue=0.46;fade.toValue=0.0
        fade.duration=0.48
        var animations:[CAAnimation]=[fade]
        if !reducedMotion{
            let expand=CABasicAnimation(keyPath:"transform.scale")
            expand.fromValue=0.035;expand.toValue=1.0;expand.duration=0.48
            animations.append(expand)
        }
        let group=CAAnimationGroup()
        group.animations=animations;group.duration=0.48
        group.timingFunction=CAMediaTimingFunction(name:.easeOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock{[weak ripple] in ripple?.removeFromSuperlayer()}
        ripple.add(group,forKey:"touchRipple")
        CATransaction.commit()
    }
    func ensureReleaseRipple(){
        if CACurrentMediaTime()-lastPulse>0.15{
            playRipple(at:CGPoint(x:bounds.midX,y:bounds.midY))
        }
    }
    override func beginTracking(_ touch:UITouch,with event:UIEvent?)->Bool {
        let point=touch.location(in:self)
        playRipple(at:point);pressed?(point)
        return super.beginTracking(touch,with:event)
    }
}
private struct NativeRippleTarget:UIViewRepresentable {
    let label:String
    let press:(CGPoint)->Void
    let highlight:(Bool)->Void
    var enabled=true
    var color:Color = .white
    var radius:CGFloat=8
    var reduced=false
    let action:()->Void
    func makeCoordinator()->Coordinator{Coordinator(action)}
    func makeUIView(context:Context)->NativeRippleControl {
        let v=NativeRippleControl(frame:.zero)
        v.backgroundColor = .clear
        v.isAccessibilityElement=true
        v.accessibilityLabel=label
        v.accessibilityTraits = .button
        v.addTarget(context.coordinator,action:#selector(Coordinator.activate(_:)),for:.touchUpInside)
        v.addTarget(context.coordinator,action:#selector(Coordinator.activate(_:)),for:.primaryActionTriggered)
        updateUIView(v,context:context)
        return v
    }
    func updateUIView(_ uiView:NativeRippleControl,context:Context){
        uiView.isEnabled=enabled;uiView.accessibilityLabel=label;uiView.pressed=press
        uiView.highlightChanged=highlight;uiView.rippleColor=UIColor(color)
        uiView.rippleRadius=radius;uiView.reducedMotion=reduced
        context.coordinator.action=action
    }
    final class Coordinator:NSObject {
        var action:()->Void
        private var lastActivation:CFTimeInterval = -100
        init(_ action:@escaping()->Void){self.action=action}
        @objc func activate(_ sender:NativeRippleControl){
            let now=CACurrentMediaTime()
            guard now-lastActivation>0.12 else{return}
            lastActivation=now
            sender.ensureReleaseRipple()
            action()
        }
    }
}
struct FailureRippleButton<Label:View>:View {
    let label:String
    let radius:CGFloat
    let color:Color
    let action:()->Void
    let content:()->Label
    @State private var highlighted=false
    @State private var activating=false
    @Environment(\.accessibilityReduceMotion) private var reduced
    init(_ label:String,radius:CGFloat=8,color:Color,action:@escaping()->Void,@ViewBuilder content:@escaping()->Label){
        self.label=label;self.radius=radius;self.color=color;self.action=action;self.content=content
    }
    var body:some View{
        content()
            .scaleEffect((highlighted || activating) && !reduced ? 0.96:1)
            .animation(.easeOut(duration:0.13),value:highlighted || activating)
            .overlay{
                RoundedRectangle(cornerRadius:radius)
                    .fill(color.opacity(highlighted || activating ? 0.18:0))
                    .allowsHitTesting(false)
            }
            .accessibilityHidden(true).allowsHitTesting(false)
            .overlay{
                NativeRippleTarget(label:label,press:{_ in},highlight:{value in highlighted=value},
                    enabled:!activating,color:color,radius:radius,reduced:reduced,action:{
                        guard !activating else{return}
                        activating=true
                        // Give the touch ripple time to be visible before dismissal.
                        DispatchQueue.main.asyncAfter(deadline:.now()+(reduced ? 0.12:0.30)){
                            action();activating=false
                        }
                    })
            }
    }
}

struct RecordConfetti:View {
    @State private var began:Date?
    private let colors:[Color]=[.yellow,.white,.mint,.cyan,.pink,.orange,.purple]
    var body:some View {
        TimelineView(.animation(minimumInterval:1.0/60,paused:began==nil)){timeline in
            Canvas{ctx,size in
                guard let start=began else{return}
                let t=timeline.date.timeIntervalSince(start)
                guard t>=0 && t<1.6 else{return}
                let origin=CGPoint(x:size.width/2,y:size.height/2)
                for i in 0..<38 {
                    let angle=Double(i)*2.399963
                    let velocity=70+Double((i*37)%120)
                    let x=origin.x+CGFloat(cos(angle)*velocity*t)
                    let vertical:Double=sin(angle)*velocity*t
                    let gravity:Double=115.0*t*t
                    let lift:Double=65.0*t
                    let y:CGFloat=origin.y+CGFloat(vertical-lift+gravity)
                    var part=ctx
                    part.translateBy(x:x,y:y)
                    part.rotate(by:.radians(angle+t*Double(i%7-3)*2))
                    part.opacity=max(0,min(1,(1.6-t)/0.5))
                    let rect=CGRect(x:-2.2,y:-4,width:4.4,height:8)
                    if i%4==0{part.fill(Path(ellipseIn:rect),with:.color(colors[i%colors.count]))}
                    else{part.fill(Path(rect),with:.color(colors[i%colors.count]))}
                }
            }
        }.frame(width:300,height:180).onAppear{
            began=Date()
            DispatchQueue.main.asyncAfter(deadline:.now()+1.65){began=nil}
        }
    }
}


struct GameScoreReveal:View {
    let score:Int
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var reveal:CGFloat=0
    var body:some View {
        Group {
            if GamePreferences.rollingScore {RollingNumber(value:score,size:55)}
            else{Text(String(score)).font(.system(size:55,weight:.heavy,design:.rounded)).monospacedDigit()}
        }
        .mask(alignment:.leading){GeometryReader{geo in Rectangle().frame(width:geo.size.width*(reduced || !GamePreferences.rollingScore ? 1:reveal))}}
        .onAppear{if reduced || !GamePreferences.rollingScore{reveal=1}else{withAnimation(.easeOut(duration:0.38)){reveal=1}}}
        .accessibilityElement(children:.ignore).accessibilityLabel(Text(String(score)))
    }
}
struct StartRippleButton<Label:View>:View {
    let label:String
    let radius:CGFloat
    let enabled:Bool
    let accent:Color
    let onLight:Bool
    let action:()->Void
    @ViewBuilder let content:()->Label
    @State private var highlighted=false
    @State private var running=false
    @State private var outline=false
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body:some View {
        content()
            .scaleEffect((highlighted || running) && !reduced ? 0.96:1)
            .animation(.easeOut(duration:0.13),value:highlighted || running)
            .accessibilityHidden(true).allowsHitTesting(false)
            .overlay {
                RoundedRectangle(cornerRadius:radius).fill((onLight ? Color.black:accent).opacity(highlighted || running ? 0.16:0))
                    .allowsHitTesting(false)
            }
            .overlay {
                if outline && !reduced {
                    RoundedRectangle(cornerRadius:radius+3).strokeBorder(accent.opacity(0.85),lineWidth:1.6)
                        .padding(-3).transition(.opacity).allowsHitTesting(false)
                }
            }
            .overlay {
                NativeRippleTarget(label:label,press:{_ in
                    withAnimation(.easeOut(duration:0.13)){outline=true}
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.48){withAnimation(.easeOut(duration:0.12)){outline=false}}
                },highlight:{value in highlighted=value},enabled:enabled && !running,
                   color:onLight ? .black:accent,radius:radius,reduced:reduced,action:{
                    guard enabled,!running else{return}
                    running=true
                    DispatchQueue.main.asyncAfter(deadline:.now()+(reduced ? 0.10:0.24)){action();running=false}
                })
            }
    }
}
