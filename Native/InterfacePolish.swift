import SwiftUI
import UIKit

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
                            let a=0.28*pow(1-t,1.3)
                            if reduced{ctx.fill(Path(CGRect(origin:.zero,size:size)),with:.color(color.opacity(a)))}
                            else{
                                let radius=max(1,CGFloat(1-pow(1-t,2))*hypot(size.width,size.height))
                                let r=CGRect(x:wave.point.x-radius,y:wave.point.y-radius,width:radius*2,height:radius*2)
                                ctx.fill(Path(ellipseIn:r),with:.radialGradient(Gradient(colors:[color.opacity(a),color.opacity(a*0.65),.clear]),center:wave.point,startRadius:0,endRadius:radius))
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
    func makeBody(configuration:Configuration)->some View {RippleButtonBody(configuration:configuration,radius:radius)}
}
private struct RippleButtonBody:View {
    let configuration:ButtonStyle.Configuration
    let radius:CGFloat
    @Environment(\.accessibilityReduceMotion) var reduced
    @State private var waves:[PressWave]=[]
    @State private var touch:CGPoint?
    var body:some View {
        configuration.label.overlay{
            GeometryReader{geo in
                RippleLayer(waves:waves,color:ThemeStyle.accent(GamePreferences.theme),reduced:reduced)
                    .onChange(of:configuration.isPressed){pressed in
                        if pressed{
                            let wave=PressWave(point:touch ?? CGPoint(x:geo.size.width/2,y:geo.size.height/2),time:Date())
                            waves.append(wave);if waves.count>6{waves.removeFirst()}
                            DispatchQueue.main.asyncAfter(deadline:.now()+0.5){waves.removeAll{$0.id==wave.id}}
                        }else{touch=nil}
                    }
            }.clipShape(RoundedRectangle(cornerRadius:radius)).allowsHitTesting(false)
        }.simultaneousGesture(DragGesture(minimumDistance:0).onChanged{v in if touch==nil{touch=v.startLocation}}.onEnded{_ in touch=nil})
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
    let continueGame:()->Void
    let retry:()->Void
    let quit:()->Void
    private var accent:Color{ThemeStyle.accent(GamePreferences.theme)}
    private var muted:Color{Color.white.opacity(0.68)}
    var body:some View{
        VStack(spacing:13){
            HStack(alignment:.top,spacing:15){
                if let track=track{SongArtwork(track:track,size:94)}
                else{RoundedRectangle(cornerRadius:9).fill(accent.opacity(0.16)).frame(width:94,height:94).overlay{Image(systemName:"music.note").font(.largeTitle)}}
                VStack(alignment:.leading,spacing:10){
                    Text(title).font(.system(size:20,weight:.bold)).lineLimit(2)
                    Text(mode.uppercased()).font(.system(size:12,weight:.heavy)).tracking(1).padding(.horizontal,11).padding(.vertical,6).background(accent.opacity(0.27),in:RoundedRectangle(cornerRadius:6))
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            VStack(spacing:1){
                Text("SCORE").font(.system(size:13,weight:.heavy)).tracking(1).foregroundStyle(muted)
                RollingNumber(value:score,size:57,grouped:true,animateEntry:true)
                Text(String(format:"%.1f%% ACCURACY",record?.accuracy ?? 0)).font(.system(size:17,weight:.bold)).foregroundStyle(muted)
            }
            HStack(spacing:13){ForEach(0..<6){i in MedalMark(crown:i>=3,earned:i<3 ? i<(record?.stars ?? 0):i-3<(record?.crowns ?? 0),size:24)}}
            Divider()
            HStack(spacing:0){
                metric("PERFECT",record?.perfect ?? 0,.yellow);line
                metric("GREAT",record?.great ?? 0,accent);line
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
                Button(action:continueGame){
                    VStack(spacing:4){
                        Label("CONTINUE",systemImage:"play.fill").font(.system(size:21,weight:.heavy))
                        Text("2s shield · Score resets to 0").font(.caption.bold()).foregroundStyle(.black.opacity(0.66))
                    }.frame(maxWidth:.infinity).padding(.vertical,15).foregroundStyle(.black).background(Color(red:0.93,green:0.94,blue:0.97),in:RoundedRectangle(cornerRadius:8))
                }.buttonStyle(RippleButtonStyle(radius:8))
                Button(action:retry){
                    Label("RETRY",systemImage:"arrow.clockwise").font(.system(size:18,weight:.heavy)).frame(maxWidth:.infinity).padding(.vertical,13).overlay(RoundedRectangle(cornerRadius:8).strokeBorder(.white.opacity(0.38),lineWidth:1))
                }.buttonStyle(RippleButtonStyle(radius:8))
                Button(action:quit){Text("QUIT").font(.system(size:15,weight:.heavy)).tracking(1).foregroundStyle(muted).frame(maxWidth:.infinity).padding(.vertical,5)}.buttonStyle(RippleButtonStyle(radius:8))
            }
        }.padding(17).foregroundStyle(.white).background(Color(red:0.065,green:0.065,blue:0.09).opacity(0.94),in:RoundedRectangle(cornerRadius:13))
        .overlay(RoundedRectangle(cornerRadius:13).strokeBorder(.white.opacity(0.38),lineWidth:1))
    }
    var line:some View{Rectangle().fill(.white.opacity(0.12)).frame(width:1,height:40)}
    func metric(_ name:String,_ value:Int,_ color:Color)->some View{
        VStack(spacing:4){RollingNumber(value:value,size:22,animateEntry:true);Text(name).font(.system(size:9,weight:.heavy)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.75)}.frame(maxWidth:.infinity)
    }
}
