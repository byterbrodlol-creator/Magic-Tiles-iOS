import SwiftUI
import UniformTypeIdentifiers
import QuartzCore

struct MultiplayerHUD: View {
    @ObservedObject var client: MultiplayerClient
    let game: Game
    @AppStorage("MT.theme") private var theme="Classic"
    @State private var leaveMatch=false
    var body: some View {
        VStack(spacing:10) {
            if let room=client.room,let song=room.song {
                let scoreMode=song.mode != .accuracy
                let ordered=room.members.sorted {
                    if scoreMode { return $0.stats.score>$1.stats.score }
                    return $0.stats.accuracy(song.count)>$1.stats.accuracy(song.count)
                }
                if song.mode == .ensemble {
                    let teamScore=room.members.reduce(0){$0+$1.stats.score}
                    let teamCombo=room.members.reduce(0){$0+$1.stats.perfect+$1.stats.great+$1.stats.cool}
                    Text(L10n.format("TEAM %lld · %lld COMBO", Int64(teamScore), Int64(teamCombo))).font(.caption.bold()).monospacedDigit().padding(6).background(ThemeStyle.panel(theme),in:Capsule())
                    Text(song.role(client.id).map(L10n.part) ?? L10n.text("Ensemble")).font(.caption.bold()).foregroundStyle(ThemeStyle.accent(theme))
                }
                HStack(spacing:6) {
                    ForEach(ordered.filter{$0.id != client.id}) { member in
                        HStack(spacing:4) {
                            if song.mode != .ensemble && member.id==ordered.first?.id{Image(systemName:"crown.fill").foregroundStyle(ThemeStyle.accent(theme))}
                            else{ProfileAvatar(symbol:member.avatar,jpeg:member.avatarJpeg,size:16,nickname:member.name,accountID:member.id)}
                            Text(member.name).lineLimit(1)
                            Text(member.stats.state=="eliminated" ? L10n.text("OUT"):
                                 scoreMode ? member.stats.score.formatted(.number.locale(L10n.locale)):
                                 member.stats.accuracy(song.noteCount(member.id)).formatted(.percent.precision(.fractionLength(0)).locale(L10n.locale)))
                                .bold().monospacedDigit()
                        }.font(.caption2).padding(6).background(ThemeStyle.panel(theme),in:Capsule())
                    }
                    Button { leaveMatch=true } label: {
                        Image(systemName:"rectangle.portrait.and.arrow.right").padding(6)
                    }.background(ThemeStyle.panel(theme),in:Capsule()).accessibilityLabel("Leave match")
                }
                if !client.connected {
                    Text("Reconnecting…").font(.caption.bold()).padding(6)
                        .background(ThemeStyle.panel(theme),in:Capsule()).allowsHitTesting(false)
                }
            }
            GameFrameView(updates:game.frameUpdates){
                if game.clock < -0.05 {
                    Text("\(max(1,Int(ceil(-game.clock))))").font(.system(size:44,weight:.heavy,design:.rounded))
                        .monospacedDigit().padding(10).background(ThemeStyle.panel(theme),in:Circle())
                        .allowsHitTesting(false).accessibilityLabel(L10n.count("Starting in %lld seconds", max(1,Int(ceil(-game.clock)))))
                }
            }
            if game.multiplayerContinuePending {
                Button("Continue −50") { game.continueMultiplayer() }
                    .font(.headline).buttonStyle(.borderedProminent).controlSize(.large)
            }
        }.confirmationDialog("Leave this match?",isPresented:$leaveMatch,titleVisibility:.visible) {
            Button("Leave Room",role:.destructive,action:client.leave)
        } message: { if client.host { Text("Leaving as host closes the room.") } }
    }
}


// Indeterminate connection motion: no artificial completion percentage.
struct SpectrumConnectionSweep:View{
    let accent:Color
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    var body:some View{
        TimelineView(.animation(minimumInterval:1.0/30,paused:reduced || phase != .active)){timeline in
            GeometryReader{geo in
                let width=geo.size.width
                let t=reduced ? 0.5:timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:1.2)/1.2
                ZStack(alignment:.leading){
                    Rectangle().fill(SpectrumStyle.base)
                    SpectrumSlant(left:0.14,right:0.14).fill(accent.opacity(0.35))
                        .frame(width:width*0.42).offset(x:width*CGFloat(t*1.42-0.42))
                    SpectrumSlant(left:0.14,right:0.14).fill(accent)
                        .frame(width:width*0.24).offset(x:width*CGFloat(t*1.42-0.30))
                }.clipped()
            }
        }.frame(height:12).accessibilityLabel("Connecting")
    }
}


