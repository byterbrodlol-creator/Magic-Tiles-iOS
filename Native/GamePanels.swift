import ImageIO
import SwiftUI
import UIKit
import QuartzCore
import UIKit.UIGestureRecognizerSubclass

struct AddSongPlaylist:View {
    @Environment(\.musicAppearance) private var skin
    @ObservedObject var game:Game
    let track:SavedTrack
    var playerContext = false
    @Environment(\.dismiss) var dismiss
    private var accent:Color{SpectrumStyle.accent(ThemeStyle.current.accent)}
    @ViewBuilder var body:some View{
        if playerContext {
            NavigationStack {
                ScrollView {
                    PlaylistDirectory(game: game, accent: skin.apple ? MusicAppearance.tint : accent, adding: track) { id in
                        if !game.playlists.contains(where: { $0.id == id && $0.fingerprints.contains(track.fingerprint) }) {
                            game.togglePlaylistTrack(id, track.fingerprint)
                        }
                        dismiss()
                    }.id(game.accountOwner).padding(.horizontal, 16)
                }.navigationTitle(L10n.text("Add to playlist")).navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L10n.text("Done")) { dismiss() } } }
            }.tint(skin.apple ? MusicAppearance.tint : accent).preferredColorScheme(.dark)
        } else if SpectrumStyle.enabled && !skin.apple{
            ScrollView{
                LazyVStack(alignment:.leading,spacing:8){
                    HStack(spacing:12){
                        Button{dismiss()}label:{SpectrumIcon(symbol:"chevron.left",size:20).frame(width:44,height:44).background(SpectrumStyle.surface)}.buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Back")
                        VStack(alignment:.leading,spacing:5){
                            Text("MAGIC TILES / SPECTRUM").font(.caption2.bold()).tracking(1).foregroundStyle(.secondary)
                            Text("ADD TO PLAYLIST").font(L10n.font("AvenirNext-Heavy", size: 26)).italic()
                        };Spacer(minLength:0)
                    }.padding(.bottom,8)
                    HStack(spacing:12){
                        VStack(alignment:.leading,spacing:5){
                            Text("SELECTED TRACK").font(.caption2.bold()).foregroundStyle(accent)
                            Text(track.displayTitle.uppercased()).font(L10n.font("AvenirNext-Heavy", size: 23)).italic().lineLimit(3)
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
        }.tint(skin.apple ? MusicAppearance.tint : ThemeStyle.accent(GamePreferences.theme))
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
                    Text(L10n.text(mode).uppercased()).font(.system(size:12,weight:.heavy)).tracking(1).padding(.horizontal,11).padding(.vertical,6).background(accent.opacity(0.27),in:RoundedRectangle(cornerRadius:6))
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            VStack(spacing:1){
                Text("SCORE").font(.system(size:13,weight:.heavy)).tracking(1).foregroundStyle(muted)
                RollingNumber(value:score,size:44,grouped:true,animateEntry:true)
                    .overlay{if newRecord && !reduced{RecordConfetti().allowsHitTesting(false).accessibilityHidden(true)}}
                if newRecord{Text("NEW BEST").font(.caption.bold()).tracking(1).foregroundStyle(ThemeStyle.medal)}
                Text(L10n.format("%.1f%% ACCURACY", record?.accuracy ?? 0)).font(.system(size:14,weight:.bold)).foregroundStyle(muted)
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
                    Label(L10n.format("%.2f× max speed", record?.maxRate ?? 1),systemImage:"bolt.fill")
                    Label(L10n.format("%.0f s", record?.seconds ?? 0),systemImage:"clock")
                    if let r=record,r.timingCount>0{Label(L10n.format("Mean timing %+.0f ms", r.timingSum/Double(r.timingCount)),systemImage:"waveform")}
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
        VStack(spacing:4){RollingNumber(value:value,size:18,animateEntry:true);Text(L10n.text(name)).font(.system(size:9,weight:.heavy)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.75)}.frame(maxWidth:.infinity)
    }
}

struct ReferenceCard:ViewModifier {
    @Environment(\.musicAppearance) private var skin
    @AppStorage("MT.theme") private var theme="Classic"
    var radius:CGFloat=13
    func body(content:Content)->some View {
        if skin.apple { content.musicPanel(skin, radius: radius) }
        else { content.background(ThemeStyle.card(theme),in:RoundedRectangle(cornerRadius:radius))
            .overlay{RoundedRectangle(cornerRadius:radius).strokeBorder(.white.opacity(0.10),lineWidth:1).allowsHitTesting(false)} }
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
    @StateObject private var motion=MotionLifetime()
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
        .accessibilityElement(children:.ignore).accessibilityLabel(Text(L10n.text(title)))
        .onChange(of:selected){v in
            if v && !reduced {
                let start=Date();began=start
                motion.after(1.8){if began==start{began=nil}}
            }else{motion.cancelAll();began=nil}
        }
        .onDisappear{motion.cancelAll();began=nil}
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
        .accessibilityElement(children:.ignore).accessibilityLabel(Text(L10n.text(title)))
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
struct RecordConfetti:View {
    @State private var began:Date?
    @StateObject private var motion=MotionLifetime()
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
            motion.after(1.65){began=nil}
        }.onDisappear{motion.cancelAll();began=nil}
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
                    Text(L10n.text(mode).uppercased()).font(.caption2.bold()).foregroundStyle(.secondary)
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
                Text(L10n.format("%lld%%", Int64(Int(progress*100)))).font(.headline.monospacedDigit()).foregroundStyle(palette.accent)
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
        }.foregroundStyle(.white).accessibilityElement(children:.ignore).accessibilityLabel(L10n.count("Resuming in %lld seconds", max(1,Int(ceil(remaining)))))
    }
}


// Semantic color is a paint attribute, independent of the animation clock.
struct StageTransitionPanel:View{
    let lap:Int
    let rate:Double
    let remaining:Double
    @ViewBuilder var body:some View{
        if SpectrumStyle.enabled {
            VStack(alignment:.leading,spacing:12){
                Text("MATCH / MILESTONE").font(.caption2.bold()).tracking(1.4)
                Text(lap==1 ? L10n.text("TRACK CLEARED."):L10n.text("ALL CROWNS COLLECTED.")).font(.system(size:32,weight:.heavy)).italic().fixedSize(horizontal:false,vertical:true)
                SpectrumMedals(stars:3,crowns:lap==1 ? 0:3,heading:"MEDALS / THIS RUN",size:30)
                HStack{
                    Text(lap==1 ? L10n.text("CROWN STAGE"):L10n.text("ENDLESS MODE ∞")).font(.headline.weight(.heavy)).italic()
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
            Text(lap==1 ? L10n.text("CROWN MODE"):L10n.text("ENDLESS MODE"))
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
