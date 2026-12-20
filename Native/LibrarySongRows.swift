import SwiftUI
import UIKit

struct SongRowGestures:UIViewRepresentable {
    var tap:()->Void
    var pressing:(Bool,CGPoint)->Void
    var holding:(Bool)->Void
    var held:()->Void
    var drag:(CGFloat)->Void
    var swiped:(Bool)->Void
    var nativeTap=false
    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeUIView(context:Context)->UIView {
        let v=UIView();v.backgroundColor = .clear
        let c=context.coordinator
        let touch=UILongPressGestureRecognizer(target:c,action:#selector(Coordinator.didPress(_:)))
        touch.minimumPressDuration=0;touch.allowableMovement=12;touch.delegate=c;touch.cancelsTouchesInView=false
        let pan=UIPanGestureRecognizer(target:c,action:#selector(Coordinator.didPan(_:)));pan.delegate=c
        v.addGestureRecognizer(touch);v.addGestureRecognizer(pan)
        if nativeTap{
            let tap=UITapGestureRecognizer(target:c,action:#selector(Coordinator.didTap(_:)))
            tap.delegate=c;tap.cancelsTouchesInView=false
            v.addGestureRecognizer(tap)
        }
        return v
    }
    func updateUIView(_ uiView:UIView,context:Context){context.coordinator.parent=self}
    static func dismantleUIView(_ uiView:UIView,coordinator:Coordinator){coordinator.invalidateTimers()}
    final class Coordinator:NSObject,UIGestureRecognizerDelegate {
        var parent:SongRowGestures
        var timer:DispatchWorkItem?
        var holdTimer:DispatchWorkItem?
        var touchToken:UUID?
        var origin=CGPoint.zero
        var didHold=false
        var moved=false
        init(_ parent:SongRowGestures){self.parent=parent}
        func invalidateTimers(){
            touchToken=nil
            holdTimer?.cancel();holdTimer=nil
            timer?.cancel();timer=nil
        }
        func cancel(){
            invalidateTimers()
            if !didHold { parent.holding(false) }
            parent.pressing(false,origin)
        }
        @objc func didTap(_ recognizer:UITapGestureRecognizer){
            guard recognizer.state == .ended,!didHold,!moved else{return}
            parent.tap()
        }
        @objc func didPress(_ recognizer:UILongPressGestureRecognizer) {
            switch recognizer.state {
            case .began:
                invalidateTimers()
                didHold=false;moved=false;origin=recognizer.location(in:recognizer.view)
                let token=UUID();touchToken=token
                parent.pressing(true,origin)
                let hold=DispatchWorkItem{[weak self,weak recognizer] in
                    guard let self=self,let recognizer=recognizer,self.touchToken==token,!self.moved,
                          recognizer.state == .began || recognizer.state == .changed else{return}
                    self.parent.holding(true)
                }
                holdTimer=hold
                DispatchQueue.main.asyncAfter(deadline:.now()+0.45,execute:hold)
                let task=DispatchWorkItem{[weak self,weak recognizer] in
                    guard let self=self,let recognizer=recognizer,self.touchToken==token,!self.moved,
                          recognizer.state == .began || recognizer.state == .changed else{return}
                    self.didHold=true;self.parent.pressing(false,self.origin);self.parent.held();self.parent.holding(false)
                }
                timer=task;DispatchQueue.main.asyncAfter(deadline:.now()+3,execute:task)
            case .changed:
                let p=recognizer.location(in:recognizer.view)
                if hypot(p.x-origin.x,p.y-origin.y)>12{moved=true;cancel()}
            case .ended:
                let point=recognizer.location(in:recognizer.view)
                let isTap = !didHold && !moved && hypot(point.x-origin.x,point.y-origin.y)<=12
                cancel()
                if isTap && !parent.nativeTap{parent.tap()}
            case .cancelled,.failed:moved=true;cancel()
            default:break
            }
        }
        @objc func didPan(_ recognizer:UIPanGestureRecognizer){
            let x=recognizer.translation(in:recognizer.view).x
            switch recognizer.state{
            case .began:moved=true;cancel()
            case .changed:
                // Both directions retain the original compact 105pt reveal.
                // Left is slightly more resistant and needs a deliberate swipe.
                parent.drag(x<0 ? max(-105,x*0.50):min(105,x*0.62))
            case .ended:
                parent.drag(0)
                if x < -145 {parent.swiped(true)}
                else if x > 100 {parent.swiped(false)}
            case .cancelled,.failed:parent.drag(0)
            default:break
            }
        }
        func gestureRecognizerShouldBegin(_ gestureRecognizer:UIGestureRecognizer)->Bool {
            if let p=gestureRecognizer as? UIPanGestureRecognizer{let v=p.velocity(in:p.view);return abs(v.x)>abs(v.y)*1.6}
            return true
        }
        func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldRecognizeSimultaneouslyWith otherGestureRecognizer:UIGestureRecognizer)->Bool{true}
    }
}
struct LibrarySongRow:View {
    let track:SavedTrack
    let selected:Bool
    let busy:Bool
    let selectionNamespace:Namespace.ID
    var select:()->Void
    var favorite:()->Void
    var stats:()->Void
    var remove:()->Void
    var addPlaylist:()->Void
    var spectrum=false
    var spectrumAccent:Color = .white
    @AppStorage("MT.theme") private var theme="Classic"
    @Environment(\.accessibilityReduceMotion) var reduced
    @State private var waves:[PressWave]=[]
    @State private var fill:CGFloat=0
    @State private var offset:CGFloat=0
    @State private var holdingArtwork=false
    @State private var touching=false
    @State private var holdStarted=Date()
    private var songDetails: some View {
        HStack(spacing:12){
            TimelineView(.animation(minimumInterval:1.0/30,paused:!holdingArtwork || reduced)){timeline in
                let elapsed=max(0,timeline.date.timeIntervalSince(holdStarted))
                let angle=holdingArtwork && !reduced ? sin(elapsed*2*Double.pi*4.2)*2.1:0
                SongArtwork(track:track,size:spectrum ? 46:56)
                    .padding(spectrum ? 3:0)
                    .overlay{if spectrum && selected{SpectrumCoverBorder(accent:spectrumAccent,paused:offset != 0)}}
                    .scaleEffect(spectrum && selected && !reduced ? 1.055:1)
                    .animation(reduced ? nil:SpectrumStyle.selection,value:selected)
                    .rotationEffect(.degrees(angle))
                    .scaleEffect(holdingArtwork && !reduced ? 1.035:1)
                    .animation(reduced ? nil:.easeOut(duration:0.12),value:holdingArtwork)
            }
            VStack(alignment:.leading,spacing:4){
                Text(track.displayTitle).font(.system(size:14,weight:.semibold)).lineLimit(1).foregroundStyle(.white).frame(height:20,alignment:.leading)
                Text(L10n.artist(track)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                HStack(spacing:5){Text(track.sourceLabel+track.timeLabel);if let bpm=track.bpm{Text(L10n.format("· %lld BPM", Int64(Int(bpm.rounded()))))};if track.completions>0{Image(systemName:"checkmark.seal.fill").foregroundStyle(ThemeStyle.complete)}}
                    .font(.caption2).foregroundStyle(.secondary)
                Text(L10n.format("Best %lld", Int64(track.best))).font(.caption2.bold()).foregroundStyle(ThemeStyle.medal)
            }.frame(maxWidth:.infinity,alignment:.leading).layoutPriority(1)
        }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
        .overlay {
            SongRowGestures(tap:{if !busy{select()}},pressing:{ active,point in
                touching=active && !busy
                if active && !busy {
                    let wave=PressWave(point:CGPoint(x:point.x+12,y:point.y+12),time:Date())
                    waves.append(wave);if waves.count>6{waves.removeFirst()}
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.5){waves.removeAll{$0.id==wave.id}}
                }
            },holding:{active in
                if active && !busy {
                    holdStarted=Date()
                    holdingArtwork=true
                    if GamePreferences.vibration>0{
                        UIImpactFeedbackGenerator(style:.light).impactOccurred(intensity:CGFloat(min(1,GamePreferences.vibration)*0.65))
                    }
                    fill=0
                    withAnimation(.linear(duration:2.55)){fill=1}
                }else{
                    holdingArtwork=false
                    withAnimation(.easeOut(duration:0.12)){fill=0}
                }
            },held:{if !busy{
                if GamePreferences.vibration>0{
                    UIImpactFeedbackGenerator(style:.medium).impactOccurred(intensity:CGFloat(min(1,GamePreferences.vibration)))
                }
                stats()
            }},drag:{value in if !busy{offset=value}},swiped:{left in if !busy{if left{remove()}else{addPlaylist()}}})
        }
    }

    private var favoriteButton: some View {
        Button {
            if GamePreferences.vibration>0 {
                UIImpactFeedbackGenerator(style:.light).impactOccurred(intensity:CGFloat(min(1,GamePreferences.vibration)*0.45))
            }
            withAnimation(reduced ? nil:SongMenuMotion.favorite){favorite()}
        } label: {
            ZStack {
                if track.favorite==true {
                    Image(systemName:"heart.fill").foregroundStyle(ThemeStyle.accent(theme))
                        .transition(.scale(scale:0.68).combined(with:.opacity))
                }else{
                    Image(systemName:"heart").foregroundStyle(Color.secondary)
                        .transition(.scale(scale:0.84).combined(with:.opacity))
                }
            }
            .font(.system(size:20,weight:.medium))
            .frame(width:44,height:44)
            .contentShape(Rectangle())
            .animation(reduced ? nil:SongMenuMotion.favorite,value:track.favorite)
        }
        .buttonStyle(RippleButtonStyle(radius:12))
        .accessibilityLabel(track.favorite==true ? L10n.text("Remove from favorites"):L10n.text("Add to favorites"))
    }

    private var styledSongRow: some View {
        HStack(spacing:12){
            songDetails
            favoriteButton
        }.padding(spectrum ? 8:12).frame(height:spectrum ? 86:104)
        .background {
            GeometryReader{geo in
                ZStack(alignment:.leading){
                    RoundedRectangle(cornerRadius:spectrum ? 3:17).fill(spectrum ? SpectrumStyle.base:ThemeStyle.card(theme))
                    RoundedRectangle(cornerRadius:17).fill(ThemeStyle.accent(theme).opacity(selected ? 0.045:0))
                    Rectangle().fill(ThemeStyle.accent(theme).opacity(0.22)).frame(width:geo.size.width*fill)
                }.clipShape(RoundedRectangle(cornerRadius:17))
            }
        }.overlay{RippleLayer(waves:waves,color:ThemeStyle.accent(theme),reduced:reduced).clipShape(RoundedRectangle(cornerRadius:17)).allowsHitTesting(false).accessibilityHidden(true)}
        .overlay {
            Group {
                if selected && offset==0 && !spectrum {
                    SelectedSongOutline(theme:theme,radius:17)
                        .padding(4).transition(.opacity)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .scaleEffect(touching && !reduced ? 0.986:1)
        .animation(reduced ? nil:SongMenuMotion.press,value:touching)
        .animation(reduced ? nil:SongMenuMotion.selection,value:selected)
        .animation(reduced ? nil:SongMenuMotion.content,value:track.favorite)
        .offset(x:offset).animation(reduced ? nil:.easeOut(duration:0.38),value:offset==0)
    }

    var body:some View {
        ZStack(alignment:.trailing) {
            if offset != 0 {RoundedRectangle(cornerRadius:17).fill(offset<0 ? ThemeStyle.miss.opacity(0.85):ThemeStyle.accent(theme).opacity(0.32));HStack{if offset>0{Image(systemName:"music.note.list").padding(.leading,24);Spacer()}else{Spacer();Image(systemName:"trash.fill").padding(.trailing,24)}}}
            styledSongRow
        }.clipShape(RoundedRectangle(cornerRadius:17).inset(by:-6)).accessibilityElement(children:.combine)
        .onChange(of:busy){value in if value{touching=false;holdingArtwork=false;offset=0;withAnimation(reduced ? nil:.easeOut(duration:0.12)){fill=0}}}
        .onDisappear{touching=false;holdingArtwork=false;fill=0}
        .accessibilityAddTraits(.isButton)
        .accessibilityAction{if !busy{select()}}
        .accessibilityAction(named:Text("Song statistics")){stats()}
        .accessibilityAction(named:Text("Delete song")){if !busy{remove()}}
        .accessibilityAction(named:Text(track.favorite==true ? L10n.text("Remove from favorites"):L10n.text("Add to favorites"))){
            withAnimation(reduced ? nil:SongMenuMotion.favorite){favorite()}
        }
        .accessibilityAction(named:Text("Add to playlist")){if !busy{addPlaylist()}}
    }
}
// Position-driven compositing: no per-row timer, layout offset or scroll state.
// iOS 17+ uses the native scroll transition; older systems retain static rows.
struct SpectrumLibraryScrollMotion:ViewModifier{
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ViewBuilder func body(content:Content)->some View{
        if #available(iOS 17.0,*),!reduced{
            content.scrollTransition(.interactive,axis:.vertical){view,phase in
                view.offset(x:phase == .bottomTrailing ? -18:0)
                    .opacity(phase == .bottomTrailing ? 0.78:1)
            }
        }else{content}
    }
}
func spectrumLibraryMedalIndex(_ history: [PlayRecord]) -> [String: (Int, Int)] {
    var counts: [String: (Int, Int)] = [:]
    for record in history where !record.custom {
        let old = counts[record.fingerprint] ?? (0, 0)
        counts[record.fingerprint] = (max(old.0, record.stars), max(old.1, record.crowns))
    }
    return counts
}

struct SpectrumSongPlayerActions {
    let enqueue: () -> Void
    let playNext: () -> Void
    let reorder: (() -> NSItemProvider)?
    let vinyl: Bool
    let opened: Bool
    let paper: Color
    let wavePick: Bool
}

// Dedicated Spectrum track list. The legacy row remains unchanged for Legacy.
struct SpectrumSongRow:View {
    let track:SavedTrack
    let index:Int
    var stars=0
    var crowns=0
    let selected:Bool
    let busy:Bool
    let accent:Color
    let select:()->Void
    let favorite:()->Void
    let stats:()->Void
    let remove:()->Void
    let addPlaylist:()->Void
    var playerActions: SpectrumSongPlayerActions? = nil
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var offset:CGFloat=0
    @State private var hold:CGFloat=0
    @State private var completed=false
    @State private var touching=false
    @State private var waves:[PressWave]=[]
    var body:some View {
        ZStack{
            if offset != 0{
                (offset<0 ? ThemeStyle.miss.opacity(0.75):accent.opacity(0.25))
                HStack{
                    if offset>0{SpectrumIcon(symbol:"music.note.list",size:20).padding(.leading,24);Spacer()}
                    else{Spacer();SpectrumIcon(symbol:"trash",size:20).padding(.trailing,24)}
                }
            }
            HStack(spacing:4){
                HStack(spacing:10){
                    Text(String(format:"%02d",index)).font(.caption2.weight(.heavy)).italic()
                        .monospacedDigit().foregroundStyle(.secondary).frame(width:22,alignment:.leading)
                    Group {
                        if let actions = playerActions, actions.vinyl {
                            OfflineVinylThumbnail(track: track, size: 43, accent: accent, opened: actions.opened,
                                                  outlined: selected)
                        } else {
                            SongArtwork(track:track,size:43,cornerRadius:0,compactScrolling:true)
                        }
                    }
                        .padding(3)
                        .overlay {
                            if selected {
                                if playerActions == nil { SpectrumCoverBorder(accent:accent,radius:0,paused:offset != 0) }
                                else if playerActions?.vinyl == false {
                                    OfflineOpticalCoating(repeatMode: .one, shuffle: false, reduced: reduced,
                                        visible: offset == 0, border: true, accent: accent).allowsHitTesting(false)
                                }
                            }
                        }
                        .modifier(SpectrumCoverPulse(trigger:selected ? track.id:nil))
                        .scaleEffect(touching && !reduced ? 0.96:1)
                        .animation(reduced ? nil:.easeOut(duration:0.11),value:touching)
                    VStack(alignment:.leading,spacing:4){
                        Text(track.displayTitle).font(.system(size:14,weight:.semibold)).lineLimit(1)
                            .foregroundStyle(selected ? accent:.white)
                        Text(track.sourceLabel+L10n.artist(track)+" · "+track.timeLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        HStack(spacing:5){
                            if playerActions?.wavePick == true { WavePickBadge() }
                            if let bpm=track.bpm{Text(L10n.format("%lld BPM", Int64(Int(bpm.rounded()))))}
                            if playerActions == nil {
                                Text(L10n.format("Best %lld", Int64(track.best)))
                                if stars>0 || crowns>0 {
                                    HStack(spacing:2){
                                        ForEach(0..<6){i in MedalMark(crown:i>=3,earned:i<3 ? i<stars:i-3<crowns,size:10)}
                                    }.accessibilityLabel("\(stars) stars, \(crowns) crowns")
                                }else if track.completions>0{SpectrumIcon(symbol:"checkmark.seal.fill",size:12).foregroundStyle(ThemeStyle.complete)}
                            }
                        }.font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }.frame(maxWidth:.infinity,alignment:.leading).layoutPriority(1)
                }.frame(maxWidth:.infinity,alignment:.leading).frame(height:68).contentShape(Rectangle())
                .overlay{
                    SongRowGestures(tap:{if !busy{select()}},pressing:{active,point in
                        touching=active && !busy
                        if active && !busy{
                            let wave=PressWave(point:point,time:Date())
                            waves.append(wave)
                            if waves.count>4{waves.removeFirst()}
                            DispatchQueue.main.asyncAfter(deadline:.now()+0.48){waves.removeAll{$0.id==wave.id}}
                        }
                    },holding:{active in
                        if active && !busy{
                            if GamePreferences.vibration>0{UIImpactFeedbackGenerator(style:.light).impactOccurred(intensity:CGFloat(min(1,GamePreferences.vibration)*0.65))}
                            completed=false
                            hold=0
                            withAnimation(reduced ? nil:.linear(duration:2.55)){hold=1}
                        } else if !completed { withAnimation(reduced ? nil:.easeOut(duration:0.10)){hold=0} }
                    },held:{if !busy{
                        if GamePreferences.vibration>0{UIImpactFeedbackGenerator(style:.medium).impactOccurred(intensity:CGFloat(min(1,GamePreferences.vibration)))}
                        completed=true
                        hold=1
                        stats()
                        DispatchQueue.main.asyncAfter(deadline:.now()+0.4) {
                            guard completed else { return }
                            var transaction = Transaction()
                            transaction.disablesAnimations = true
                            withTransaction(transaction) { hold=0; completed=false }
                        }
                    }},drag:{if !busy{offset=$0}},swiped:{left in if !busy{if left{remove()}else{addPlaylist()}}},nativeTap:true)
                    .frame(height:68).clipped().contentShape(Rectangle())
                }
                .overlay(alignment: .leading) {
                    if let reorder = playerActions?.reorder {
                        Color.clear.frame(width: 26, height: 68).contentShape(Rectangle())
                            .onDrag(reorder).accessibilityHidden(true)
                    }
                }
                favoriteWithActions
            }.padding(.horizontal,4).frame(minHeight:68)
             .background {
                 (playerActions?.paper ?? SpectrumStyle.base)
                     .overlay(accent.opacity(playerActions == nil ? 0 : selected ? 0.14 : 0.035))
             }
             .overlay{
                 RippleLayer(waves:waves,color:accent,reduced:reduced).opacity(0.25).clipped().allowsHitTesting(false).accessibilityHidden(true)
             }
             .overlay(alignment:.bottomLeading){
                 GeometryReader{geo in
                     Rectangle().fill(accent).frame(width:geo.size.width*hold,height:2)
                 }.frame(height:2).allowsHitTesting(false).accessibilityHidden(true)
             }
             .offset(x:offset).animation(reduced ? nil:.spring(response:0.22,dampingFraction:0.85),value:offset==0)
        }.clipped()
         .overlay(alignment:.bottom){Rectangle().fill(.white.opacity(0.08)).frame(height:1).allowsHitTesting(false)}
         .contentShape(Rectangle()).accessibilityElement(children:.contain).accessibilityAddTraits(selected ? [.isButton,.isSelected]:.isButton)
         .accessibilityAction{if !busy{select()}}
         .accessibilityAction(named:Text(playerActions == nil ? L10n.text("Song statistics") : L10n.text("Edit song"))){stats()}
         .accessibilityAction(named:Text("Delete song")){if !busy{remove()}}
         .accessibilityAction(named:Text("Add to playlist")){if !busy{addPlaylist()}}
         .accessibilityAction(named:Text(track.favorite==true ? L10n.text("Remove from favorites"):L10n.text("Add to favorites"))){favorite()}
         .onChange(of:busy){if $0{offset=0;hold=0;touching=false;waves=[]}}
         .onDisappear{offset=0;hold=0;touching=false;waves=[]}
    }

    @ViewBuilder private var favoriteWithActions: some View {
        if let actions = playerActions {
            favoriteControl.contextMenu {
                Button(L10n.text("Offline add to queue"), action: actions.enqueue)
                Button(L10n.text("Offline play next"), action: actions.playNext)
                Button(L10n.text("Edit song"), action: stats)
                Button(L10n.text("Add to playlist"), action: addPlaylist)
                if track.cloud != nil { CloudPinButton(track: track) }
                if let credit = track.archiveCredit {
                    Link(L10n.text("Online open source"), destination: credit.details)
                    Link(L10n.text("Archive license"), destination: credit.license)
                }
                Button(L10n.text("Delete"), role: .destructive, action: remove)
            }
            .accessibilityAction(named: Text(L10n.text("Offline add to queue"))) { actions.enqueue() }
            .accessibilityAction(named: Text(L10n.text("Offline play next"))) { actions.playNext() }
        } else {
            favoriteControl
        }
    }

    private var favoriteControl: some View {
        Button{
            if GamePreferences.vibration>0{UIImpactFeedbackGenerator(style:.light).impactOccurred(intensity:CGFloat(min(1,GamePreferences.vibration)*0.45))}
            withAnimation(reduced ? nil:.spring(response:0.23,dampingFraction:0.61)){favorite()}
        }label:{
            SpectrumIcon(symbol:track.favorite==true ? "heart.fill":"heart",size:20)
                .foregroundStyle(track.favorite==true ? accent:Color.secondary)
                .frame(width:44,height:44).contentShape(Rectangle())
                .id(track.favorite==true)
                .transition(.scale(scale:0.75).combined(with:.opacity))
        }.buttonStyle(.plain)
         .accessibilityLabel(track.favorite==true ? L10n.text("Remove from favorites"):L10n.text("Add to favorites"))
    }
}
