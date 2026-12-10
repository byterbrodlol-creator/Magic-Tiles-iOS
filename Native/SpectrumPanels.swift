import ImageIO
import SwiftUI
import UIKit
import QuartzCore
import UIKit.UIGestureRecognizerSubclass

struct SpectrumLabel:View {
    let title:String
    let symbol:String
    var size:CGFloat=16
    var body:some View{
        HStack(spacing:6){
            SpectrumIcon(symbol:symbol,size:size)
            Text(L10n.text(title))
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
                Text(L10n.text(heading)).font(.caption2.bold()).tracking(0.9)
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
struct SpectrumMatchPanel:View {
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
            Text(L10n.text(label)).font(.system(size:9,weight:.heavy)).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.system(size:22,weight:.heavy)).italic().monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(.leading,7)
         .overlay(alignment:.leading){Rectangle().fill(.white.opacity(0.24)).frame(width:2,height:32)}
    }
    private func secondary(_ label:String,_ icon:String,_ action:@escaping ()->Void)->some View{
        Button{perform(action)}label:{
            HStack{Text(L10n.text(label)).font(.subheadline.bold());Spacer();Image(systemName:icon)}
                .padding(.horizontal,13).frame(minHeight:46).overlay{Rectangle().strokeBorder(.white.opacity(0.25))}
        }.buttonStyle(MenuMotionButtonStyle())
    }
    var body:some View{
        VStack(alignment:.leading,spacing:8){
            HStack{Text(L10n.text(paused ? "MATCH / ON HOLD":"MATCH / INTERRUPTED"));Spacer();Text(L10n.notice(stage))}.font(.caption2.bold()).tracking(1.3).foregroundStyle(.secondary)
            Text(paused ? L10n.text("PAUSED."):L10n.text("GAME OVER.")).font(.system(size:38,weight:.heavy)).italic().lineLimit(1).minimumScaleFactor(0.65)
            HStack(spacing:10){
                if let track {SongArtwork(track:track,size:57,cornerRadius:0).padding(3).overlay{SpectrumCoverBorder(accent:accent,radius:0)}}
                VStack(alignment:.leading,spacing:5){
                    Text(title.uppercased()).font(.system(size:17,weight:.heavy)).italic().lineLimit(2)
                    Text((track.map(L10n.artist) ?? "")+" · "+L10n.text(mode)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.padding(10).background{SpectrumBannerPaint(palette:ThemeStyle.current,number:"")}
            VStack(alignment:.leading,spacing:4){
                Text(paused ? L10n.text("CURRENT SCORE"):L10n.text("YOUR SCORE")).font(.caption2.bold()).tracking(1.1)
                RollingNumber(value:score,size:48,grouped:true,animateEntry:!paused).italic()
                if newRecord{Text("NEW BEST").font(.caption2.bold()).tracking(1).padding(5).background(accent).foregroundStyle(SpectrumStyle.ink(accent))}
            }.frame(maxWidth:.infinity,alignment:.leading).padding(13).foregroundStyle(.black)
             .background(SpectrumSlant(left:0,right:0.10).fill(Color(white:0.94)))
            SpectrumMedals(stars:stars,crowns:crowns)
            if paused{
                HStack{Text("LAP PROGRESS");Spacer();Text(L10n.format("%lld%%", Int64(Int(progress*100))))}.font(.caption2.bold())
                GeometryReader{g in Rectangle().fill(accent).frame(width:g.size.width*CGFloat(max(0,min(1,progress))))}.frame(height:3).background(.white.opacity(0.15))
            }else{
                HStack(spacing:5){
                    metric("BEST SCORE",best.formatted(.number.locale(L10n.locale)))
                    metric("MAX COMBO",(record?.maxCombo ?? 0).formatted(.number.locale(L10n.locale)))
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
                    Text(L10n.text(values[i].0)).font(.system(size:9,weight:.heavy)).tracking(0.5).foregroundStyle(Color(white:0.27))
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
