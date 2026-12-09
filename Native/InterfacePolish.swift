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

struct AddSongPlaylist:View {
    @ObservedObject var game:Game
    let track:SavedTrack
    @Environment(\.dismiss) var dismiss
    private var accent:Color{SpectrumStyle.accent(ThemeStyle.current.accent)}
    @ViewBuilder var body:some View{
        if SpectrumStyle.enabled{
            ScrollView{
                LazyVStack(alignment:.leading,spacing:8){
                    HStack(spacing:12){
                        Button{dismiss()}label:{SpectrumIcon(symbol:"chevron.left",size:20).frame(width:44,height:44).background(SpectrumStyle.surface)}.buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Back")
                        VStack(alignment:.leading,spacing:5){
                            Text("MAGIC TILES / SPECTRUM").font(.caption2.bold()).tracking(1).foregroundStyle(.secondary)
                            Text("ADD TO PLAYLIST").font(.custom("AvenirNext-Heavy",size:26)).italic()
                        };Spacer(minLength:0)
                    }.padding(.bottom,8)
                    HStack(spacing:12){
                        VStack(alignment:.leading,spacing:5){
                            Text("SELECTED TRACK").font(.caption2.bold()).foregroundStyle(accent)
                            Text(track.displayTitle.uppercased()).font(.custom("AvenirNext-Heavy",size:23)).italic().lineLimit(3)
                            Text(track.artist).font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity,alignment:.leading)
                        SongArtwork(track:track,size:80,cornerRadius:0)
                    }.padding(16).background{SpectrumBannerPaint(palette:ThemeStyle.current,number:"")}
                    Text("YOUR PLAYLISTS").font(.headline.weight(.heavy)).italic().padding(.top,10)
                    let lookup=Dictionary(game.library.map{($0.fingerprint,$0)},uniquingKeysWith:{first,_ in first})
                    ForEach(game.playlists){list in
                        let added=list.fingerprints.contains(track.fingerprint)
                        Button{
                            if !added{game.togglePlaylistTrack(list.id,track.fingerprint)}
                        }label:{SpectrumPlaylistRow(playlist:list,tracks:list.fingerprints.compactMap{lookup[$0]},accent:accent,added:added)}
                            .buttonStyle(MenuMotionButtonStyle()).disabled(added)
                    }
                    if game.playlists.isEmpty{Text("Create a playlist in Settings → Manage playlists first.").font(.caption).foregroundStyle(.secondary)}
                    Button{dismiss()}label:{SpectrumReadyLabel(title:"DONE",accent:accent,animateOnAppear:false)}.buttonStyle(MenuMotionButtonStyle())
                }.padding(16)
            }.background(SpectrumStyle.base.ignoresSafeArea())
        }else{legacyBody}
    }
    private var legacyBody:some View{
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
    @ViewBuilder var body:some View{
        if SpectrumStyle.enabled {
            SpectrumMatchPanel(track:track,title:title,mode:mode,score:score,best:best,stars:record?.stars ?? 0,crowns:record?.crowns ?? 0,record:record,newRecord:newRecord,paused:false,stage:"",progress:0,primary:continueGame,retry:retry,quit:quit)
        }else{legacyBody}
    }
    private var legacyBody:some View{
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
                        if SpectrumStyle.enabled{SpectrumReadyLabel(title:"CONTINUE",accent:SpectrumStyle.accent(accent))}
                        else{Label("CONTINUE",systemImage:"play.fill").font(.system(size:18,weight:.heavy))}
                        Text("2s shield · Score resets to 0").font(.caption.bold()).foregroundStyle(.black.opacity(0.66))
                    }.frame(maxWidth:.infinity).padding(.vertical,10).foregroundStyle(.black).background(ThemeStyle.current.accent,in:RoundedRectangle(cornerRadius:8))
                }
                FailureRippleButton("Retry",color:accent,action:{if !leaving{leaving=true;retry()}}){
                    Label("RETRY",systemImage:"arrow.clockwise").font(.system(size:18,weight:.heavy)).frame(maxWidth:.infinity).padding(.vertical,9).overlay(RoundedRectangle(cornerRadius:8).strokeBorder(.white.opacity(0.38),lineWidth:1))
                }
                FailureRippleButton("Quit",color:accent,action:{if !leaving{leaving=true;quit()}}){Text("QUIT").font(.system(size:15,weight:.heavy)).tracking(1).foregroundStyle(muted).frame(maxWidth:.infinity).padding(.vertical,5)}
            }
        }.padding(13).foregroundStyle(.white).background(ThemeStyle.current.screen,in:RoundedRectangle(cornerRadius:13))
        .overlay{RoundedRectangle(cornerRadius:13).strokeBorder(.white.opacity(0.38),lineWidth:1).allowsHitTesting(false)}
        .scaleEffect(appeared || reduced ? 1:0.97)
        .offset(y:appeared || reduced ? 0:8)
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
    var medals=0
    var stage="STARS"
    let resume:()->Void
    let restart:()->Void
    let quit:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var entered=false
    @State private var leaving=false
    @ViewBuilder var body:some View{
        if SpectrumStyle.enabled{
            SpectrumMatchPanel(track:track,title:title,mode:mode,score:score,best:score,stars:min(3,medals),crowns:max(0,medals-3),record:nil,newRecord:false,paused:true,stage:stage,progress:progress,primary:resume,retry:restart,quit:quit)
        }else{legacyBody}
    }
    private var legacyBody:some View{
        let palette=ThemeStyle.current
        return VStack(alignment:.leading,spacing:17){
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


// Semantic color is a paint attribute, independent of the animation clock.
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
struct StageTransitionPanel:View{
    let lap:Int
    let rate:Double
    let remaining:Double
    @ViewBuilder var body:some View{
        if SpectrumStyle.enabled {
            VStack(alignment:.leading,spacing:12){
                Text("MATCH / MILESTONE").font(.caption2.bold()).tracking(1.4)
                Text(lap==1 ? "TRACK CLEARED.":"ALL CROWNS COLLECTED.").font(.system(size:32,weight:.heavy)).italic().fixedSize(horizontal:false,vertical:true)
                SpectrumMedals(stars:3,crowns:lap==1 ? 0:3,heading:"MEDALS / THIS RUN",size:30)
                HStack{
                    Text(lap==1 ? "CROWN STAGE":"ENDLESS MODE ∞").font(.headline.weight(.heavy)).italic()
                    Spacer()
                    Text(String(format:"×%.2f",rate)).font(.title2.bold()).monospacedDigit()
                }.padding(13).foregroundStyle(SpectrumStyle.ink(SpectrumStyle.accent(ThemeStyle.current.accent)))
                 .background(SpectrumSlant(left:0,right:0.18).fill(SpectrumStyle.accent(ThemeStyle.current.accent)))
                HStack{
                    Text("NEXT ROUND").font(.caption2.bold()).tracking(1.2)
                    Spacer()
                    Text("\(max(1,Int(ceil(remaining))))").font(.title2.bold()).monospacedDigit()
                }
                GeometryReader{g in Rectangle().fill(SpectrumStyle.accent(ThemeStyle.current.accent)).frame(width:g.size.width*CGFloat(max(0,min(1,1-remaining/3))))}.frame(height:3).background(.white.opacity(0.12))
            }.padding(20).background(SpectrumStyle.base).foregroundStyle(.white).frame(maxWidth:400).padding(18)
             .accessibilityElement(children:.combine)
        }else{legacyBody}
    }
    private var legacyBody:some View{
        let accent=ThemeStyle.current.accent
        let progress=max(0,min(1,1-remaining/3))
        return VStack(spacing:15){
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
struct FailureForeground<Content:View>:View {
    let topInset:CGFloat
    let bottomInset:CGFloat
    @ViewBuilder let content:()->Content
    var body:some View {
        GeometryReader{geo in
            let width=min(360,max(1,geo.size.width-40))
            ZStack{
                Color.black.opacity(0.56).ignoresSafeArea()
                ViewThatFits(in:.vertical){
                    content().frame(width:width).fixedSize(horizontal:false,vertical:true)
                    ScrollView(showsIndicators:true){
                        content().frame(width:width).fixedSize(horizontal:false,vertical:true)
                            .padding(.vertical,8)
                    }.frame(width:width)
                }
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .padding(.top,max(16,topInset+8))
                .padding(.bottom,max(16,bottomInset+8))
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }.accessibilityAddTraits(.isModal)
    }
}


// A low-overdraw approximation of a blurred mesh: analytic radial gradients,
// no offscreen blur surfaces. Only this small canvas refreshes, never the menu.
struct AmbientMenuBackdrop:View {
    let palette:ThemeStyle.Palette
    var paused=false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    var body:some View {
        ZStack{
            LinearGradient(colors:palette.menu,startPoint:.topLeading,endPoint:.bottomTrailing)
            TimelineView(.animation(minimumInterval:1.0/24,paused:paused || reduced || phase != .active)){timeline in
                let t=reduced ? 0:timeline.date.timeIntervalSinceReferenceDate
                Canvas{ctx,size in
                    let colors=[palette.accentDeep,palette.accent,palette.ring.dropFirst().first ?? palette.accentDeep]
                    for i in 0..<3{
                        let p=Double(i)*2.1
                        let x=size.width*CGFloat(0.5+0.37*sin(t*0.052+p))
                        let y=size.height*CGFloat(0.52+0.36*cos(t*0.041+p))
                        let r=max(size.width,size.height)*CGFloat(0.48+0.075*sin(t*0.037+p))
                        let point=CGPoint(x:x,y:y)
                        ctx.fill(Path(ellipseIn:CGRect(x:x-r,y:y-r,width:r*2,height:r*2)),
                            with:.radialGradient(Gradient(colors:[colors[i].opacity(i==1 ? 0.17:0.27),colors[i].opacity(0.06),.clear]),center:point,startRadius:0,endRadius:r))
                    }
                    // Gemini-inspired diffuse lower glow; no hard edge or blur pass.
                    let center=CGPoint(x:size.width*CGFloat(0.5+0.18*sin(t*0.058)),y:size.height*0.96)
                    let radius=max(size.width,size.height)*0.46
                    ctx.fill(Path(CGRect(origin:.zero,size:size)),with:.radialGradient(
                        Gradient(colors:[palette.accentDeep.opacity(0.25),palette.accent.opacity(0.09),.clear]),
                        center:center,startRadius:0,endRadius:radius))
                }
            }
            LinearGradient(colors:[.clear,.black.opacity(0.17)],startPoint:.top,endPoint:.bottom)
        }.clipped().allowsHitTesting(false)
    }
}


// SPECTRUM: interface geometry is independent of the selected tile palette.
enum SpectrumStyle {
    static let key="MT.interfaceStyle"
    static var enabled:Bool { UserDefaults.standard.string(forKey:key) != "Legacy" }
    static let base=Color(red:0.067,green:0.075,blue:0.063)
    static let surface=Color(red:0.14,green:0.15,blue:0.13)
    static func components(_ color:Color)->[Double] {
        var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=1
        guard UIColor(color).getRed(&r,green:&g,blue:&b,alpha:&a) else{return [1,1,1]}
        return [Double(r*a),Double(g*a),Double(b*a)]
    }
    static func mix(_ a:Color,_ b:Color,_ t:Double)->Color {
        let v=zip(components(a),components(b)).map{$0.0*(1-t)+$0.1*t}
        return Color(red:v[0],green:v[1],blue:v[2])
    }
    static func luminance(_ color:Color)->Double {
        let v=components(color).map{$0<=0.04045 ? $0/12.92:pow(($0+0.055)/1.055,2.4)}
        return v[0]*0.2126+v[1]*0.7152+v[2]*0.0722
    }
    static func contrast(_ a:Color,_ b:Color)->Double {
        let x=luminance(a),y=luminance(b)
        return (max(x,y)+0.05)/(min(x,y)+0.05)
    }
    static func accent(_ color:Color)->Color {
        var result=mix(color,.white,0)
        for i in 0...40 {
            result=mix(color,.white,Double(i)/40)
            if contrast(result,surface)>=4.5{return result}
        }
        return result
    }
    static func ink(_ color:Color)->Color { contrast(color,.black)>=contrast(color,.white) ? .black:.white }
    static let selection=Animation.spring(response:0.24,dampingFraction:0.70,blendDuration:0)
    static let open=0.38
    static let close=0.18
    static let sweep=0.36
    static let stripeDuration=0.22
    static let stripeDelay=0.026
    static let sweepLayerDuration=0.27
    static let sweepDelay=0.03
    static func motion(_ duration:Double)->Animation {
        .timingCurve(0.16,0.76,0.25,1,duration:duration)
    }
    static var closeMotion:Animation{motion(close)}
}
struct SpectrumSlant:Shape {
    var left:CGFloat
    var right:CGFloat
    var animatableData:AnimatablePair<CGFloat,CGFloat>{
        get{.init(left,right)}
        set{left=newValue.first;right=newValue.second}
    }
    func path(in rect:CGRect)->Path {
        let l=max(0,min(rect.width*0.25,left*rect.height))
        let r=max(0,min(rect.width*0.25,right*rect.height))
        var p=Path()
        p.move(to:CGPoint(x:rect.minX+l,y:rect.minY))
        p.addLine(to:CGPoint(x:rect.maxX,y:rect.minY))
        p.addLine(to:CGPoint(x:rect.maxX-r,y:rect.maxY))
        p.addLine(to:CGPoint(x:rect.minX,y:rect.maxY))
        p.closeSubpath()
        return p
    }
}
struct SpectrumSegments:View {
    let labels:[String]
    let icons:[String]
    let selected:Int
    let accent:Color
    var height:CGFloat=56
    var action:(Int)->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body:some View {
        GeometryReader{geo in
            let count=max(1,labels.count)
            let width=geo.size.width/CGFloat(count)
            let horizontalInset=min(4,width*0.10)
            let markerHeight=max(1,height-12)
            ZStack(alignment:.leading){
                SpectrumSlant(left:selected==0 ? 0:0.18,right:selected==count-1 ? 0:0.18)
                    .fill(accent)
                    .frame(width:max(1,width-horizontalInset*2),height:markerHeight)
                    .offset(x:width*CGFloat(selected)+horizontalInset)
                    .allowsHitTesting(false)
                    .animation(reduced ? nil:SpectrumStyle.selection,value:selected)
                HStack(spacing:0){
                    ForEach(labels.indices,id:\.self){i in
                        Button{withAnimation(reduced ? nil:SpectrumStyle.selection){action(i)}}label:{
                            VStack(spacing:4){
                                if icons.indices.contains(i){SpectrumIcon(symbol:icons[i],size:21)}
                                Text(labels[i]).font(.system(size:12,weight:.bold)).lineLimit(1).minimumScaleFactor(0.75)
                            }.frame(width:width,height:height)
                                .foregroundStyle(selected==i ? SpectrumStyle.ink(accent):Color.white.opacity(0.75))
                                .background(Color.clear)
                                .contentShape(Rectangle())
                        }.buttonStyle(MenuMotionButtonStyle()).accessibilityAddTraits(selected==i ? .isSelected:[])
                    }
                }
            }
        }.frame(height:height).background(SpectrumStyle.surface)
    }
}
// Six native Shape.trim animations. Each line starts on the top edge,
 // with the rightmost line leading. No per-frame Canvas or nested easing.
private struct SpectrumStripe:Shape {
    let index:Int
    func path(in rect:CGRect)->Path {
        let x=rect.maxX-0.75-CGFloat(index)*rect.width*0.11
        var p=Path()
        p.move(to:CGPoint(x:x,y:rect.minY))
        p.addLine(to:CGPoint(x:x-rect.height*0.62,y:rect.maxY))
        return p
    }
}
private struct SpectrumTrackStripes:View {
    let accent:Color
    let visible:Bool
    let reduced:Bool
    var body:some View {
        ZStack{
            ForEach(0..<6){i in
                SpectrumStripe(index:i)
                    .trim(from:0,to:visible ? 1:0)
                    .stroke(accent.opacity(0.13),style:StrokeStyle(lineWidth:1.5,lineCap:.round))
                    .opacity(visible ? 1:0)
                    .animation(reduced || !visible ? nil:SpectrumStyle.motion(SpectrumStyle.stripeDuration).delay(Double(i)*SpectrumStyle.stripeDelay),value:visible)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
struct SpectrumBannerPaint:View {
    let palette:ThemeStyle.Palette
    let number:String
    var stripeTrigger:String?=nil
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var stripeVisible=false
    var body:some View {
        ZStack(alignment:.bottomTrailing){
            LinearGradient(colors:[SpectrumStyle.base,SpectrumStyle.mix(palette.accentDeep,.black,0.48)],startPoint:.leading,endPoint:.trailing)
            SpectrumTrackStripes(accent:palette.accent,visible:reduced || stripeTrigger==nil || stripeVisible,reduced:reduced)
            Text(number).font(.system(size:120,weight:.heavy)).italic().foregroundStyle(.white.opacity(0.06))
                .offset(x:4,y:26).lineLimit(1)
        }.clipped().allowsHitTesting(false).accessibilityHidden(true)
         .task(id:stripeTrigger){
             guard !reduced,stripeTrigger != nil else{stripeVisible=true;return}
             var transaction=Transaction(animation:nil)
             transaction.disablesAnimations=true
             withTransaction(transaction){stripeVisible=false}
             // Commit the initial frame before starting native animations.
             try? await Task.sleep(nanoseconds:16_000_000)
             guard !Task.isCancelled else{return}
             stripeVisible=true
         }
    }
}
struct SpectrumCoverBorder:View {
    let accent:Color
    var radius:CGFloat=0
    var paused=false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    var body:some View {
        TimelineView(.animation(minimumInterval:1.0/30,paused:paused || reduced || phase != .active)){timeline in
            let angle=reduced ? 0:timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:4)*90
            RoundedRectangle(cornerRadius:radius).strokeBorder(accent,lineWidth:2)
                .overlay{
                    RoundedRectangle(cornerRadius:max(0,radius-2))
                        .strokeBorder(AngularGradient(colors:[.white.opacity(0.78),.white,.white.opacity(0.85),.white,.white.opacity(0.78)],center:.center,angle:.degrees(angle)),lineWidth:1)
                        .padding(2)
                }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
// Animate each composited surface directly instead of rebuilding a
// GeometryReader and deriving a second easing curve on every frame.
struct SpectrumSweepSurface:View {
    let accent:Color
    let title:String
    let visible:Bool
    let reduced:Bool
    var body:some View {
        GeometryReader{geo in
            let colors=[0.70,0.48,0.24,0.0].map{SpectrumStyle.mix(accent,SpectrumStyle.base,$0)}
            ZStack{
                SpectrumStyle.surface
                ForEach(0..<4){i in
                    SpectrumSlant(left:0,right:0.29)
                        .fill(colors[i])
                        .overlay{
                            if i==3{
                                HStack{
                                    Text(title).font(.system(size:21,weight:.heavy)).italic().lineLimit(1).minimumScaleFactor(0.7)
                                    Spacer(minLength:8)
                                    SpectrumIcon(symbol:"arrow.right",size:21)
                                }.padding(.leading,15).padding(.trailing,21).foregroundStyle(SpectrumStyle.ink(accent))
                            }
                        }
                        .offset(x:visible ? 0:-geo.size.width*1.04)
                        .animation(reduced || !visible ? nil:SpectrumStyle.motion(SpectrumStyle.sweepLayerDuration).delay(Double(i)*SpectrumStyle.sweepDelay),value:visible)
                }
            }
        }.clipShape(SpectrumSlant(left:0,right:0.29)).allowsHitTesting(false)
    }
}
struct SpectrumReadyLabel:View {
    let title:String
    let accent:Color
    var animateOnAppear=true
    var trigger:Int=0
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var visible=false
    var body:some View {
        Rectangle().fill(Color.clear)
            .frame(maxWidth:.infinity,minHeight:52,maxHeight:52)
            .overlay{
                SpectrumSweepSurface(accent:accent,title:title,visible:reduced || !animateOnAppear || visible,reduced:reduced)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .accessibilityLabel(title)
            .task(id:trigger){
                guard animateOnAppear,!reduced else{visible=true;return}
                var t=Transaction(animation:nil);t.disablesAnimations=true
                withTransaction(t){visible=false}
                try? await Task.sleep(nanoseconds:16_000_000)
                guard !Task.isCancelled else{return}
                visible=true
            }
    }
}
// Both fills are in one geometry and share the same interpolated fraction.
private struct SpectrumProgressFill:View,Animatable {
    let accent:Color
    var fraction:Double
    var animatableData:Double{get{fraction}set{fraction=newValue}}
    var body:some View{
        GeometryReader{geo in
            let width=geo.size.width*CGFloat(min(1,max(0,fraction)))
            ZStack(alignment:.bottomLeading){
                SpectrumStyle.mix(accent,SpectrumStyle.base,0.70)
                Rectangle().fill(accent).frame(height:2)
            }.frame(width:width,height:geo.size.height)
             .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
        }.allowsHitTesting(false)
    }
}
struct SpectrumCoverPulse:ViewModifier {
    let trigger:UUID?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var scale:CGFloat=1
    @State private var task:Task<Void,Never>?
    func body(content:Content)->some View {
        content.scaleEffect(scale)
            .onChange(of:trigger){value in
                task?.cancel()
                guard value != nil,!reduced else{scale=1;return}
                withAnimation(.easeOut(duration:0.08)){scale=1.065}
                task=Task{@MainActor in
                    try? await Task.sleep(nanoseconds:80_000_000)
                    guard !Task.isCancelled else{return}
                    withAnimation(.spring(response:0.20,dampingFraction:0.63)){scale=1}
                }
            }.onDisappear{task?.cancel();scale=1}
    }
}
struct SpectrumPlayControl:View {
    let loading:Bool
    let playable:Bool
    let engine:ChartEngine?
    let status:String
    let fraction:Double
    let accent:Color
    let trigger:Int
    let action:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var value:Double{fraction.isFinite ? min(1,max(0,fraction)):0}
    var body:some View {
        ZStack{
            if loading{
                GeometryReader{geo in
                    ZStack(alignment:.leading){
                        SpectrumStyle.surface
                        if engine != nil{
                            SpectrumProgressFill(accent:accent,fraction:value)
                                .animation(reduced ? nil:.linear(duration:0.10),value:value)
                        }
                        HStack(spacing:7){
                            if let engine{EngineArtwork(engine:engine).frame(width:25,height:25)}
                            VStack(alignment:.leading,spacing:3){
                                Text(engine?.title.uppercased() ?? "IMPORT").font(.caption.bold()).tracking(1).foregroundStyle(accent)
                                Text(status).font(.caption2).foregroundStyle(.white).lineLimit(1)
                            }.frame(maxWidth:.infinity,alignment:.leading)
                            if engine != nil{Text("\(Int(value*100))%").font(.headline.monospacedDigit()).foregroundStyle(.white)}
                            else{ProgressView().tint(accent)}
                        }.padding(.horizontal,12)
                    }
                }.accessibilityElement(children:.combine).accessibilityLabel("Preparing song: "+status)
            }else{
                Button(action:action){
                    SpectrumReadyLabel(title:"PLAY",accent:accent,animateOnAppear:playable,trigger:trigger)
                }.buttonStyle(.plain).disabled(!playable).opacity(playable ? 1:0.35)
            }
        }.frame(height:52).clipShape(SpectrumSlant(left:0,right:0.29))
    }
}
struct SpectrumBannerAnchor:PreferenceKey {
    static var defaultValue:CGRect = .zero
    static func reduce(value:inout CGRect,nextValue:()->CGRect){let next=nextValue();if !next.isEmpty{value=next}}
}
struct SpectrumArtworkAnchor:PreferenceKey {
    static var defaultValue:CGRect = .zero
    static func reduce(value:inout CGRect,nextValue:()->CGRect){let next=nextValue();if !next.isEmpty{value=next}}
}
struct SpectrumDestinationAnchor:PreferenceKey {
    static var defaultValue:CGRect = .zero
    static func reduce(value:inout CGRect,nextValue:()->CGRect){let next=nextValue();if !next.isEmpty{value=next}}
}
struct SpectrumFlight<Artwork:View>:View,Animatable {
    let source:CGRect
    let destination:CGRect
    var progress:Double
    var closing:Bool
    let artwork:(CGFloat)->Artwork
    var animatableData:Double{get{progress}set{progress=newValue}}
    var body:some View {
        GeometryReader{geo in
            let t=CGFloat(closing ? ProfileMotion.clamp(progress):ProfileMotion.reveal(progress))
            let frame=geo.frame(in:.global)
            let size=max(1,source.width+(destination.width-source.width)*t)
            let fixedSize=max(1,destination.width)
            artwork(fixedSize)
                .frame(width:fixedSize,height:fixedSize)
                .scaleEffect(size/fixedSize)
                .position(x:source.midX+(destination.midX-source.midX)*t-frame.minX,y:source.midY+(destination.midY-source.midY)*t-frame.minY)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}


// SPECTRUM ICONS: original 24-point vector artwork, scalable foreground
// strokes. Existing symbols remain available on screens not migrated yet.
struct SpectrumIcon:View {
    let symbol:String
    var size:CGFloat=20
    private static let supported:Set<String>=["person.crop.circle","person.crop.circle.fill","gamecontroller","play.fill","play","slider.horizontal.3","person.2.fill","person.2","waveform.path","waveform","pencil.and.outline","pencil","chart.bar","chart.bar.fill","music.note.list","heart","heart.fill","square.and.arrow.down","import","bell","bell.fill","arrow.up.left.and.arrow.down.right","plus","xmark","xmark.circle.fill","arrow.right","chevron.left","chevron.right","chevron.down","arrow.up.arrow.down","magnifyingglass","paintpalette","text.quote","square.grid.3x3.fill","speaker.wave.2","speedometer","icloud","trash","checkmark.seal.fill","checkmark","trophy.fill","song.split","song.browser","song.cover","song.restore"]
    var body:some View {
        Group {
            if Self.supported.contains(symbol) {
                SpectrumIconShape(symbol:symbol)
                    .stroke(style:StrokeStyle(lineWidth:size*1.65/24,lineCap:.round,lineJoin:.round))
                    .overlay{
                        if symbol=="heart.fill"{SpectrumIconShape(symbol:symbol).fill()}
                    }
                    .frame(width:size,height:size)
            }else{
                Image(systemName:symbol).font(.system(size:size,weight:.medium))
                    .frame(width:size,height:size)
            }
        }.accessibilityHidden(true)
    }
}
private struct SpectrumIconShape:Shape {
    let symbol:String
    func path(in rect:CGRect)->Path {
        var p=Path()
        func point(_ x:CGFloat,_ y:CGFloat)->CGPoint {
            CGPoint(x:rect.minX+x*rect.width/24,y:rect.minY+y*rect.height/24)
        }
        switch symbol {
        case "person.crop.circle", "person.crop.circle.fill":
            p.move(to:point(8,3))
            p.addLine(to:point(16,3))
            p.addLine(to:point(19,8))
            p.addLine(to:point(16,13))
            p.addLine(to:point(8,13))
            p.addLine(to:point(5,8))
            p.closeSubpath()
            p.move(to:point(3,21))
            p.addLine(to:point(3,17))
            p.addLine(to:point(8,14))
            p.addLine(to:point(16,14))
            p.addLine(to:point(21,17))
            p.addLine(to:point(21,21))
            p.closeSubpath()
        case "gamecontroller", "play.fill", "play":
            p.move(to:point(6,3))
            p.addLine(to:point(21,12))
            p.addLine(to:point(6,21))
            p.closeSubpath()
            p.move(to:point(2,6))
            p.addLine(to:point(2,18))
        case "slider.horizontal.3":
            p.move(to:point(3,6))
            p.addLine(to:point(7,6))
            p.move(to:point(12,6))
            p.addLine(to:point(21,6))
            p.move(to:point(3,12))
            p.addLine(to:point(15,12))
            p.move(to:point(20,12))
            p.addLine(to:point(21,12))
            p.move(to:point(3,18))
            p.addLine(to:point(7,18))
            p.move(to:point(12,18))
            p.addLine(to:point(21,18))
            p.move(to:point(7,3))
            p.addLine(to:point(12,3))
            p.addLine(to:point(12,9))
            p.addLine(to:point(7,9))
            p.closeSubpath()
            p.move(to:point(15,9))
            p.addLine(to:point(20,9))
            p.addLine(to:point(20,15))
            p.addLine(to:point(15,15))
            p.closeSubpath()
            p.move(to:point(7,15))
            p.addLine(to:point(12,15))
            p.addLine(to:point(12,21))
            p.addLine(to:point(7,21))
            p.closeSubpath()
        case "person.2.fill", "person.2":
            p.move(to:point(6,4))
            p.addLine(to:point(12,4))
            p.addLine(to:point(14,8))
            p.addLine(to:point(11,12))
            p.addLine(to:point(7,12))
            p.addLine(to:point(4,8))
            p.closeSubpath()
            p.move(to:point(3,21))
            p.addLine(to:point(3,17))
            p.addLine(to:point(7,14))
            p.addLine(to:point(12,14))
            p.addLine(to:point(16,17))
            p.addLine(to:point(16,21))
            p.closeSubpath()
            p.move(to:point(17,4))
            p.addLine(to:point(20,4))
            p.addLine(to:point(22,8))
            p.addLine(to:point(20,12))
            p.addLine(to:point(17,12))
            p.move(to:point(18,15))
            p.addLine(to:point(22,18))
            p.addLine(to:point(22,21))
            p.addLine(to:point(19,21))
        case "waveform.path", "waveform":
            p.move(to:point(2,12))
            p.addLine(to:point(5,12))
            p.addLine(to:point(8,5))
            p.addLine(to:point(12,20))
            p.addLine(to:point(16,4))
            p.addLine(to:point(19,12))
            p.addLine(to:point(22,12))
        case "pencil.and.outline", "pencil":
            p.move(to:point(3,21))
            p.addLine(to:point(3,15))
            p.addLine(to:point(15,3))
            p.addLine(to:point(19,3))
            p.addLine(to:point(21,5))
            p.addLine(to:point(21,9))
            p.addLine(to:point(9,21))
            p.closeSubpath()
            p.move(to:point(12,6))
            p.addLine(to:point(18,12))
            p.move(to:point(3,17))
            p.addLine(to:point(7,21))
        case "chart.bar", "chart.bar.fill":
            p.move(to:point(3,21))
            p.addLine(to:point(3,13))
            p.addLine(to:point(7,11))
            p.addLine(to:point(7,21))
            p.closeSubpath()
            p.move(to:point(10,21))
            p.addLine(to:point(10,8))
            p.addLine(to:point(14,6))
            p.addLine(to:point(14,21))
            p.closeSubpath()
            p.move(to:point(17,21))
            p.addLine(to:point(17,5))
            p.addLine(to:point(21,3))
            p.addLine(to:point(21,21))
            p.closeSubpath()
        case "music.note.list":
            p.move(to:point(3,4))
            p.addLine(to:point(21,4))
            p.move(to:point(3,9))
            p.addLine(to:point(16,9))
            p.move(to:point(3,14))
            p.addLine(to:point(12,14))
            p.move(to:point(3,19))
            p.addLine(to:point(9,19))
            p.move(to:point(16,19))
            p.addLine(to:point(16,9))
            p.addLine(to:point(22,7))
            p.addLine(to:point(22,16))
            p.move(to:point(13,19))
            p.addLine(to:point(16,16))
            p.addLine(to:point(19,19))
            p.addLine(to:point(16,22))
            p.closeSubpath()
        case "heart", "heart.fill":
            p.move(to:point(12,21))
            p.addLine(to:point(3,12))
            p.addLine(to:point(3,6))
            p.addLine(to:point(7,3))
            p.addLine(to:point(12,7))
            p.addLine(to:point(17,3))
            p.addLine(to:point(21,6))
            p.addLine(to:point(21,12))
            p.closeSubpath()
        case "square.and.arrow.down", "import":
            p.move(to:point(3,9))
            p.addLine(to:point(3,21))
            p.addLine(to:point(21,21))
            p.addLine(to:point(21,9))
            p.move(to:point(12,2))
            p.addLine(to:point(12,15))
            p.move(to:point(7,10))
            p.addLine(to:point(12,15))
            p.addLine(to:point(17,10))
        case "bell", "bell.fill":
            p.move(to:point(12,2));p.addLine(to:point(12,4))
            p.move(to:point(9,4));p.addLine(to:point(15,4))
            p.addLine(to:point(18,7));p.addLine(to:point(18,12.5))
            p.addLine(to:point(21,16.5));p.addLine(to:point(21,18))
            p.addLine(to:point(3,18));p.addLine(to:point(3,16.5))
            p.addLine(to:point(6,12.5));p.addLine(to:point(6,7));p.closeSubpath()
            p.move(to:point(9,20.5));p.addLine(to:point(10.5,22))
            p.addLine(to:point(13.5,22));p.addLine(to:point(15,20.5))
        case "arrow.up.left.and.arrow.down.right":
            p.move(to:point(3,10))
            p.addLine(to:point(3,3))
            p.addLine(to:point(10,3))
            p.move(to:point(14,3))
            p.addLine(to:point(21,3))
            p.addLine(to:point(21,10))
            p.move(to:point(21,14))
            p.addLine(to:point(21,21))
            p.addLine(to:point(14,21))
            p.move(to:point(10,21))
            p.addLine(to:point(3,21))
            p.addLine(to:point(3,14))
            p.move(to:point(3,3))
            p.addLine(to:point(9,9))
            p.move(to:point(21,21))
            p.addLine(to:point(15,15))
        case "plus":
            p.move(to:point(12,3))
            p.addLine(to:point(12,21))
            p.move(to:point(3,12))
            p.addLine(to:point(21,12))
        case "xmark", "xmark.circle.fill":
            p.move(to:point(5,5))
            p.addLine(to:point(19,19))
            p.move(to:point(19,5))
            p.addLine(to:point(5,19))
        case "arrow.right":
            p.move(to:point(3,12))
            p.addLine(to:point(21,12))
            p.move(to:point(14,5))
            p.addLine(to:point(21,12))
            p.addLine(to:point(14,19))
        case "chevron.left":
            p.move(to:point(15,4))
            p.addLine(to:point(7,12))
            p.addLine(to:point(15,20))
        case "chevron.right":
            p.move(to:point(9,4))
            p.addLine(to:point(17,12))
            p.addLine(to:point(9,20))
        case "chevron.down":
            p.move(to:point(4,8))
            p.addLine(to:point(12,16))
            p.addLine(to:point(20,8))
        case "arrow.up.arrow.down":
            p.move(to:point(7,21))
            p.addLine(to:point(7,3))
            p.move(to:point(2,8))
            p.addLine(to:point(7,3))
            p.addLine(to:point(12,8))
            p.move(to:point(17,3))
            p.addLine(to:point(17,21))
            p.move(to:point(12,16))
            p.addLine(to:point(17,21))
            p.addLine(to:point(22,16))
        case "song.split":
            p.move(to:point(3,12));p.addLine(to:point(9,12))
            p.addLine(to:point(16,5));p.addLine(to:point(22,5))
            p.move(to:point(17,1));p.addLine(to:point(22,5));p.addLine(to:point(17,9))
            p.move(to:point(9,12));p.addLine(to:point(16,19));p.addLine(to:point(22,19))
            p.move(to:point(17,15));p.addLine(to:point(22,19));p.addLine(to:point(17,23))
        case "song.browser":
            p.move(to:point(5,3));p.addLine(to:point(19,3));p.addLine(to:point(22,6))
            p.addLine(to:point(22,18));p.addLine(to:point(19,21));p.addLine(to:point(5,21))
            p.addLine(to:point(2,18));p.addLine(to:point(2,6));p.closeSubpath()
            p.move(to:point(7,17));p.addLine(to:point(10,9));p.addLine(to:point(17,7))
            p.addLine(to:point(14,15));p.closeSubpath()
        case "song.cover":
            p.move(to:point(2,3));p.addLine(to:point(22,3));p.addLine(to:point(22,21))
            p.addLine(to:point(2,21));p.closeSubpath()
            p.move(to:point(2,18));p.addLine(to:point(9,11));p.addLine(to:point(14,16))
            p.addLine(to:point(18,12));p.addLine(to:point(22,16))
            p.addEllipse(in:CGRect(x:point(15,6).x,y:point(15,6).y,width:rect.width*3/24,height:rect.height*3/24))
        case "song.restore":
            p.move(to:point(3,10));p.addLine(to:point(3,3));p.addLine(to:point(10,3))
            p.move(to:point(3,10));p.addLine(to:point(9,4));p.addLine(to:point(17,4))
            p.addLine(to:point(21,8));p.addLine(to:point(21,17));p.addLine(to:point(17,21))
            p.addLine(to:point(8,21));p.addLine(to:point(3,16))
        case "magnifyingglass":
            p.move(to:point(5,3))
            p.addLine(to:point(13,3))
            p.addLine(to:point(17,7))
            p.addLine(to:point(17,13))
            p.addLine(to:point(13,17))
            p.addLine(to:point(5,17))
            p.addLine(to:point(2,13))
            p.addLine(to:point(2,7))
            p.closeSubpath()
            p.move(to:point(15,15))
            p.addLine(to:point(22,22))
        case "paintpalette":
            p.move(to:point(3,5))
            p.addLine(to:point(8,2))
            p.addLine(to:point(16,2))
            p.addLine(to:point(22,8))
            p.addLine(to:point(22,13))
            p.addLine(to:point(17,16))
            p.addLine(to:point(13,16))
            p.addLine(to:point(11,21))
            p.addLine(to:point(6,21))
            p.addLine(to:point(2,16))
            p.addLine(to:point(2,9))
            p.closeSubpath()
            p.move(to:point(7,7))
            p.addLine(to:point(8,7))
            p.move(to:point(13,6))
            p.addLine(to:point(14,6))
            p.move(to:point(17,10))
            p.addLine(to:point(18,10))
            p.move(to:point(6,13))
            p.addLine(to:point(7,13))
        case "text.quote":
            p.move(to:point(3,3))
            p.addLine(to:point(9,3))
            p.addLine(to:point(9,9))
            p.addLine(to:point(5,9))
            p.addLine(to:point(3,12))
            p.move(to:point(13,3))
            p.addLine(to:point(19,3))
            p.addLine(to:point(19,9))
            p.addLine(to:point(15,9))
            p.addLine(to:point(13,12))
            p.move(to:point(3,16))
            p.addLine(to:point(21,16))
            p.move(to:point(3,21))
            p.addLine(to:point(17,21))
        case "square.grid.3x3.fill":
            p.move(to:point(3,3))
            p.addLine(to:point(9,3))
            p.addLine(to:point(9,9))
            p.addLine(to:point(3,9))
            p.closeSubpath()
            p.move(to:point(15,3))
            p.addLine(to:point(21,3))
            p.addLine(to:point(21,9))
            p.addLine(to:point(15,9))
            p.closeSubpath()
            p.move(to:point(3,15))
            p.addLine(to:point(9,15))
            p.addLine(to:point(9,21))
            p.addLine(to:point(3,21))
            p.closeSubpath()
            p.move(to:point(15,15))
            p.addLine(to:point(21,15))
            p.addLine(to:point(21,21))
            p.addLine(to:point(15,21))
            p.closeSubpath()
            p.move(to:point(12,4))
            p.addLine(to:point(12,20))
            p.move(to:point(4,12))
            p.addLine(to:point(20,12))
        case "speaker.wave.2":
            p.move(to:point(3,9))
            p.addLine(to:point(7,9))
            p.addLine(to:point(13,4))
            p.addLine(to:point(13,20))
            p.addLine(to:point(7,15))
            p.addLine(to:point(3,15))
            p.closeSubpath()
            p.move(to:point(16,8))
            p.addLine(to:point(19,12))
            p.addLine(to:point(16,16))
            p.move(to:point(19,4))
            p.addLine(to:point(23,12))
            p.addLine(to:point(19,20))
        case "speedometer":
            p.move(to:point(3,20))
            p.addLine(to:point(3,10))
            p.addLine(to:point(8,4))
            p.addLine(to:point(16,4))
            p.addLine(to:point(21,10))
            p.addLine(to:point(21,20))
            p.closeSubpath()
            p.move(to:point(12,13))
            p.addLine(to:point(17,8))
            p.move(to:point(6,12))
            p.addLine(to:point(7,12))
            p.move(to:point(12,7))
            p.addLine(to:point(12,8))
            p.move(to:point(17,16))
            p.addLine(to:point(18,16))
        case "icloud":
            p.move(to:point(3,17))
            p.addLine(to:point(3,11))
            p.addLine(to:point(7,8))
            p.addLine(to:point(10,8))
            p.addLine(to:point(12,4))
            p.addLine(to:point(17,4))
            p.addLine(to:point(21,8))
            p.addLine(to:point(21,11))
            p.addLine(to:point(23,14))
            p.addLine(to:point(20,19))
            p.addLine(to:point(6,19))
            p.closeSubpath()
        case "trash":
            p.move(to:point(5,7))
            p.addLine(to:point(19,7))
            p.move(to:point(3,7))
            p.addLine(to:point(21,7))
            p.move(to:point(9,3))
            p.addLine(to:point(15,3))
            p.move(to:point(6,7))
            p.addLine(to:point(7,21))
            p.addLine(to:point(17,21))
            p.addLine(to:point(18,7))
            p.move(to:point(10,10))
            p.addLine(to:point(10,17))
            p.move(to:point(14,10))
            p.addLine(to:point(14,17))
        case "checkmark.seal.fill", "checkmark":
            p.move(to:point(4,12))
            p.addLine(to:point(9,17))
            p.addLine(to:point(20,5))
        case "trophy.fill":
            p.move(to:point(7,3))
            p.addLine(to:point(17,3))
            p.addLine(to:point(17,11))
            p.addLine(to:point(12,15))
            p.addLine(to:point(7,11))
            p.closeSubpath()
            p.move(to:point(7,5))
            p.addLine(to:point(3,5))
            p.addLine(to:point(3,9))
            p.addLine(to:point(7,12))
            p.move(to:point(17,5))
            p.addLine(to:point(21,5))
            p.addLine(to:point(21,9))
            p.addLine(to:point(17,12))
            p.move(to:point(12,15))
            p.addLine(to:point(12,20))
            p.move(to:point(7,21))
            p.addLine(to:point(17,21))
        default: break
        }
        return p
    }
}
struct SpectrumLabel:View {
    let title:String
    let symbol:String
    var size:CGFloat=16
    var body:some View{
        HStack(spacing:6){
            SpectrumIcon(symbol:symbol,size:size)
            Text(title)
        }
    }
}



// Presentation only; retain the real gameplay callbacks and award counts.
struct SpectrumMedals:View {
    let stars:Int
    let crowns:Int
    var heading:String="MEDALS / THIS RUN"
    var size:CGFloat=24
    var body:some View {
        VStack(alignment:.leading,spacing:8){
            HStack{
                Text(heading).font(.caption2.bold()).tracking(0.9)
                Spacer()
                Text("\(min(3,max(0,stars))+min(3,max(0,crowns)))/6").font(.caption2.monospacedDigit())
            }.foregroundStyle(.secondary)
            HStack(spacing:6){
                ForEach(0..<6){i in
                    if i==3{Rectangle().fill(.white.opacity(0.16)).frame(width:1,height:size)}
                    MedalMark(crown:i>=3,earned:i<3 ? i<stars:i-3<crowns,size:size).frame(maxWidth:.infinity)
                }
            }
        }.padding(9).background(SpectrumStyle.surface)
         .accessibilityElement(children:.ignore).accessibilityLabel("\(heading): \(stars) stars, \(crowns) crowns")
    }
}
private struct SpectrumMatchPanel:View {
    let track:SavedTrack?
    let title:String
    let mode:String
    let score:Int
    let best:Int
    let stars:Int
    let crowns:Int
    let record:PlayRecord?
    let newRecord:Bool
    let paused:Bool
    let stage:String
    let progress:Double
    let primary:()->Void
    let retry:()->Void
    let quit:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var entered=false
    @State private var leaving=false
    private var accent:Color{SpectrumStyle.accent(ThemeStyle.current.accent)}
    private func perform(_ action:()->Void){guard !leaving else{return};leaving=true;action()}
    private func metric(_ label:String,_ value:String)->some View {
        VStack(alignment:.leading,spacing:3){
            Text(label).font(.system(size:9,weight:.heavy)).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.system(size:22,weight:.heavy)).italic().monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(.leading,7)
         .overlay(alignment:.leading){Rectangle().fill(.white.opacity(0.24)).frame(width:2,height:32)}
    }
    private func secondary(_ label:String,_ icon:String,_ action:@escaping ()->Void)->some View{
        Button{perform(action)}label:{
            HStack{Text(label).font(.subheadline.bold());Spacer();Image(systemName:icon)}
                .padding(.horizontal,13).frame(minHeight:46).overlay{Rectangle().strokeBorder(.white.opacity(0.25))}
        }.buttonStyle(MenuMotionButtonStyle())
    }
    var body:some View{
        VStack(alignment:.leading,spacing:8){
            HStack{Text(paused ? "MATCH / ON HOLD":"MATCH / INTERRUPTED");Spacer();Text(stage)}.font(.caption2.bold()).tracking(1.3).foregroundStyle(.secondary)
            Text(paused ? "PAUSED.":"GAME OVER.").font(.system(size:38,weight:.heavy)).italic().lineLimit(1).minimumScaleFactor(0.65)
            HStack(spacing:10){
                if let track {SongArtwork(track:track,size:57,cornerRadius:0).padding(3).overlay{SpectrumCoverBorder(accent:accent,radius:0)}}
                VStack(alignment:.leading,spacing:5){
                    Text(title.uppercased()).font(.system(size:17,weight:.heavy)).italic().lineLimit(2)
                    Text((track?.artist ?? "")+" · "+mode).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.padding(10).background{SpectrumBannerPaint(palette:ThemeStyle.current,number:"")}
            VStack(alignment:.leading,spacing:4){
                Text(paused ? "CURRENT SCORE":"YOUR SCORE").font(.caption2.bold()).tracking(1.1)
                RollingNumber(value:score,size:48,grouped:true,animateEntry:!paused).italic()
                if newRecord{Text("NEW BEST").font(.caption2.bold()).tracking(1).padding(5).background(accent).foregroundStyle(SpectrumStyle.ink(accent))}
            }.frame(maxWidth:.infinity,alignment:.leading).padding(13).foregroundStyle(.black)
             .background(SpectrumSlant(left:0,right:0.10).fill(Color(white:0.94)))
            SpectrumMedals(stars:stars,crowns:crowns)
            if paused{
                HStack{Text("LAP PROGRESS");Spacer();Text("\(Int(progress*100))%")}.font(.caption2.bold())
                GeometryReader{g in Rectangle().fill(accent).frame(width:g.size.width*CGFloat(max(0,min(1,progress))))}.frame(height:3).background(.white.opacity(0.15))
            }else{
                HStack(spacing:5){
                    metric("BEST SCORE",best.formatted())
                    metric("MAX COMBO",(record?.maxCombo ?? 0).formatted())
                    metric("ACCURACY",String(format:"%.1f%%",record?.accuracy ?? 0))
                }.padding(9).background(SpectrumStyle.surface)
            }
            Button{perform(primary)}label:{SpectrumReadyLabel(title:paused ? "RESUME":"CONTINUE",accent:accent,animateOnAppear:!paused)}.buttonStyle(MenuMotionButtonStyle())
            if !paused{Text("2s shield · Score resets to 0").font(.caption2).foregroundStyle(.secondary)}
            secondary(paused ? "Restart":"Retry","arrow.clockwise",retry)
            secondary("Exit to menu","rectangle.portrait.and.arrow.right",quit)
        }.padding(14).foregroundStyle(.white).background(SpectrumStyle.base.opacity(0.96))
         .offset(y:entered || reduced ? 0:16).opacity(entered || reduced ? 1:0)
         .onAppear{withAnimation(reduced ? nil:.easeOut(duration:0.28)){entered=true}}
    }
}


// Full-screen Spectrum Sweep. One animatable timeline drives three tinted
// layers and the live destination. The Play control keeps its own Motion 2.0 timing.
private struct SpectrumPageSweepModifier:AnimatableModifier {
    var progress:Double
    let accent:Color
    var animatableData:Double {get{progress} set{progress=newValue}}
    private func position(_ index:Int)->CGFloat {
        let t=max(0,min(1,(progress*0.58-Double(index)*0.05)/0.43))
        return CGFloat(1-pow(1-t,2.4))
    }
    func body(content:Content)->some View {
        GeometryReader{geo in
            let width=geo.size.width
            let edge=min(width*0.06,24)
            ZStack{
                ForEach(0..<3){i in
                    SpectrumSlant(left:0,right:0.06)
                        .fill(SpectrumStyle.mix(accent,SpectrumStyle.base,[0.70,0.48,0.24][i]))
                        .frame(width:width+edge)
                        .offset(x:-(width+edge)*(1-position(i)))
                        .allowsHitTesting(false)
                }
                content.frame(width:width,height:geo.size.height)
                    .background(SpectrumStyle.base)
                    .clipShape(SpectrumSlant(left:0,right:0.06*(1-position(3))))
                    .offset(x:-(width+edge)*(1-position(3)))
            }.frame(width:width,height:geo.size.height).clipped()
        }
        .allowsHitTesting(progress>=0.999)
    }
}
extension AnyTransition {
    static func spectrumPageSweep(accent:Color)->AnyTransition {
        .modifier(active:SpectrumPageSweepModifier(progress:0,accent:accent),
                  identity:SpectrumPageSweepModifier(progress:1,accent:accent))
    }
}
struct SpectrumStatsStrip:View {
    let values:[(String,String)]
    var body:some View {
        HStack(spacing:8){
            ForEach(values.indices,id:\.self){i in
                VStack(alignment:.leading,spacing:4){
                    Text(values[i].0).font(.system(size:9,weight:.heavy)).tracking(0.5).foregroundStyle(Color(white:0.27))
                    Text(values[i].1).font(.system(size:26,weight:.heavy)).italic().monospacedDigit().foregroundStyle(Color(red:0.067,green:0.075,blue:0.063)).lineLimit(1).minimumScaleFactor(0.5)
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.leading,8)
                 .overlay(alignment:.leading){Rectangle().fill(Color.black.opacity(0.65)).frame(width:2,height:34)}
            }
        }.padding(12).background(SpectrumSlant(left:0,right:0.12).fill(Color(red:0.941,green:0.937,blue:0.906)))
    }
}

struct SpectrumConditionalItalic:ViewModifier {
    let enabled:Bool
    @ViewBuilder func body(content:Content)->some View {
        if enabled{content.italic()}else{content}
    }
}


// SPECTRUM / Settings controls. Animate a selection, never recreate the card
// or put an animation on the whole settings form.
struct SpectrumSettingsChoice: ViewModifier {
    let selected:Bool
    let accent:Color
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var scale:CGFloat=1
    @State private var shine:CGFloat=0
    @State private var flashing=false
    @State private var animationTask:Task<Void,Never>?
    func body(content:Content)->some View {
        content
            .padding(3)
            .background(SpectrumStyle.surface)
            .overlay {
                Rectangle().strokeBorder(selected ? accent:Color.clear,lineWidth:2)
                    .animation(reduced ? nil:.easeOut(duration:0.20),value:selected)
            }
            .overlay {
                if flashing && !reduced {
                    GeometryReader{geo in
                        LinearGradient(colors:[.clear,.white.opacity(0.10),.white.opacity(0.54),.clear],startPoint:.leading,endPoint:.trailing)
                            .frame(width:max(1,geo.size.width*0.55),height:geo.size.height*1.6)
                            .rotationEffect(.degrees(18))
                            .offset(x:(geo.size.width*1.9)*(shine-0.5),y:-geo.size.height*0.3)
                    }.clipped().allowsHitTesting(false)
                }
            }
            .scaleEffect(scale)
            .onChange(of:selected){active in
                animationTask?.cancel()
                if !active || reduced {scale=1;flashing=false;return}
                var t=Transaction(animation:nil);t.disablesAnimations=true
                withTransaction(t){scale=0.96;shine=0;flashing=true}
                animationTask=Task{@MainActor in
                    try? await Task.sleep(nanoseconds:16_000_000)
                    guard !Task.isCancelled else{return}
                    withAnimation(.easeOut(duration:0.10)){scale=1.055}
                    withAnimation(.easeOut(duration:0.50)){shine=1}
                    try? await Task.sleep(nanoseconds:100_000_000)
                    guard !Task.isCancelled else{return}
                    withAnimation(.spring(response:0.22,dampingFraction:0.66)){scale=1}
                    try? await Task.sleep(nanoseconds:410_000_000)
                    guard !Task.isCancelled else{return}
                    flashing=false
                }
            }
            .onDisappear{animationTask?.cancel();scale=1;flashing=false}
    }
}
struct SpectrumSettingCaption:View {
    let title:String
    let selected:Bool
    let accent:Color
    var large=false
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body:some View {
        HStack(spacing:4){
            Text(title).font(.system(size:large ? 14:10,weight:.bold)).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength:0)
            Image(systemName:"checkmark").font(.caption2.weight(.heavy))
                .opacity(selected ? 1:0).scaleEffect(selected ? 1:0.6)
        }.padding(.horizontal,6).frame(minHeight:large ? 34:28)
            .foregroundStyle(selected ? SpectrumStyle.ink(accent):Color.white)
            .background{
                GeometryReader{geo in
                    SpectrumSlant(left:0,right:0.18).fill(accent)
                        .offset(x:selected ? 0:-geo.size.width)
                }.clipped()
            }.animation(reduced ? nil:.spring(response:0.32,dampingFraction:0.80),value:selected)
    }
}
struct SpectrumSettingsCardModifier:ViewModifier {
    let selected:Bool
    let accent:Color
    let spectrum:Bool
    @ViewBuilder func body(content:Content)->some View {
        if spectrum{content.modifier(SpectrumSettingsChoice(selected:selected,accent:accent))}
        else{content}
    }
}
struct SpectrumToggleStyle:ToggleStyle {
    let accent:Color
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration:Configuration)->some View {
        Button{
            withAnimation(reduced ? nil:.spring(response:0.26,dampingFraction:0.72)){configuration.isOn.toggle()}
        }label:{
            HStack(spacing:10){
                configuration.label.font(.subheadline.weight(.medium)).foregroundStyle(.white)
                Spacer(minLength:8)
                ZStack(alignment:.leading){
                    Rectangle().fill(configuration.isOn ? accent:SpectrumStyle.base)
                    Rectangle().strokeBorder(configuration.isOn ? accent:Color.white.opacity(0.20))
                    Rectangle().fill(configuration.isOn ? SpectrumStyle.ink(accent):Color.white.opacity(0.65))
                        .frame(width:15,height:15).offset(x:configuration.isOn ? 23:4)
                }.frame(width:42,height:23)
                    .animation(reduced ? nil:.spring(response:0.26,dampingFraction:0.70),value:configuration.isOn)
            }.frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
        }.buttonStyle(MenuMotionButtonStyle())
        .disabled(!enabled).opacity(enabled ? 1:0.5)
        .accessibilityValue(configuration.isOn ? "On":"Off")
        .accessibilityAddTraits(configuration.isOn ? .isSelected:[])
    }
}
struct SpectrumHitColorPicker:View {
    @Binding var selection:String
    let accent:Color
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var expanded=false
    private let colors=["White","Theme","Blue","Green","Violet","Gold","Judgment"]
    private func swatch(_ value:String)->some View {
        Group {
            switch value{
            case "Theme":Rectangle().fill(ThemeStyle.current.accent)
            case "Blue":Rectangle().fill(Color(red:0.22,green:0.64,blue:1))
            case "Green":Rectangle().fill(Color(red:0.26,green:0.95,blue:0.55))
            case "Violet":Rectangle().fill(Color(red:0.76,green:0.46,blue:1))
            case "Gold":Rectangle().fill(Color(red:1,green:0.76,blue:0.30))
            case "Judgment":
                HStack(spacing:0){
                    Rectangle().fill(ThemeStyle.perfect);Rectangle().fill(ThemeStyle.great)
                    Rectangle().fill(ThemeStyle.cool);Rectangle().fill(ThemeStyle.miss)
                }
            default:Rectangle().fill(.white)
            }
        }.frame(width:26,height:24).overlay{Rectangle().strokeBorder(.white.opacity(0.25))}
            .accessibilityHidden(true)
    }
    var body:some View {
        VStack(spacing:0){
            Button{
                withAnimation(reduced ? nil:.easeOut(duration:0.29)){expanded.toggle()}
            }label:{
                HStack(spacing:8){
                    Text("Tile hit color").font(.subheadline.weight(.medium))
                    Spacer(minLength:4);swatch(selection)
                    Text(selection).font(.caption.bold()).lineLimit(1)
                    SpectrumIcon(symbol:"chevron.down",size:16).rotationEffect(.degrees(expanded ? 180:0))
                }.foregroundStyle(.white).frame(minHeight:48).contentShape(Rectangle())
            }.buttonStyle(MenuMotionButtonStyle())
            .accessibilityValue(selection).accessibilityHint(expanded ? "Collapse colors":"Show colors")
            if expanded{
                ZStack(alignment:.topLeading){
                    SpectrumStyle.base
                    SpectrumSlant(left:0,right:0.10).fill(accent)
                        .frame(height:44).padding(.horizontal,4)
                        .offset(y:4+44*CGFloat(colors.firstIndex(of:selection) ?? 0))
                        .animation(reduced ? nil:.spring(response:0.31,dampingFraction:0.73),value:selection)
                        .allowsHitTesting(false)
                    VStack(spacing:0){
                        ForEach(colors,id:\.self){value in
                            Button{selection=value}label:{
                                HStack(spacing:10){
                                    swatch(value)
                                    Text(value).font(.subheadline.weight(.semibold))
                                    Spacer(minLength:4)
                                    Image(systemName:"checkmark").font(.caption.bold()).opacity(selection==value ? 1:0)
                                }.foregroundStyle(selection==value ? SpectrumStyle.ink(accent):Color.white)
                                    .padding(.horizontal,12).frame(height:44).contentShape(Rectangle())
                            }.buttonStyle(MenuMotionButtonStyle())
                                .accessibilityAddTraits(selection==value ? .isSelected:[])
                        }
                    }.padding(.vertical,4)
                }.clipped().transition(reduced ? .identity:.opacity.combined(with:.offset(y:-6)))
            }
        }
    }
}

// Local-only playlist artwork. A single downsampled bitmap for larger lists;
// every existing cover participates, with no view per song or network request.
private final class SpectrumPlaylistMosaicCache {
    static let shared=SpectrumPlaylistMosaicCache()
    let cache=NSCache<NSString,UIImage>()
    private init(){cache.countLimit=48;cache.totalCostLimit=16*1024*1024}
}
struct SpectrumPlaylistArtwork:View {
    let tracks:[SavedTrack]
    let size:CGFloat
    let palette:ThemeStyle.Palette
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var mosaic:UIImage?
    @State private var renderedKey=""
    @State private var revision=0
    private var urls:[URL?]{tracks.map{Game.displayCoverURL($0)}}
    private var key:String {
        let c=[palette.accent,palette.accentDeep,palette.panel].flatMap{SpectrumStyle.components($0)}.map{String(Int(($0*255).rounded()))}.joined(separator:",")
        return tracks.map{ $0.fingerprint }.joined(separator:"|")+"|"+urls.map{$0?.path ?? "-"}.joined(separator:"|")+"|"+c+"|"+String(revision)
    }
    private func artwork(_ index:Int,_ side:CGFloat)->some View{
        SongArtwork(track:tracks[index],size:side,cornerRadius:0)
    }
    @ViewBuilder private func smallArtwork(_ index:Int,_ side:CGFloat)->some View{
        if tracks.count==2{
            if index==0{artwork(0,side)}
            else if index==3{artwork(1,side)}
            else if index==1{Rectangle().fill(palette.accent).frame(width:side,height:side)}
            else{Rectangle().fill(palette.accentDeep).frame(width:side,height:side)}
        }else if index<tracks.count{artwork(index,side)}
        else{Rectangle().fill(palette.accent).frame(width:side,height:side)}
    }
    var body:some View{
        let renderKey=key
        ZStack{
            SpectrumStyle.surface
            switch tracks.count{
            case 0:
                SpectrumIcon(symbol:"music.note.list",size:min(size*0.42,36)).foregroundStyle(SpectrumStyle.accent(palette.accent))
            case 1:
                artwork(0,size)
            case 2...4:
                let side=(size-1)/2
                VStack(spacing:1){
                    HStack(spacing:1){smallArtwork(0,side);smallArtwork(1,side)}
                    HStack(spacing:1){smallArtwork(2,side);smallArtwork(3,side)}
                }
            default:
                if let image=(renderedKey==renderKey ? mosaic:nil) ?? SpectrumPlaylistMosaicCache.shared.cache.object(forKey:renderKey as NSString){
                    Image(uiImage:image).resizable().scaledToFill()
                        .transition(.opacity)
                }else{SpectrumIcon(symbol:"music.note.list",size:min(size*0.42,36)).foregroundStyle(SpectrumStyle.accent(palette.accent))}
            }
        }.frame(width:size,height:size).clipped()
            .animation(reduced ? nil:.spring(response:0.30,dampingFraction:0.80),value:tracks.count)
            .accessibilityHidden(true)
            .task(id:renderKey){
                guard tracks.count>4 else{mosaic=nil;renderedKey="";return}
                if let cached=SpectrumPlaylistMosaicCache.shared.cache.object(forKey:renderKey as NSString){mosaic=cached;renderedKey=renderKey;return}
                let sources=urls
                let shades=[UIColor(palette.accent),UIColor(palette.accentDeep),UIColor(palette.panel)]
                let worker=Task.detached(priority:.utility){()->UIImage? in
                    let n=max(1,Int(ceil(sqrt(Double(sources.count)))))
                    let side:CGFloat=384
                    let cell=side/CGFloat(n)
                    let format=UIGraphicsImageRendererFormat();format.scale=1;format.opaque=true
                    let image=UIGraphicsImageRenderer(size:CGSize(width:side,height:side),format:format).image{renderer in
                        shades[2].setFill();renderer.fill(CGRect(x:0,y:0,width:side,height:side))
                        for i in 0..<(n*n){
                            if Task.isCancelled{break}
                            let x=CGFloat(i%n)*cell,y=CGFloat(i/n)*cell
                            let rect=CGRect(x:x,y:y,width:cell,height:cell)
                            autoreleasepool{
                                if i<sources.count,let url=sources[i],let source=CGImageSourceCreateWithURL(url as CFURL,nil),
                                   let thumb=CGImageSourceCreateThumbnailAtIndex(source,0,[
                                     kCGImageSourceCreateThumbnailFromImageAlways:true,
                                     kCGImageSourceCreateThumbnailWithTransform:true,
                                     kCGImageSourceThumbnailMaxPixelSize:max(2,Int(ceil(cell*2)))
                                   ] as CFDictionary){
                                    let image=UIImage(cgImage:thumb)
                                    let factor=max(rect.width/max(1,image.size.width),rect.height/max(1,image.size.height))
                                    let w=image.size.width*factor,h=image.size.height*factor
                                    renderer.cgContext.saveGState();renderer.cgContext.clip(to:rect)
                                    image.draw(in:CGRect(x:rect.midX-w/2,y:rect.midY-h/2,width:w,height:h))
                                    renderer.cgContext.restoreGState()
                                }else{shades[i%2].setFill();renderer.fill(rect)}
                            }
                        }
                    }
                    guard !Task.isCancelled else{return nil}
                    SpectrumPlaylistMosaicCache.shared.cache.setObject(image,forKey:renderKey as NSString,cost:384*384*4)
                    return image
                }
                let result=await withTaskCancellationHandler(operation:{await worker.value},onCancel:{worker.cancel()})
                guard !Task.isCancelled else{return}
                withAnimation(reduced ? nil:.easeOut(duration:0.25)){mosaic=result;renderedKey=renderKey}
            }
            .onReceive(NotificationCenter.default.publisher(for:CoverCache.changed)){event in
                if let path=event.object as? String,urls.contains(where:{$0?.path==path}){
                    // Invalidate all cached composites on a cover edit, not on normal scrolling.
                    SpectrumPlaylistMosaicCache.shared.cache.removeAllObjects();revision+=1
                }
            }
    }
}
struct SpectrumPlaylistRow:View {
    let playlist:SongPlaylist
    let tracks:[SavedTrack]
    let accent:Color
    var selected=false
    var added:Bool?=nil
    var body:some View{
        HStack(spacing:10){
            SpectrumPlaylistArtwork(tracks:tracks,size:62,palette:ThemeStyle.current)
            VStack(alignment:.leading,spacing:4){
                Text(playlist.name).font(.headline.weight(.heavy)).italic().lineLimit(2).foregroundStyle(.white)
                Text("\(playlist.fingerprints.count) tracks").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength:4)
            if let added{
                Image(systemName:added ? "checkmark":"plus").font(.system(size:14,weight:.bold))
                    .foregroundStyle(added ? SpectrumStyle.ink(accent):accent)
                    .frame(width:30,height:30)
                    .background(added ? accent:SpectrumStyle.base)
            }else{
                SpectrumIcon(symbol:"chevron.right",size:16).foregroundStyle(accent)
            }
        }.padding(10).frame(minHeight:82).background(SpectrumStyle.surface)
            .overlay(alignment:.leading){if selected{Rectangle().fill(accent).frame(width:3)}}
            .contentShape(Rectangle())
    }
}


// SPECTRUM shared slider — continuous drag, step snapping and VoiceOver.
struct SpectrumValueSlider:View {
    @Binding var value:Double
    let bounds:ClosedRange<Double>
    var step:Double?=nil
    let accent:Color
    let label:String
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled
    @GestureState private var dragging=false
    private var fraction:CGFloat{CGFloat(max(0,min(1,(value-bounds.lowerBound)/max(0.000001,bounds.upperBound-bounds.lowerBound))))}
    private var ink:Color{SpectrumStyle.accent(accent)}
    private func set(_ raw:Double){
        let snapped=step.map{bounds.lowerBound+((raw-bounds.lowerBound)/$0).rounded()*$0} ?? raw
        value=min(bounds.upperBound,max(bounds.lowerBound,snapped))
    }
    private var custom:some View{
        GeometryReader{geo in
            let travel=max(1,geo.size.width-20)
            ZStack(alignment:.leading){
                Rectangle().fill(SpectrumStyle.base).frame(height:6).padding(.horizontal,10)
                Rectangle().fill(ink).frame(width:travel*fraction,height:6).offset(x:10)
                SpectrumSlant(left:0.15,right:0.15).fill(ink)
                    .frame(width:20,height:22)
                    .overlay{Rectangle().fill(SpectrumStyle.ink(ink)).frame(width:2,height:10)}
                    .scaleEffect(dragging && !reduced ? 1.16:1)
                    .offset(x:travel*fraction)
                    .animation(reduced ? nil:.spring(response:0.25,dampingFraction:0.69),value:dragging)
            }.frame(maxHeight:.infinity).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0).updating($dragging){_,state,_ in state=true}
                    .onChanged{gesture in
                        guard enabled else{return}
                        let t=Double(max(0,min(1,(gesture.location.x-10)/travel)))
                        set(bounds.lowerBound+t*(bounds.upperBound-bounds.lowerBound))
                    })
        }.frame(height:44).opacity(enabled ? 1:0.42)
            .accessibilityElement(children:.ignore).accessibilityLabel(label)
            .accessibilityValue(String(format:"%.2f",value))
            .accessibilityAdjustableAction{direction in
                guard enabled else{return}
                let delta=step ?? (bounds.upperBound-bounds.lowerBound)/20
                switch direction{case .increment:set(value+delta);case .decrement:set(value-delta);@unknown default:break}
            }
    }
    @ViewBuilder var body:some View{
        if SpectrumStyle.enabled{custom}
        else if let step{Slider(value:$value,in:bounds,step:step)}
        else{Slider(value:$value,in:bounds)}
    }
}
struct SpectrumPageHeader:View{
    let title:String
    let accent:Color
    let back:()->Void
    var body:some View{
        HStack(spacing:12){
            Button(action:back){SpectrumIcon(symbol:"chevron.left",size:20).foregroundStyle(accent).frame(width:44,height:44).background(SpectrumStyle.surface)}
                .buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Back")
            VStack(alignment:.leading,spacing:4){
                Text("MAGIC TILES / SPECTRUM").font(.caption2.bold()).tracking(1).foregroundStyle(.secondary)
                Text(title.uppercased()).font(.custom("AvenirNext-Heavy",size:26)).italic().lineLimit(2).foregroundStyle(.white)
            };Spacer(minLength:0)
        }.padding(.horizontal,16).padding(.vertical,8).background(SpectrumStyle.base)
    }
}
struct SpectrumSettingsDestination<Content:View>:View{
    let title:String
    @ObservedObject var game:Game
    let content:Content
    @AppStorage("MT.theme") private var theme="Classic"
    @AppStorage("MT.customThemeRevision") private var customThemeRevision=0
    @Environment(\.dismiss) private var dismiss
    private var accent:Color{SpectrumStyle.accent(game.menuPalette(for:theme).accent)}
    var body:some View{
        VStack(spacing:0){
            SpectrumPageHeader(title:title,accent:accent,back:{dismiss()})
            content
        }.background(SpectrumStyle.base.ignoresSafeArea()).toolbar(.hidden,for:.navigationBar)
            .onChange(of:customThemeRevision){_ in}
    }
}
struct SpectrumEditorPicker:View{
    let title:String
    @Binding var selection:String
    let options:[(String,String)]
    let accent:Color
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var expanded=false
    var body:some View{
        VStack(spacing:0){
            Button{withAnimation(reduced ? nil:.easeOut(duration:0.24)){expanded.toggle()}}label:{
                HStack(spacing:8){
                    Text(title).font(.subheadline.bold()).foregroundStyle(.white)
                    Spacer(minLength:4)
                    Text(options.first(where:{$0.1==selection})?.0 ?? selection).font(.caption.bold()).lineLimit(1).foregroundStyle(accent)
                    SpectrumIcon(symbol:"chevron.down",size:16).rotationEffect(.degrees(expanded ? 180:0)).foregroundStyle(accent)
                }.padding(12).frame(minHeight:48).background(SpectrumStyle.base)
            }.buttonStyle(MenuMotionButtonStyle())
            if expanded{
                VStack(spacing:2){
                    ForEach(options.indices,id:\.self){i in
                        let option=options[i],chosen=option.1==selection
                        Button{withAnimation(reduced ? nil:.spring(response:0.25,dampingFraction:0.76)){selection=option.1;expanded=false}}label:{
                            HStack{
                                Text(option.0).font(.subheadline.weight(.semibold))
                                Spacer();if chosen{SpectrumIcon(symbol:"checkmark",size:16)}
                            }.foregroundStyle(chosen ? SpectrumStyle.ink(accent):Color.white)
                                .padding(.horizontal,12).frame(minHeight:44)
                                .background{SpectrumSlant(left:0,right:chosen ? 0.12:0).fill(chosen ? accent:SpectrumStyle.surface)}
                        }.buttonStyle(MenuMotionButtonStyle()).accessibilityAddTraits(chosen ? .isSelected:[])
                    }
                }.padding(4).background(SpectrumStyle.base).transition(.opacity.combined(with:.offset(y:-4)))
            }
        }
    }
}


struct SpectrumToolbarIcon:View {
    let symbol:String
    let accent:Color
    var size:CGFloat=23
    var body:some View {
        SpectrumIcon(symbol:symbol,size:size)
            .foregroundStyle(accent).frame(width:44,height:44)
            .background(SpectrumStyle.base)
            .overlay{Rectangle().strokeBorder(accent.opacity(0.35),lineWidth:1).allowsHitTesting(false)}
            .contentShape(Rectangle())
    }
}
struct SpectrumDisclosureStyle:DisclosureGroupStyle {
    let symbol:String
    let accent:Color
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration:Configuration)->some View {
        VStack(spacing:0){
            Button{
                withAnimation(reduced ? nil:.spring(response:0.28,dampingFraction:0.78)){
                    configuration.isExpanded.toggle()
                }
            }label:{
                HStack(spacing:10){
                    SpectrumIcon(symbol:symbol,size:20).foregroundStyle(accent)
                        .frame(width:36,height:36).background(SpectrumStyle.base)
                    configuration.label.font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    Spacer(minLength:4)
                    SpectrumIcon(symbol:"chevron.down",size:16).foregroundStyle(accent)
                        .rotationEffect(.degrees(configuration.isExpanded ? 180:0))
                }.padding(10).frame(minHeight:60).background(SpectrumStyle.surface).contentShape(Rectangle())
            }.buttonStyle(MenuMotionButtonStyle())
                .accessibilityValue(configuration.isExpanded ? "Expanded":"Collapsed")
            if configuration.isExpanded{
                configuration.content.padding(10).frame(maxWidth:.infinity,alignment:.leading)
                    .background(SpectrumStyle.surface)
                    .transition(.opacity.combined(with:.offset(y:-4)))
            }
        }
    }
}


struct SpectrumActionLabel:View{
    let title:String
    let icon:String
    let accent:Color
    var primary=false
    var body:some View{
        HStack(spacing:8){
            if !icon.isEmpty{SpectrumIcon(symbol:icon,size:18)}
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(2)
            Spacer(minLength:2)
            SpectrumIcon(symbol:"chevron.right",size:15)
        }.foregroundStyle(primary ? SpectrumStyle.ink(accent):Color.white)
            .padding(.horizontal,12).frame(minHeight:48)
            .background{SpectrumSlant(left:0,right:primary ? 0.12:0).fill(primary ? accent:SpectrumStyle.surface)}
            .contentShape(Rectangle())
    }
}
struct SpectrumPanelStyle:ViewModifier{
    var radius:CGFloat=12
    @ViewBuilder func body(content:Content)->some View{
        if SpectrumStyle.enabled{content.background(SpectrumStyle.surface)}
        else{content.referenceCard(radius)}
    }
}
struct SpectrumChoiceList:View{
    let options:[String]
    let selected:Int
    let accent:Color
    let action:(Int)->Void
    var body:some View{
        VStack(spacing:2){
            ForEach(options.indices,id:\.self){i in
                Button{action(i)}label:{
                    HStack{
                        Text(options[i]).font(.subheadline.weight(.semibold))
                        Spacer()
                        if i==selected{SpectrumIcon(symbol:"checkmark",size:16)}
                    }.foregroundStyle(i==selected ? SpectrumStyle.ink(accent):Color.white)
                        .padding(.horizontal,12).frame(minHeight:44)
                        .background{SpectrumSlant(left:0,right:i==selected ? 0.12:0).fill(i==selected ? accent:SpectrumStyle.surface)}
                }.buttonStyle(MenuMotionButtonStyle()).accessibilityAddTraits(i==selected ? .isSelected:[])
            }
        }.padding(4).background(SpectrumStyle.base)
    }
}
