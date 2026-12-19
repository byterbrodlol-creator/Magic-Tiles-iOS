import ImageIO
import SwiftUI
import UIKit
import QuartzCore
import UIKit.UIGestureRecognizerSubclass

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
                                Text(L10n.text(labels[i])).font(.system(size:12,weight:.bold)).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.75)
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
                                    Text(L10n.text(title)).font(.system(size:21,weight:.heavy)).italic().lineLimit(1).minimumScaleFactor(0.7)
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
            .accessibilityLabel(L10n.text(title))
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
    @StateObject private var motion=MotionLifetime()
    func body(content:Content)->some View {
        content.scaleEffect(scale)
            .onChange(of:trigger){value in
                motion.cancelAll()
                guard value != nil,!reduced else{scale=1;return}
                withAnimation(.easeOut(duration:0.08)){scale=1.065}
                motion.run{
                    guard await MotionLifetime.wait(0.08) else{return}
                    withAnimation(.spring(response:0.20,dampingFraction:0.63)){scale=1}
                }
            }.onDisappear{motion.cancelAll();scale=1}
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
    var cloud:CloudProgress? = nil
    var retry = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var value:Double{cloud?.fraction ?? (fraction.isFinite ? min(1,max(0,fraction)):0)}
    var body:some View {
        ZStack{
            if loading{
                GeometryReader{geo in
                    ZStack(alignment:.leading){
                        SpectrumStyle.surface
                        if engine != nil || cloud?.fraction != nil{
                            SpectrumProgressFill(accent:accent,fraction:value)
                                .animation(reduced ? nil:.linear(duration:0.10),value:value)
                        }
                        HStack(spacing:7){
                            if cloud != nil {
                                Image(systemName:"icloud.and.arrow.down").font(.title3.bold()).foregroundStyle(accent).frame(width:25,height:25)
                            } else if let engine { EngineArtwork(engine:engine).frame(width:25,height:25) }
                            VStack(alignment:.leading,spacing:3){
                                Text(cloud == nil ? (engine?.title.uppercased() ?? L10n.text("IMPORT")) : L10n.text("CLOUD CACHE")).font(.caption.bold()).tracking(1).foregroundStyle(accent)
                                Text(L10n.notice(status)).font(.caption2).foregroundStyle(.white).lineLimit(2)
                            }.frame(maxWidth:.infinity,alignment:.leading)
                            if engine != nil || cloud?.fraction != nil{Text(L10n.format("%lld%%", Int64(Int(value*100)))).font(.headline.monospacedDigit()).foregroundStyle(.white)}
                            else{ProgressView().tint(accent)}
                        }.padding(.horizontal,12)
                    }
                }.accessibilityElement(children:.combine).accessibilityLabel("Preparing song: "+status)
            }else{
                Button(action:action){
                    SpectrumReadyLabel(title:retry ? "RETRY" : "PLAY",accent:accent,animateOnAppear:playable && !retry,trigger:trigger)
                }.buttonStyle(.plain).disabled(!playable && !retry).opacity(playable || retry ? 1:0.35)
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

/// Reuses the Spectrum slant and accent rail. With no measurement available,
/// a moving segment indicates activity, never percentage complete.
struct SpectrumTransferRail: View {
    let accent: Color
    var fraction: Double? = nil
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scene

    var body: some View {
        GeometryReader { geo in
            let measurement = fraction.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }
            ZStack(alignment: .leading) {
                Rectangle().fill(accent.opacity(0.13))
                if let measurement {
                    Rectangle().fill(accent)
                        .frame(width: geo.size.width * CGFloat(measurement))
                        .animation(reduced ? nil : SpectrumStyle.motion(0.28), value: measurement)
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduced || scene != .active)) { context in
                        let progress = reduced ? 0.5 : context.date.timeIntervalSinceReferenceDate
                            .truncatingRemainder(dividingBy: 1.72) / 1.72
                        let width = geo.size.width * 0.40
                        // The gradient reaches zero alpha at either edge. The
                        // time phase wraps only while the whole band is offscreen.
                        SpectrumSlant(left: 0.4, right: 0.4)
                            .fill(LinearGradient(stops: [
                                .init(color: accent.opacity(0), location: 0),
                                .init(color: accent.opacity(0.45), location: 0.28),
                                .init(color: accent, location: 0.58),
                                .init(color: accent.opacity(0), location: 1)
                            ], startPoint: .leading, endPoint: .trailing))
                            .frame(width: width)
                            .offset(x: (geo.size.width + width) * CGFloat(progress) - width)
                    }
                }
            }.clipped()
        }
        .frame(height: 4)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
