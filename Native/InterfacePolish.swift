import SwiftUI
import UIKit
import QuartzCore
import UIKit.UIGestureRecognizerSubclass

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
            if crown {CrownMark().stroke(earned ? ThemeStyle.medal:Color.white.opacity(0.85),style:StrokeStyle(lineWidth:max(1.3,size*0.075),lineCap:.square,lineJoin:.miter,miterLimit:8))}
            else{Image(systemName:"star.fill").resizable().scaledToFit().foregroundStyle(earned ? ThemeStyle.medal:Color.white.opacity(0.85))}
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
                        let t=max(0,min(1,timeline.date.timeIntervalSince(wave.time)/RippleSpec.duration))
                        if t<1{
                            let a=RippleSpec.strength*pow(1-t,1.1)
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
enum RippleSpec {
    static let duration=0.48
    static let strength=0.44
}
private enum RipplePainter {
    static func play(on parent:CALayer,bounds:CGRect,at location:CGPoint,color:UIColor,radius:CGFloat,reduced:Bool){
        guard bounds.width>0,bounds.height>0 else{return}
        parent.cornerRadius=radius
        parent.masksToBounds=true
        let point=CGPoint(x:min(bounds.maxX,max(bounds.minX,location.x)),y:min(bounds.maxY,max(bounds.minY,location.y)))
        let distance=max(hypot(point.x,point.y),hypot(bounds.width-point.x,point.y),
                         hypot(point.x,bounds.height-point.y),hypot(bounds.width-point.x,bounds.height-point.y))
        let diameter=max(2,distance*2)
        let ripple=CALayer()
        ripple.bounds=reduced ? bounds:CGRect(x:0,y:0,width:diameter,height:diameter)
        ripple.position=reduced ? CGPoint(x:bounds.midX,y:bounds.midY):point
        ripple.cornerRadius=reduced ? radius:diameter/2
        ripple.backgroundColor=color.cgColor
        ripple.opacity=0
        ripple.name="MT.ripple"
        let old=(parent.sublayers ?? []).filter{$0.name=="MT.ripple"}
        if old.count>=6{old.prefix(old.count-5).forEach{$0.removeFromSuperlayer()}}
        parent.addSublayer(ripple)
        let fade=CABasicAnimation(keyPath:"opacity")
        fade.fromValue=RippleSpec.strength;fade.toValue=0.0;fade.duration=RippleSpec.duration
        var animations:[CAAnimation]=[fade]
        if !reduced{
            let expand=CABasicAnimation(keyPath:"transform.scale")
            expand.fromValue=0.04;expand.toValue=1.0;expand.duration=RippleSpec.duration
            animations.append(expand)
        }
        let group=CAAnimationGroup()
        group.animations=animations;group.duration=RippleSpec.duration
        group.timingFunction=CAMediaTimingFunction(name:.easeOut)
        ripple.add(group,forKey:"touchRipple")
        DispatchQueue.main.asyncAfter(deadline:.now()+RippleSpec.duration+0.04){[weak ripple] in ripple?.removeFromSuperlayer()}
    }
}

// One passive recognizer per window. It never recognizes a competing
// gesture, delays touches, cancels touches, or activates a button.
private final class RippleTouchObserver:UIGestureRecognizer {
    let probes=NSHashTable<RippleProbeView>.weakObjects()
    override func canPrevent(_ preventedGestureRecognizer:UIGestureRecognizer)->Bool{false}
    override func canBePrevented(by preventingGestureRecognizer:UIGestureRecognizer)->Bool{false}
    override func touchesBegan(_ touches:Set<UITouch>,with event:UIEvent){
        guard let window=view as? UIWindow else{state = .failed;return}
        for touch in touches{
            let point=touch.location(in:window)
            for probe in probes.allObjects where probe.contains(windowPoint:point,in:window){
                probe.pulse(at:probe.convert(point,from:window))
            }
        }
        state = .failed
    }
    override func touchesCancelled(_ touches:Set<UITouch>,with event:UIEvent){state = .failed}
    override func touchesEnded(_ touches:Set<UITouch>,with event:UIEvent){state = .failed}
}

private final class RippleProbeView:UIView {
    weak var observer:RippleTouchObserver?
    var rippleColor:UIColor = .white
    var radius:CGFloat=12
    var reduced=false
    var enabled=true
    var wasPressed=false
    var lastPulse:CFTimeInterval = -100
    override func didMoveToWindow(){
        super.didMoveToWindow()
        observer?.probes.remove(self);observer=nil
        guard let window=window else{return}
        let existing=window.gestureRecognizers?.compactMap{$0 as? RippleTouchObserver}.first
        let tracker=existing ?? RippleTouchObserver(target:nil,action:nil)
        if existing==nil{
            tracker.cancelsTouchesInView=false
            tracker.delaysTouchesBegan=false
            tracker.delaysTouchesEnded=false
            window.addGestureRecognizer(tracker)
        }
        tracker.probes.add(self);observer=tracker
    }
    func contains(windowPoint:CGPoint,in window:UIWindow)->Bool{
        guard enabled,self.window===window,bounds.contains(convert(windowPoint,from:window)) else{return false}
        var current:UIView?=self
        while let item=current {
            if item.isHidden || item.alpha<0.01{return false}
            if item.clipsToBounds && !item.bounds.contains(item.convert(windowPoint,from:window)){return false}
            current=item.superview
        }
        return true
    }
    func pulse(at point:CGPoint){
        guard enabled else{return}
        lastPulse=CACurrentMediaTime()
        RipplePainter.play(on:layer,bounds:bounds,at:point,color:rippleColor,radius:radius,reduced:reduced)
    }
}
private struct RippleProbe:UIViewRepresentable {
    let color:Color
    let radius:CGFloat
    let reduced:Bool
    let enabled:Bool
    let pressed:Bool
    func makeUIView(context:Context)->RippleProbeView{
        let v=RippleProbeView(frame:.zero)
        v.backgroundColor = .clear
        v.isUserInteractionEnabled=false
        v.isAccessibilityElement=false
        return v
    }
    func updateUIView(_ uiView:RippleProbeView,context:Context){
        uiView.rippleColor=UIColor(color);uiView.radius=radius;uiView.reduced=reduced;uiView.enabled=enabled
        if pressed && !uiView.wasPressed && CACurrentMediaTime()-uiView.lastPulse>0.15{
            // Keyboard/VoiceOver has no physical touch coordinate.
            uiView.pulse(at:CGPoint(x:uiView.bounds.midX,y:uiView.bounds.midY))
        }
        uiView.wasPressed=pressed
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
    @Environment(\.isEnabled) var enabled
    var body:some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduced ? 0.96:1)
            .animation(.easeOut(duration:0.12),value:configuration.isPressed)
            .contentShape(Rectangle())
            .overlay {
                ZStack{
                    RoundedRectangle(cornerRadius:radius).fill(color.opacity(configuration.isPressed ? 0.17:0))
                    RippleProbe(color:color,radius:radius,reduced:reduced,enabled:enabled,pressed:configuration.isPressed)
                }.clipShape(RoundedRectangle(cornerRadius:radius))
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
    }
}
struct SelectedSongOutline:View {
    let theme:String
    @Environment(\.accessibilityReduceMotion) var reduced
    @State private var entered=false
    var body:some View{
        TimelineView(.animation(minimumInterval:1.0/30,paused:reduced)){timeline in
            let angle=reduced ? 0:timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:7)/7*360
            RoundedRectangle(cornerRadius:21).stroke(AngularGradient(colors:ThemeStyle.ring(theme),center:.center,angle:.degrees(angle)),lineWidth:1.8).padding(-4)
        }
        .scaleEffect(reduced || entered ? 1:0.94)
        .opacity(reduced || entered ? 1:0)
        .onAppear{
            if reduced{entered=true}
            else{withAnimation(.easeOut(duration:0.22)){entered=true}}
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
    private var muted:Color{ThemeStyle.muted}
    var body:some View{
        VStack(spacing:9){
            HStack(alignment:.center,spacing:11){
                if let track=track{SongArtwork(track:track,size:60)}
                else{RoundedRectangle(cornerRadius:9).fill(accent.opacity(0.16)).frame(width:60,height:60).overlay{Image(systemName:"music.note").font(.largeTitle)}}
                VStack(alignment:.leading,spacing:5){
                    Text(title).font(.system(size:17,weight:.bold)).lineLimit(2).fixedSize(horizontal:false,vertical:true)
                    Text(mode.uppercased()).font(.system(size:12,weight:.heavy)).tracking(1).padding(.horizontal,11).padding(.vertical,6).background(accent.opacity(0.27),in:RoundedRectangle(cornerRadius:6))
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            VStack(spacing:1){
                Text("SCORE").font(.system(size:13,weight:.heavy)).tracking(1).foregroundStyle(muted)
                RollingNumber(value:score,size:44,grouped:true,animateEntry:true)
                    .overlay{if newRecord && !reduced{RecordConfetti().allowsHitTesting(false).accessibilityHidden(true)}}
                if newRecord{Text("NEW BEST").font(.caption.bold()).tracking(1).foregroundStyle(ThemeStyle.medal)}
                Text(String(format:"%.1f%% ACCURACY",record?.accuracy ?? 0)).font(.system(size:14,weight:.bold)).foregroundStyle(muted)
            }
            HStack(spacing:9){ForEach(0..<6){i in MedalMark(crown:i>=3,earned:i<3 ? i<(record?.stars ?? 0):i-3<(record?.crowns ?? 0),size:20)}}
            Divider()
            HStack(spacing:0){
                metric("PERFECT",record?.perfect ?? 0,ThemeStyle.perfect);line
                metric("GREAT",record?.great ?? 0,ThemeStyle.great);line
                metric("COOL",record?.cool ?? 0,ThemeStyle.cool);line
                metric("MAX COMBO",record?.maxCombo ?? 0,.white)
            }
            HStack(spacing:0){
                metric("MISS",record?.totalMisses ?? 0,ThemeStyle.miss);line
                metric("SHIELD SKIPS",record?.skipped ?? 0,ThemeStyle.warning)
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
            VStack(spacing:7){
                FailureRippleButton("Continue",color:.black,action:{if !leaving{leaving=true;continueGame()}}){
                    VStack(spacing:4){
                        Label("CONTINUE",systemImage:"play.fill").font(.system(size:18,weight:.heavy))
                        Text("2s shield · Score resets to 0").font(.caption.bold()).foregroundStyle(.black.opacity(0.66))
                    }.frame(maxWidth:.infinity).padding(.vertical,10).foregroundStyle(.black).background(ThemeStyle.current.accent,in:RoundedRectangle(cornerRadius:8))
                }
                FailureRippleButton("Retry",color:accent,action:{if !leaving{leaving=true;retry()}}){
                    Label("RETRY",systemImage:"arrow.clockwise").font(.system(size:18,weight:.heavy)).frame(maxWidth:.infinity).padding(.vertical,9).overlay(RoundedRectangle(cornerRadius:8).strokeBorder(.white.opacity(0.38),lineWidth:1))
                }
                FailureRippleButton("Quit",color:accent,action:{if !leaving{leaving=true;quit()}}){Text("QUIT").font(.system(size:15,weight:.heavy)).tracking(1).foregroundStyle(muted).frame(maxWidth:.infinity).padding(.vertical,5)}
            }
        }.padding(13).foregroundStyle(.white).background(ThemeStyle.current.screen.opacity(0.96),in:RoundedRectangle(cornerRadius:13))
        .overlay{RoundedRectangle(cornerRadius:13).strokeBorder(.white.opacity(0.38),lineWidth:1).allowsHitTesting(false)}
        .offset(y:appeared || reduced ? 0:-38)
        .opacity(appeared || reduced ? 1:0)
        .onAppear{if reduced{appeared=true}else{withAnimation(.easeOut(duration:0.28)){appeared=true}}}
    }
    var line:some View{Rectangle().fill(.white.opacity(0.12)).frame(width:1,height:31)}
    func metric(_ name:String,_ value:Int,_ color:Color)->some View{
        VStack(spacing:4){RollingNumber(value:value,size:18,animateEntry:true);Text(name).font(.system(size:9,weight:.heavy)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.75)}.frame(maxWidth:.infinity)
    }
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
        RipplePainter.play(on:layer,bounds:bounds,at:point,color:rippleColor,radius:rippleRadius,reduced:reducedMotion)
    }
    func ensureReleaseRipple(){
        if CACurrentMediaTime()-lastPulse>0.65{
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


struct PausePanel:View{
    let track:SavedTrack?
    let title:String
    let score:Int
    let mode:String
    let progress:Double
    let resume:()->Void
    let restart:()->Void
    let quit:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var entered=false
    @State private var leaving=false
    var body:some View{
        let palette=ThemeStyle.current
        VStack(alignment:.leading,spacing:17){
            HStack(spacing:13){
                if let track=track{SongArtwork(track:track,size:60)}
                VStack(alignment:.leading,spacing:5){
                    Text("PAUSED").font(.system(size:12,weight:.heavy)).tracking(2).foregroundStyle(palette.accent)
                    Text(title).font(.title3.bold()).lineLimit(2)
                    Text(mode.uppercased()).font(.caption2.bold()).foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
                Image(systemName:"pause.fill").font(.title2.bold()).foregroundStyle(palette.accent)
            }
            Divider()
            HStack{
                VStack(alignment:.leading,spacing:2){
                    Text("SCORE").font(.caption.bold()).foregroundStyle(.secondary)
                    RollingNumber(value:score,size:34,grouped:true)
                }
                Spacer()
                Text("\(Int(progress*100))%").font(.headline.monospacedDigit()).foregroundStyle(palette.accent)
            }
            GeometryReader{geo in
                Capsule().fill(.white.opacity(0.12)).overlay(alignment:.leading){
                    Capsule().fill(LinearGradient(colors:[palette.accent,palette.accentDeep],startPoint:.leading,endPoint:.trailing)).frame(width:geo.size.width*CGFloat(progress))
                }
            }.frame(height:5)
            FailureRippleButton("Resume",color:.black,action:{if !leaving{leaving=true;resume()}}){
                Label("RESUME",systemImage:"play.fill").font(.system(size:20,weight:.heavy)).frame(maxWidth:.infinity).padding(.vertical,15)
                    .foregroundStyle(.black).background(palette.accent,in:RoundedRectangle(cornerRadius:8))
            }
            FailureRippleButton("Restart",color:palette.accent,action:{if !leaving{leaving=true;restart()}}){
                Label("RESTART",systemImage:"arrow.clockwise").font(.system(size:17,weight:.heavy)).frame(maxWidth:.infinity).padding(.vertical,13)
                    .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(ThemeStyle.border,lineWidth:1))
            }
            FailureRippleButton("Quit",color:palette.accent,action:{if !leaving{leaving=true;quit()}}){
                Text("QUIT").font(.system(size:15,weight:.heavy)).tracking(1).foregroundStyle(ThemeStyle.muted).frame(maxWidth:.infinity).padding(.vertical,8)
            }
        }.padding(20).foregroundStyle(.white).background(palette.screen,in:RoundedRectangle(cornerRadius:14))
        .overlay{RoundedRectangle(cornerRadius:14).strokeBorder(ThemeStyle.border,lineWidth:1).allowsHitTesting(false)}
        .offset(y:entered || reduced ? 0:-22).opacity(entered || reduced ? 1:0)
        .onAppear{if reduced{entered=true}else{withAnimation(.easeOut(duration:0.22)){entered=true}}}
    }
}
struct ResumeCountdown:View{
    let remaining:Double
    var body:some View{
        let accent=ThemeStyle.current.accent
        VStack(spacing:18){
            ZStack{
                Circle().stroke(.white.opacity(0.16),lineWidth:6)
                Circle().trim(from:0,to:CGFloat(max(0,min(1,remaining/2))))
                    .stroke(accent,style:StrokeStyle(lineWidth:6,lineCap:.round))
                    .rotationEffect(.degrees(-90))
                Text(String(max(1,Int(ceil(remaining))))).font(.system(size:64,weight:.heavy,design:.rounded)).monospacedDigit()
            }.frame(width:126,height:126)
            Text("GET READY").font(.system(size:13,weight:.heavy)).tracking(2).foregroundStyle(accent)
        }.foregroundStyle(.white).accessibilityElement(children:.ignore).accessibilityLabel("Resuming in \(max(1,Int(ceil(remaining)))) seconds")
    }
}


struct LyricTicker {
    let glyphs:[String]
    let starts:[Double]
    let widths:[Double]
    let length:Double
    static let fontSize:CGFloat=17
    init?(_ lyrics:String){
        let cleaned=lyrics.split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")
        guard !cleaned.isEmpty else{return nil}
        let chars=Array((String(cleaned.prefix(6000))+" · ").map{String($0)})
        let font=UIFont.systemFont(ofSize:Self.fontSize,weight:.semibold)
        var cached:[String:Double]=[:],positions:[Double]=[],sizes:[Double]=[]
        var length=0.0
        for char in chars{
            let width=cached[char] ?? max(2,Double((char as NSString).size(withAttributes:[.font:font]).width)+0.65)
            cached[char]=width;positions.append(length);sizes.append(width);length+=width
        }
        guard length>0 else{return nil}
        glyphs=chars;starts=positions;widths=sizes;self.length=length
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
struct StageTransitionPanel:View{
    let lap:Int
    let rate:Double
    let remaining:Double
    var body:some View{
        let accent=ThemeStyle.current.accent
        let progress=max(0,min(1,1-remaining/3))
        VStack(spacing:15){
            if lap==1{MedalMark(crown:true,earned:true,size:40)}
            else{Image(systemName:"infinity").font(.system(size:39,weight:.heavy)).foregroundStyle(accent)}
            Text(lap==1 ? "CROWN MODE":"ENDLESS MODE")
                .font(.system(size:20,weight:.heavy)).tracking(3).foregroundStyle(accent)
            Text(String(format:"×%.2f",rate)).font(.system(size:72,weight:.heavy,design:.rounded)).monospacedDigit()
                .shadow(color:accent.opacity(0.65),radius:12)
            ZStack{
                Circle().stroke(.white.opacity(0.16),lineWidth:6)
                Circle().trim(from:0,to:CGFloat(progress))
                    .stroke(LinearGradient(colors:[accent,ThemeStyle.current.accentDeep,accent],startPoint:.topLeading,endPoint:.bottomTrailing),style:StrokeStyle(lineWidth:6,lineCap:.round)).rotationEffect(.degrees(-90))
                Text("\(max(1,Int(ceil(remaining))))").font(.system(size:36,weight:.heavy,design:.rounded)).monospacedDigit()
            }.frame(width:84,height:84)
            Text("GET READY").font(.caption.bold()).tracking(2).foregroundStyle(ThemeStyle.muted)
        }.foregroundStyle(.white).accessibilityElement(children:.combine)
    }
}



struct LyricTimeline {
    let lines:[TimedLyricLine]
    private let tickers:[LyricTicker?]
    private let kineticRows:[[KineticPhrase.Row]]
    private let wordSchedules:[[TimedLyricWord]]
    let isTimed:Bool
    init?(_ text:String){
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return nil}
        lines=TimedLyrics.parse(text)
        isTimed=TimedLyrics.hasWords(lines)
        tickers=lines.map{LyricTicker($0.text)}
        kineticRows=lines.map{KineticPhrase.rows($0.text)}
        let parsed=lines
        wordSchedules=parsed.indices.map{LyricWords.schedule(parsed[$0],end:TimedLyrics.displayEnd($0,in:parsed))}
    }
    struct WordFrame {
        let line:Int
        let words:[TimedLyricWord]
        let previous:[TimedLyricWord]
        let current:Int
        let time:Double
        let rate:Double
        let transition:Double
        let visibility:Double
        let reduced:Bool
    }
    func wordFrame(at time:Double,rate:Double,reduced:Bool)->WordFrame?{
        guard isTimed,let line=TimedLyrics.visibleIndex(at:time,in:lines) else{return nil}
        let words=wordSchedules[line]
        guard let index=LyricWords.index(at:time,in:words) else{return nil}
        let old=TimedLyrics.connected(line-1,line,in:lines) ? wordSchedules[line-1]:[]
        let elapsed=max(0,time-lines[line].time)
        let gap=max(0.001,TimedLyrics.displayEnd(line,in:lines)-lines[line].time)
        let transition=reduced ? 1:LyricMotion.eased(elapsed/min(gap,0.34*max(0.01,rate)))
        return WordFrame(line:line,words:words,previous:old,current:index,time:time,rate:rate,transition:transition,visibility:TimedLyrics.visibility(at:time,index:line,in:lines,rate:rate,reduced:reduced),reduced:reduced)
    }
    struct Slot:Identifiable {
        let id:Int
        let text:String
        let ticker:LyricTicker
        let position:Double
        let emphasis:Double
        let active:Bool
        let kinetic:[KineticPhrase.Row]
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
            slots.append(Slot(id:i,text:lines[i].text,ticker:ticker,position:Double(relative)+1-progress,emphasis:emphasis,active:relative==0,kinetic:kineticRows[i]))
        }
        return Display(slots:slots,activeText:lines[current].text,progress:reduced ? 1:frame.progress)
    }
}
struct BackgroundLyrics:View {
    let timeline:LyricTimeline
    let clock:Double
    let rate:Double
    let opacity:Double
    let theme:String
    let style:String
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var ink:Color{
        (theme=="Minimal" || theme=="Adaptive" || theme=="Glass") ? .black:.white
    }
    var body:some View {
        GeometryReader{geo in
            if let display=timeline.display(at:clock,rate:rate,reduced:reduced){
                Group{
                    if style=="Kinetic" && GamePreferences.lyricWords {
                        if let word=timeline.wordFrame(at:clock,rate:rate,reduced:reduced){
                            KineticWordView(frame:word,ink:ink,opacity:opacity)
                                .frame(width:geo.size.width*0.92,height:min(geo.size.height*0.24,180))
                        }
                    }else if style=="Kinetic"{
                        LyricsKinetic(display:display,ink:ink,opacity:opacity,reduced:reduced)
                            .frame(width:geo.size.width*0.92,height:min(geo.size.height*0.28,218))
                    }else if style=="Slide Up"{
                        LyricsSlideUp(display:display,ink:ink,opacity:opacity)
                            .frame(width:geo.size.width*0.92,height:138)
                    }else{
                        LyricsWave(display:display,clock:clock,ink:ink,opacity:opacity,reduced:reduced)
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
    private let rowHeight:CGFloat=46
    var body:some View{
        ZStack{
            ForEach(display.slots){slot in
                Text(slot.text)
                    .font(.system(size:19,weight:.semibold,design:.rounded))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.68)
                    .foregroundStyle(ink)
                    .opacity(opacity*slot.emphasis)
                    .frame(maxWidth:.infinity)
                    .frame(height:rowHeight)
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
                        glyph.draw(Text(char).font(.system(size:LyricTicker.fontSize,weight:.semibold)).foregroundColor(ink.opacity(alpha)),at:.zero)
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
struct KineticPhrase {
    struct Row:Identifiable {
        let id:Int
        let text:String
        let weight:Double
    }
    static func rows(_ text:String)->[Row]{
        let words=text.uppercased().split(whereSeparator:{$0.isWhitespace}).map(String.init)
        guard !words.isEmpty else{return []}
        var groups:[String]=[],current=""
        for word in words{
            // Preserve all words. Long phrases are wrapped into the last
            // block rather than creating an unbounded stack of text.
            if !current.isEmpty && current.count+word.count+1>19 && groups.count<2{
                groups.append(current);current=""
            }
            current += (current.isEmpty ? "":" ")+word
        }
        if !current.isEmpty{groups.append(current)}
        let emphasis=groups.indices.min(by:{groups[$0].count<groups[$1].count}) ?? 0
        return groups.enumerated().map{index,phrase in
            Row(id:index,text:phrase,weight:index==emphasis ? 1:0.72)
        }
    }
}
private struct KineticStack:View {
    let rows:[KineticPhrase.Row]
    let width:CGFloat
    let height:CGFloat
    let ink:Color
    let opacity:Double
    let progress:Double
    let reduced:Bool
    var body:some View {
        VStack(spacing:2){
            ForEach(rows){row in
                let phase=reduced ? 1:LyricMotion.eased(progress,delay:Double(row.id)*0.14)
                let maxSize=min(64.0,Double(height)/Double(max(1,rows.count))*0.88)
                let desired=min(maxSize,Double(width)*1.62/Double(max(4,row.text.count)))
                Text(row.text)
                    .font(.system(size:CGFloat(max(16,desired*row.weight)),weight:.heavy))
                    .fontWidth(.condensed)
                    .tracking(-0.45)
                    .lineLimit(2)
                    .minimumScaleFactor(0.48)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(ink)
                    .opacity(opacity*phase)
                    .scaleEffect(reduced ? 1:0.94+0.06*phase)
                    .offset(x:reduced ? 0:CGFloat(1-phase)*width*0.095*(row.id%2==0 ? 1:-1),y:reduced ? 0:CGFloat(1-phase)*10)
                    .blur(radius:reduced ? 0:CGFloat(1-phase)*1.4)
                    .frame(maxWidth:.infinity)
                    .accessibilityHidden(true)
            }
        }.frame(width:width,height:height)
    }
}
private struct LyricsKinetic:View {
    let display:LyricTimeline.Display
    let ink:Color
    let opacity:Double
    let reduced:Bool
    var body:some View {
        GeometryReader{geo in
            ZStack{
                ForEach(display.slots.filter{$0.active || ($0.position<=0 && $0.position > -1 && display.progress<1 && !reduced)}){slot in
                    let current=slot.active
                    let entrance=current ? display.progress:1
                    let fade=current ? slot.emphasis:slot.emphasis*(1-LyricMotion.eased(display.progress))
                    KineticStack(rows:slot.kinetic,width:geo.size.width,height:geo.size.height,ink:ink,opacity:opacity*fade,progress:entrance,reduced:reduced)
                        .offset(y:current ? 0:-CGFloat(LyricMotion.eased(display.progress))*18)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity).clipped()
        }
    }
}
struct LyricStyleIllustration:View{
    let style:String
    var body:some View{
        ZStack{
            LinearGradient(colors:[Color(red:0.28,green:0.33,blue:0.47),Color(red:0.13,green:0.17,blue:0.25)],startPoint:.topLeading,endPoint:.bottomTrailing)
            if style=="Kinetic"{
                GeometryReader{geo in
                    KineticStack(rows:KineticPhrase.rows("FOLLOW THE LIGHT"),width:geo.size.width*0.9,height:geo.size.height,ink:.white,opacity:0.86,progress:1,reduced:true)
                        .position(x:geo.size.width/2,y:geo.size.height/2)
                }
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



// Preallocated word positions keep the composition from reflowing as words
// arrive. Canvas text is resolution independent, including Cyrillic.
private struct KineticWordView:View {
    let frame:LyricTimeline.WordFrame
    let ink:Color
    let opacity:Double
    private func render(_ original:GraphicsContext,size:CGSize,words:[TimedLyricWord],line:Int,active:Int,exit:Double,old:Bool){
        guard !words.isEmpty else{return}
        let width=Double(size.width),height=Double(size.height)
        let variant=((line%5)+5)%5
        // Chunk very long lines into bounded compositions rather than
        // squeezing a whole verse into a single tiny line.
        let page=max(0,active)/8
        let start=page*8,end=min(words.count,start+8)
        guard start<end else{return}
        let visible=Array(words[start..<end])
        let columns=visible.count<=2 ? 1:2
        let rows=(visible.count+columns-1)/columns
        let cellW=width/Double(columns),cellH=height/Double(max(1,rows))
        var ctx=original
        let fade=old ? 1-exit:1
        ctx.opacity=opacity*frame.visibility*fade
        ctx.translateBy(x:size.width/2,y:size.height/2)
        if old && !frame.reduced{
            ctx.rotate(by:.degrees(Double(variant%2==0 ? -1:1)*exit*13))
            ctx.scaleBy(x:1+CGFloat(exit)*0.12,y:1+CGFloat(exit)*0.12)
            ctx.translateBy(x:0,y:-CGFloat(exit)*22)
        }
        ctx.translateBy(x:-size.width/2,y:-size.height/2)
        // Fine rules and a corner marker are original vector accents,
        // never bright fullscreen flashes or bitmap video textures.
        let accent=ThemeStyle.current.accent
        var rule=Path()
        rule.move(to:CGPoint(x:width*0.12,y:height*0.96))
        rule.addLine(to:CGPoint(x:width*(0.12+0.76*Double(min(visible.count,max(0,active-start+1)))/Double(visible.count)),y:height*0.96))
        ctx.stroke(rule,with:.color(accent.opacity(0.65)),style:StrokeStyle(lineWidth:1.5,lineCap:.round))
        for (i,word) in visible.enumerated(){
            let index=start+i
            guard old || index<=active else{continue}
            let next=index+1<words.count ? words[index+1].time:word.time+0.35
            let duration=max(0.025,min(0.21*max(0.01,frame.rate),(next-word.time)*0.75))
            let phase=old || frame.reduced ? 1:LyricMotion.eased((frame.time-word.time)/duration)
            let row=i/columns,col=i%columns
            let centered=columns==2 && i==visible.count-1 && visible.count%2==1
            let x=centered ? width/2:(Double(col)+0.5)*cellW
            let y=(Double(row)+0.5)*cellH
            let text=word.text.uppercased()
            let available=centered ? width:cellW
            let fontSize=min(68,cellH*0.80,available*1.55/Double(max(3,text.count)))
            let resolved=ctx.resolve(Text(text).font(.system(size:CGFloat(max(11,fontSize)),weight:.heavy)).fontWidth(.condensed).tracking(-0.4).foregroundColor(index==active && !old ? ink:ink.opacity(0.70)))
            let measured=resolved.measure(in:CGSize(width:available,height:cellH))
            var wordCtx=ctx
            wordCtx.translateBy(x:CGFloat(x),y:CGFloat(y))
            wordCtx.opacity*=phase
            let remaining=1-phase
            if !frame.reduced && !old{
                switch (variant+i)%5{
                case 0:
                    wordCtx.translateBy(x:CGFloat(remaining*available*0.27*(i%2==0 ? -1:1)),y:0)
                case 1:
                    wordCtx.rotate(by:.degrees(remaining*24*(i%2==0 ? -1:1)))
                    wordCtx.scaleBy(x:CGFloat(0.72+0.28*phase),y:CGFloat(0.72+0.28*phase))
                case 2:
                    wordCtx.translateBy(x:0,y:CGFloat(remaining*cellH*0.44))
                case 3:
                    wordCtx.scaleBy(x:CGFloat(1+remaining*0.42),y:CGFloat(1+remaining*0.42))
                default:
                    wordCtx.clip(to:Path(CGRect(x:-measured.width/2,y:-measured.height/2-2,width:measured.width*CGFloat(phase),height:measured.height+4)))
                }
            }
            wordCtx.draw(resolved,at:.zero)
        }
    }
    var body:some View {
        Canvas{ctx,size in
            if !frame.previous.isEmpty && frame.transition<1{
                render(ctx,size:size,words:frame.previous,line:frame.line-1,active:frame.previous.count-1,exit:frame.transition,old:true)
            }
            render(ctx,size:size,words:frame.words,line:frame.line,active:frame.current,exit:0,old:false)
        }.clipped().accessibilityHidden(true)
    }
}
