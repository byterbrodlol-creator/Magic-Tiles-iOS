import ImageIO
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
        }.frame(width:size,height:size).accessibilityLabel(crown ? L10n.text("Crown"):L10n.text("Star"))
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

enum SongMenuMotion {
    static let press=Animation.spring(response:0.18,dampingFraction:0.78)
    static let selection=Animation.spring(response:0.34,dampingFraction:0.84)
    static let favorite=Animation.spring(response:0.26,dampingFraction:0.58)
    static let filter=Animation.spring(response:0.32,dampingFraction:0.86)
    static let palette=Animation.easeInOut(duration:0.42)
    static let content=Animation.easeInOut(duration:0.22)
    static let difficulty=Animation.spring(response:0.26,dampingFraction:0.78)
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
    var springRelease=false
    func makeBody(configuration:Configuration)->some View {
        RippleButtonBody(configuration:configuration,radius:radius,color:color ?? ThemeStyle.accent(GamePreferences.theme),springRelease:springRelease)
    }
}
private struct RippleButtonBody:View {
    let configuration:ButtonStyle.Configuration
    let radius:CGFloat
    let color:Color
    let springRelease:Bool
    @Environment(\.accessibilityReduceMotion) var reduced
    @Environment(\.isEnabled) var enabled
    var body:some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduced ? 0.96:1)
            .animation(reduced ? nil:(springRelease ? ProfileMotion.pressAnimation(configuration.isPressed):.easeOut(duration:0.12)),value:configuration.isPressed)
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
// The fill and border are a single matched-geometry element. Only the
// gradient rotates; the label and hit region remain stable.
struct DifficultySelectionHighlight:View {
    let accent:Color
    let colors:[Color]
    var paused=false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    var body:some View {
        RoundedRectangle(cornerRadius:8).fill(accent)
            .overlay {
                TimelineView(.animation(minimumInterval:1.0/30,paused:paused || reduced || phase != .active)){timeline in
                    let angle=reduced ? 0:timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:7)/7*360
                    RoundedRectangle(cornerRadius:8)
                        .strokeBorder(AngularGradient(colors:colors,center:.center,angle:.degrees(angle)),lineWidth:1.8)
                }
            }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
struct SelectedSongOutline:View {
    let theme:String
    var colors:[Color]?=nil
    var radius:CGFloat=21
    var activated=false
    var paused=false
    @Environment(\.accessibilityReduceMotion) var reduced
    @State private var entered=false
    var body:some View{
        TimelineView(.animation(minimumInterval:1.0/30,paused:reduced || paused)){timeline in
            let angle=reduced ? 0:timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:7)/7*360
            RoundedRectangle(cornerRadius:radius).stroke(AngularGradient(colors:colors ?? ThemeStyle.ring(theme),center:.center,angle:.degrees(angle)),lineWidth:activated ? 2.4:1.8).padding(activated && !reduced ? -8:-4)
        }
        .scaleEffect(reduced || entered ? 1:0.94)
        .animation(reduced ? nil:.easeOut(duration:0.18),value:activated)
        .opacity(reduced || entered ? 1:0)
        .onAppear{
            if reduced{entered=true}
            else{withAnimation(.easeOut(duration:0.22)){entered=true}}
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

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
    @StateObject private var motion=MotionLifetime()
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
                        motion.after(reduced ? 0.12:0.30,key:"activation"){
                            action();activating=false
                        }
                    })
            }
            .onDisappear{motion.cancelAll();highlighted=false;activating=false}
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
    @StateObject private var motion=MotionLifetime()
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
                    motion.after(0.48,key:"outline"){withAnimation(.easeOut(duration:0.12)){outline=false}}
                },highlight:{value in highlighted=value},enabled:enabled && !running,
                   color:onLight ? .black:accent,radius:radius,reduced:reduced,action:{
                    guard enabled,!running else{return}
                    running=true
                    motion.after(reduced ? 0.10:0.24,key:"activation"){action();running=false}
                })
            }
            .onChange(of:enabled){value in
                if !value{motion.cancelAll();running=false;outline=false;highlighted=false}
            }
            .onDisappear{motion.cancelAll();running=false;outline=false;highlighted=false}
    }
}
