import SwiftUI
import UIKit
import QuartzCore

struct GameplayScreen: View {
    @ObservedObject var game: Game
    @ObservedObject private var updates: GameFrameUpdates
    let multiplayer: MultiplayerClient
    let spectrumEnabled: Bool
    let theme: String
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduced

    init(game: Game, multiplayer: MultiplayerClient, spectrumEnabled: Bool, theme: String) {
        _game = ObservedObject(wrappedValue: game)
        _updates = ObservedObject(wrappedValue: game.frameUpdates)
        self.multiplayer = multiplayer
        self.spectrumEnabled = spectrumEnabled
        self.theme = theme
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let h = geo.size.height
            let w = width / 4
            let windowInsets=UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.flatMap{$0.windows}.first(where:{$0.isKeyWindow})?.safeAreaInsets ?? .zero
            let safeTop=windowInsets.top
            let hudTop=max(h*0.055+6,max(safeTop,geo.safeAreaInsets.top)+4)
            ZStack(alignment: .topLeading) {
                ZStack {
                let reactiveFrame=game.reactiveColorFrame
                TileBackdrop(clock: updates.clock, progress: max(0, min(1, updates.clock / max(0.01,game.duration))), combo: game.combo, effect: game.hitEffect,beatPulse:game.beatPulse,particleSeed:game.backgroundSeed,motionFrame:game.motionFrame,reactiveColorFrame:reactiveFrame)
                    .frame(width: width, height: h)
                if GamePreferences.lyricWave,let timeline=game.lyricTicker{
                    BackgroundLyrics(timeline:timeline,clock:game.lyricTime,backgroundClock:updates.clock,rate:game.playbackRate,opacity:GamePreferences.lyricOpacity,theme:theme,style:GamePreferences.lyricStyle,reactiveColorFrame:reactiveFrame)
                        .frame(width:width,height:h).allowsHitTesting(false)
                }
                TileBoard(notes: game.waitingForStart || game.stageRemaining>0 ? [] : game.notes, removed: game.removed,
                          successful: game.successful, clock: updates.clock, duration: game.duration,
                          holds: game.displayHolds, releasedHolds:updates.releasedHolds, failedNote: game.failedNote,
                          effects:game.tileEffects, scale: displayScale)
                    .frame(width: width, height: h)
                    .allowsHitTesting(false)
                }
                .frame(width:width,height:h)
                .compositingGroup()
                .blur(radius:game.failed || game.paused ? 9:0,opaque:true)
                .clipped()
                .allowsHitTesting(false)
                TouchBoard(onDown: { x,y,finger,timestamp in game.hit(x,at:y,finger:finger,timestamp:timestamp) },
                           onMove: { finger,x,y in game.move(finger,x:x,y:y) },
                           onUp: { finger in game.release(finger) },onCancel:{game.cancelTouch($0)})
                    .frame(width:width,height:h).allowsHitTesting(!game.failed && !game.paused && !game.waitingForStart && game.stageRemaining<=0)
                VStack(spacing: 3) {
                    if !game.failed {
                        if spectrumEnabled && !game.paused { Color.clear.frame(height:26) }
                        else if spectrumEnabled {
                            GoldenMedalRail(progress:game.medalProgress,earned:game.medalIndex,hosts:[:],now:0,reduced:true,multiplayer:game.multiplayerMode != nil)
                        } else { starTrack }
                    }
                                        if !game.failed {ScoreHUD(score:game.score,best:game.best,chain:game.perfectChain,effect:game.hitEffect,clock:updates.clock,rate:game.playbackRate).frame(maxWidth:.infinity)}
                    if updates.shieldRemaining > 0 {
                        ShieldBanner(remaining:updates.shieldRemaining)
                    }
                }
                .padding(.horizontal, 15)
                .padding(.top,hudTop)
                .allowsHitTesting(false)
                if !spectrumEnabled && game.medalIndex > 0 && !game.waitingForStart && !game.failed && game.stageRemaining<=0 {
                    let age = (updates.clock-game.medalAt)/max(0.01,game.playbackRate)
                    if age >= 0 && age < 1.65 {
                        MedalCelebration(index:game.medalIndex,age:age)
                            .position(x:width/2,y:h*0.34).allowsHitTesting(false)
                    }
                }
                if game.waitingForStart && !game.paused {
                    VStack(spacing: 10) {
                        Text(game.title).font(.headline).foregroundStyle(.white).lineLimit(2)
                        StartRippleButton(label:"Start",radius:2,enabled:true,accent:ThemeStyle.accent(theme),onLight:false,action:{game.beginRound()}) {
                            Text("НАЧАТЬ")
                                .font(.system(size: 15, weight: .heavy))
                                .foregroundStyle(.white)
                                .frame(width: w-1, height: h * CGFloat(game.difficulty.noteHeight))
                                .background(.black)
                        }
                    }
                    .position(x: width * 0.375, y: h * 0.66)
                }
                if game.multiplayerMode==nil && !game.failed && !game.paused {Button { game.togglePause() } label: {
                    if spectrumEnabled { GoldenHUDControl(pause:true) }
                    else { Image(systemName:"pause.fill").font(.system(size:14,weight:.bold))
                        .frame(width:32,height:32).background(.black.opacity(0.13),in:Circle()) }
                }.accessibilityLabel("Pause").foregroundStyle(.white).position(x:30,y:h*0.025+9)
                Button { game.stop() } label: {
                    if spectrumEnabled { GoldenHUDControl(pause:false) }
                    else { Image(systemName:"xmark").font(.system(size:14,weight:.bold))
                        .frame(width:32,height:32).background(.black.opacity(0.13),in:Circle()) }
                }.accessibilityLabel("Exit").foregroundStyle(.white).position(x:width-30,y:h*0.025+9)}
                if updates.shieldRemaining > 0 && !game.failed {
                    RoundedRectangle(cornerRadius:28)
                        .strokeBorder(LinearGradient(colors:[.white,ThemeStyle.current.accent,ThemeStyle.current.accentDeep,ThemeStyle.current.accent,.white],startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:3)
                        .shadow(color:ThemeStyle.current.accent.opacity(0.8),radius:12)
                        .padding(3).allowsHitTesting(false)
                }
                if game.stageRemaining>0 && !game.paused && !game.failed {
                    Color.black.opacity(0.42).allowsHitTesting(false)
                    StageTransitionPanel(lap:game.lap,rate:game.playbackRate,remaining:game.stageRemaining)
                        .frame(maxWidth:.infinity,maxHeight:.infinity).allowsHitTesting(false)
                }
                if game.paused && !game.failed {
                    Color.black.opacity(0.55)
                    if game.resumeRemaining>0 {
                        ResumeCountdown(remaining:game.resumeRemaining)
                            .frame(maxWidth:.infinity,maxHeight:.infinity)
                    }else{
                        PausePanel(track:game.library.first(where:{$0.id==game.selectedTrackID}),title:game.title,score:game.score,mode:game.difficulty.rawValue,progress:max(0,min(1,updates.clock/max(0.01,game.duration))),medals:min(6,max(0,Int(game.medalProgress*6))),stage:game.stageLabel,resume:{game.togglePause()},restart:{game.start()},quit:{game.stop()})
                            .frame(maxWidth:430).padding(24).frame(maxWidth:.infinity,maxHeight:.infinity)
                    }
                }
            }.frame(width: width, height: h, alignment: .topLeading).clipped()
            .overlay(alignment:.top) {
                if spectrumEnabled && !game.failed && !game.paused {
                    GoldenMedalRail(progress:game.medalProgress,earned:game.medalIndex,hosts:game.goldenMedalHosts,
                                    now:CACurrentMediaTime(),reduced:reduced,multiplayer:game.multiplayerMode != nil)
                        .padding(.horizontal,15).padding(.top,hudTop)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment:.top) {
                if game.multiplayerMode != nil {
                    MultiplayerHUD(client:multiplayer,game:game)
                        .padding(.horizontal,14).padding(.top,hudTop+100)
                }
            }
            .overlay {
                if game.failed {
                    FailureForeground(topInset:max(safeTop,geo.safeAreaInsets.top),bottomInset:max(max(windowInsets.bottom,geo.safeAreaInsets.bottom),12)){
                        FailurePanel(track:game.library.first(where:{$0.id==game.selectedTrackID}),title:game.title,mode:game.difficulty.rawValue,score:game.score,best:game.best,record:game.lastResult,newRecord:game.newRecordOnFailure,continueGame:{game.revive()},retry:{game.start()},quit:{game.stop()})
                    }
                    .zIndex(100)
                }
            }
        }.ignoresSafeArea().statusBarHidden(true)
    }

    private var starTrack: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let progress = game.medalProgress
            let left: CGFloat = 12
            let length = max(1,width-24)
            let filled = length*CGFloat(progress)
            ZStack(alignment:.topLeading) {
                Capsule().fill(.black.opacity(0.15)).frame(width:length,height:6).position(x:width/2,y:14)
                Capsule().fill(.white.opacity(0.5)).frame(width:length,height:3).position(x:width/2,y:13)
                Capsule().fill(LinearGradient(colors:[Color(red:1,green:0.74,blue:0.18),.white,Color(red:1,green:0.94,blue:0.45)],startPoint:.leading,endPoint:.trailing))
                    .frame(width:max(1,filled),height:4)
                    .position(x:left+filled/2,y:13)
                    .shadow(color:.yellow.opacity(0.7),radius:3)
                ForEach(0..<6) { i in
                    let fraction = Double(i+1)/6
                    let active = progress >= fraction
                    MedalMark(crown:i>=3,earned:active,size:22)
                        .shadow(color:active ? .yellow.opacity(0.85):.white.opacity(0.25),radius:active ? 5:2)
                        .position(x:left+length*CGFloat(fraction),y:13)
                }
                ZStack {
                    Circle().fill(.yellow.opacity(0.3)).frame(width:20,height:20)
                    Circle().fill(.white).frame(width:9,height:9)
                }.position(x:left+filled,y:13)
            }
        }.frame(height:26).allowsHitTesting(false)
    }

}