// Results use actual per-player progress/accuracy, score, server rank and Ensemble roles.
enum SpectrumMatchMetric{
    static func value(_ member:MPMember,song:MPSong)->Double{
        switch song.mode{
        case .accuracy:return member.stats.accuracy(song.noteCount(member.id))
        case .survival:return min(1,max(0,member.stats.progress))
        case .score,.ensemble:return Double(member.stats.score)
        }
    }
    static func format(_ value:Double,percent:Bool)->String{
        percent ? value.formatted(.percent.precision(.fractionLength(1)).locale(L10n.locale)):Int(value.rounded()).formatted(.number.locale(L10n.locale))
    }
}
private struct SpectrumMatchAnimatedText:View,Animatable{
    var value:Double
    let percent:Bool
    let size:CGFloat
    var animatableData:Double{get{value}set{value=newValue}}
    var body:some View{
        Text(SpectrumMatchMetric.format(value,percent:percent))
            .font(.system(size:size,weight:.heavy)).italic().monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.5)
    }
}
struct SpectrumMatchCount:View{
    let value:Double
    let percent:Bool
    let size:CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var shown=false
    var body:some View{
        SpectrumMatchAnimatedText(value:shown || reduced ? value:0,percent:percent,size:size)
            .accessibilityLabel(SpectrumMatchMetric.format(value,percent:percent))
            .onAppear{
                if reduced{shown=true}
                else{withAnimation(.easeOut(duration:0.65)){shown=true}}
            }
    }
}
struct SpectrumMatchMemberCard:View{
    let member:MPMember
    let song:MPSong
    let appearance:ProfileAppearance
    let palette:ThemeStyle.Palette
    let matchAccent:Color
    let mine:Bool
    let index:Int
    let paused:Bool
    let avatarHidden:Bool
    let action:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var appeared=false
    private var team:Bool{song.mode == .ensemble}
    private var winner:Bool{!team && member.rank==1 && member.stats.state != "left"}
    private var ink:Color{SpectrumStyle.accent(appearance.accent(palette))}
    private var percent:Bool{song.mode == .accuracy || song.mode == .survival}
    private var detail:String{
        if team{return song.role(member.id).map(L10n.part) ?? "Part"}
        if song.mode == .survival{
            switch member.stats.state{
            case "finished":return "Finished"
            case "eliminated":return "Eliminated"
            case "left":return "Left match"
            default:return member.stats.state.capitalized
            }
        }
        if winner{return "WINNER"}
        return L10n.format("%@ accuracy", member.stats.accuracy(song.noteCount(member.id)).formatted(.percent.precision(.fractionLength(1)).locale(L10n.locale)))
    }
    private var portrait:some View{
        ProfileAvatar(symbol:member.avatar,jpeg:member.avatarJpeg,size:42,nickname:member.name,accountID:member.id)
            .background(GeometryReader{geo in Color.clear.preference(key:AvatarAnchorKey.self,value:mine ? geo.frame(in:.global):.zero)})
            .padding(3).overlay{Circle().strokeBorder(ink,lineWidth:1.5)}
            .opacity(avatarHidden ? 0:1)
    }
    private var identity:some View{
        VStack(alignment:.leading,spacing:5){
            HStack(spacing:4){
                Text(member.name).font(.subheadline.weight(.heavy)).foregroundStyle(.white).lineLimit(1)
                if mine{
                    Text("YOU").font(.system(size:8,weight:.heavy)).foregroundStyle(SpectrumStyle.ink(ink))
                        .padding(.horizontal,4).padding(.vertical,2).background(ink)
                }
            }
            Text(L10n.text(detail)).font(.caption2.weight(.medium)).foregroundStyle(.white.opacity(0.86))
                .lineLimit(2).minimumScaleFactor(0.75)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    private var metric:some View{
        VStack(alignment:.trailing,spacing:4){
            SpectrumMatchCount(value:SpectrumMatchMetric.value(member,song:song),percent:percent,size:25)
                .foregroundStyle(winner ? matchAccent:Color.white)
            Text(percent ? L10n.format("%@ pts", member.stats.score.formatted(.number.locale(L10n.locale))):team ? L10n.text("PART SCORE"):L10n.text("POINTS"))
                .font(.caption2.weight(.medium)).foregroundStyle(.white.opacity(0.82)).lineLimit(1)
        }.frame(minWidth:62,maxWidth:112,alignment:.trailing)
    }
    var body:some View{
        Button(action:action){
            HStack(spacing:8){
                if !team{
                    Text(String(format:"%02d",member.rank)).font(.system(size:22,weight:.heavy)).italic()
                        .foregroundStyle(winner ? matchAccent:ink).lineLimit(1).minimumScaleFactor(0.7).frame(width:30)
                }
                portrait
                identity
                metric
            }.padding(10).frame(minHeight:winner ? 90:78)
                .background{
                    ProfileBackdrop(palette:palette,appearance:appearance,seed:BackdropVariation.seed(member.id),motionPaused:paused,compact:true)
                        .clipped().allowsHitTesting(false)
                }
                .overlay{Rectangle().strokeBorder(winner ? matchAccent:ink.opacity(0.30),lineWidth:winner ? 1.5:1).allowsHitTesting(false)}
                .contentShape(Rectangle())
        }.buttonStyle(MenuMotionButtonStyle())
            .opacity(appeared || reduced ? 1:0)
            .offset(y:appeared || reduced ? 0:12)
            .task{
                guard !appeared else{return}
                if reduced{appeared=true;return}
                try? await Task.sleep(nanoseconds:UInt64(max(0,index))*75_000_000)
                guard !Task.isCancelled else{return}
                withAnimation(.easeOut(duration:0.28)){appeared=true}
            }
            .accessibilityElement(children:.combine)
            .accessibilityHint("Open player profile")
    }
}
