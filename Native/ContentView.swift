import SwiftUI
import UIKit
import QuartzCore
import AVFoundation
import UniformTypeIdentifiers
import Combine
import CryptoKit

// Menu-only motion tokens; avoid applying avatar elasticity to ordinary controls.
struct MenuMotionButtonStyle:ButtonStyle {
    var scale:CGFloat=0.965
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration:Configuration)->some View{
        configuration.label
            .scaleEffect(configuration.isPressed && !reduced ? scale:1)
            .opacity(configuration.isPressed ? 0.90:1)
            .animation(reduced ? nil : (configuration.isPressed ? .easeOut(duration:0.14):.spring(response:0.26,dampingFraction:0.76)),value:configuration.isPressed)
            .contentShape(Rectangle())
    }
}
private struct MenuAnalysisProgress:View {
    let engine:ChartEngine?
    let status:String
    let progress:Double
    let accent:Color
    let canCancel:Bool
    let cancel:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var fraction:Double {progress.isFinite ? min(1,max(0,progress)):0}
    var body:some View {
        VStack(alignment:.leading,spacing:8){
            HStack(spacing:9){
                if let engine {
                    EngineArtwork(engine:engine).frame(width:29,height:29).clipShape(RoundedRectangle(cornerRadius:6))
                }else{Image(systemName:"music.note").frame(width:29,height:29)}
                VStack(alignment:.leading,spacing:2){
                    Text(status).font(.caption.bold()).lineLimit(2)
                        .contentTransition(.opacity)
                        .animation(reduced ? nil:.easeOut(duration:0.16),value:status)
                    if let engine{Text(engine.title).font(.caption2).foregroundStyle(.secondary)}
                }.frame(maxWidth:.infinity,alignment:.leading)
                if engine != nil{Text("\(Int(fraction*100))%").font(.caption.monospacedDigit()).foregroundStyle(accent)}
                if canCancel{
                    Button(action:cancel){Image(systemName:"xmark").font(.caption.bold()).frame(width:44,height:44)}
                        .buttonStyle(MenuMotionButtonStyle(scale:0.92)).accessibilityLabel("Cancel analysis")
                }
            }.frame(height:44)
            if engine == nil{
                ProgressView().tint(accent).frame(maxWidth:.infinity)
            }else{
                GeometryReader{geo in
                    ZStack(alignment:.leading){
                        Capsule().fill(.white.opacity(0.12))
                        Capsule().fill(accent).frame(width:geo.size.width*CGFloat(fraction))
                            .animation(reduced ? nil:.easeOut(duration:0.15),value:fraction)
                    }
                }.frame(height:4)
                    .accessibilityLabel("Analysis progress").accessibilityValue("\(Int(fraction*100)) percent")
            }
        }
    }
}

// The scroll geometry is only needed when the user opens a hero transition.
 // Keep it outside observable view state until that moment.
private final class SpectrumLibraryAnchors {
    var banner:CGRect = .zero
    var artwork:CGRect = .zero
}
struct ContentView: View {
    @StateObject private var soloGame = Game()
    @StateObject private var onlineGame = Game()
    @StateObject private var multiplayer = MultiplayerClient()
    @StateObject private var accounts = AccountStore()
    @StateObject private var social = SocialStore()
    @State private var socialPage:SocialPage?
    @State private var pendingFriendInvite:String?
    @State private var profileSheet=false
    @State private var profileAnchor:CGRect = .zero
    @State private var profileSource:CGRect = .zero
    @State private var profileTransitioning=false
    @State private var profileOpening=false
    @State private var profileFlying=false
    @State private var profileProgress=0.0
    // Native animatable subviews interpolate locally. Do not rebuild the
    // entire profile from a 120 Hz TimelineView.
    @State private var profileEntranceProgress=0.0
    @State private var profileClosing=false
    @State private var profileDestination:CGRect = .zero
    @State private var profilePalette=ThemeStyle.fallbackAdaptive
    @State private var profileThemeRevision=0
    @AppStorage("MT.customThemeRevision") private var customThemeRevision=0
    @State private var profileMotionTask:Task<Void,Never>?
    @State private var profileHaptic=UIImpactFeedbackGenerator(style:.soft)
    private var profilePaletteIdentity:String{
        guard let profile=accounts.profile else{return ""}
        return profile.id+"|"+String(profile.revision)+"|"+(profile.appearance ?? "")
    }
    private func prepareProfilePalette(){
        _ = ProfileMotion.backgroundEpoch
        if let profile=accounts.profile{
            let base=ThemeStyle.profilePalette(symbol:profile.avatar,jpeg:profile.avatarJpeg,accountID:profile.id)
            let appearance=ProfileAppearance.decode(profile.appearance)
            ThemeStyle.profileGameAppearance=appearance
            ThemeStyle.profileGamePalette=ThemeStyle.followingProfile(base,appearance:appearance)
            if let jpeg=profile.avatarJpeg{_ = ProfileAvatarCache.image(jpeg)}
            profilePalette=base
        }else{
            ThemeStyle.profileGameAppearance=nil
            ThemeStyle.profileGamePalette=nil
            profilePalette=ThemeStyle.fallbackAdaptive
        }
        profileThemeRevision += 1
    }
    private func profileDidOpen(){
        profileMotionTask?.cancel();profileMotionTask=nil
        var transaction=Transaction(animation:nil)
        transaction.disablesAnimations=true
        withTransaction(transaction){
            profileFlying=false;profileTransitioning=false;profileOpening=false
        }
        if GamePreferences.vibration>0{
            profileHaptic.impactOccurred(intensity:CGFloat(GamePreferences.vibration))
        }
    }
    private func showProfile(from rect:CGRect,portal:CGRect?=nil,publicPreview:Bool=false){
        guard !profileSheet else{return}
        profileMotionTask?.cancel()
        profileTransitioning=false
        profileSource=rect;profilePortalSource=portal ?? rect;spectrumPublicProfile=publicPreview;profileDestination = .zero
        if GamePreferences.vibration>0{profileHaptic.prepare()}
        profileProgress=reduced ? 1:0
        profileEntranceProgress=profileProgress
        profileClosing=false
        profileTransitioning = !reduced;profileOpening = !reduced
        profileFlying = !reduced && accounts.profile != nil && !rect.isEmpty
        // Mount the destination at its final layout first. A single linear
        // phase then drives the opaque portal, the hero and all arrivals.
        profileSheet=true
        guard !reduced else{profileDidOpen();return}
        profileMotionTask=Task { @MainActor in
            // Preference delivery starts the reveal as soon as the real
            // destination is laid out. This is a one-frame fallback only.
            try? await Task.sleep(nanoseconds:16_000_000)
            guard !Task.isCancelled,profileOpening else{return}
            if profileDestination.isEmpty{profileFlying=false}
            beginProfileReveal()
        }
    }
    private func beginProfileReveal(){
        guard profileOpening else{return}
        profileOpening=false
        profileMotionTask?.cancel()
        // All reveal components share one model phase; SwiftUI interpolates
        // their local Animatable values rather than rebuilding the screen.
        if #available(iOS 17.0,*) {
            withAnimation(.linear(duration:ProfileMotion.openDuration),completionCriteria:.logicallyComplete){
                profileProgress=1;profileEntranceProgress=1
            } completion:{
                finishProfileMotion(target:1)
            }
        }else{
            withAnimation(.linear(duration:ProfileMotion.openDuration)){
                profileProgress=1;profileEntranceProgress=1
            }
        }
        // Completion callbacks can be interrupted when layout changes.
        // Never keep a modal transition locked indefinitely.
        profileMotionTask=Task{@MainActor in
            try? await Task.sleep(nanoseconds:460_000_000)
            guard !Task.isCancelled,profileSheet,profileTransitioning,!profileClosing else{return}
            finishProfileMotion(target:1)
        }
    }
    private func finishProfileMotion(target:Double){
        guard profileSheet,profileTransitioning,!profileOpening,profileProgress==target else{return}
        if target==1 && !profileClosing{profileDidOpen()}
        else if target==0 && profileClosing{resetProfile()}
    }
    private func resetProfile(){
        profileMotionTask?.cancel();profileMotionTask=nil
        var transaction=Transaction(animation:nil)
        transaction.disablesAnimations=true
        withTransaction(transaction){
            profileSheet=false;profileFlying=false;profileTransitioning=false
            profileOpening=false;profileClosing=false;profileProgress=0;profileEntranceProgress=0
        }
    }
    private func hideProfile(){
        guard profileSheet,!profileClosing else{return}
        profileMotionTask?.cancel()
        if reduced || profileOpening{resetProfile();return}
        profileClosing=true
        profileTransitioning=true
        profileFlying=accounts.profile != nil && !profileSource.isEmpty &&
            !profileDestination.isEmpty && UIScreen.main.bounds.intersects(profileDestination)
        // Retarget the same presentation phase; content arrival is not
        // reversed, so nested labels and cards do not shake on dismissal.
        if #available(iOS 17.0,*) {
            withAnimation(spectrumPublicProfile ? SpectrumStyle.closeMotion:ProfileMotion.motionClose,completionCriteria:.logicallyComplete){
                profileProgress=0
            } completion:{
                finishProfileMotion(target:0)
            }
        }else{
            withAnimation(spectrumPublicProfile ? SpectrumStyle.closeMotion:ProfileMotion.motionClose){profileProgress=0}
        }
        profileMotionTask=Task{@MainActor in
            try? await Task.sleep(nanoseconds:spectrumPublicProfile ? 210_000_000:350_000_000)
            guard !Task.isCancelled,profileSheet,profileClosing else{return}
            resetProfile()
        }
    }
    @State private var artworkExpanded=false
    @AppStorage("MT.interfaceStyle") private var interfaceStyle="Spectrum"
    @State private var spectrumTab=1
    @State private var spectrumBanner:CGRect = .zero
    @State private var spectrumArt:CGRect = .zero
    @State private var spectrumLibraryAnchors=SpectrumLibraryAnchors()
    @State private var spectrumDestination:CGRect = .zero
    @State private var spectrumPreview=false
    @State private var spectrumPhase=0.0
    @State private var spectrumClosing=false
    @State private var spectrumFlying=false
    @State private var spectrumMotionTask:Task<Void,Never>?
    @State private var spectrumSweepRevision=0
    @ScaledMetric(relativeTo:.body) private var spectrumBannerHeight:CGFloat=150
    @State private var profilePortalSource:CGRect = .zero
    @State private var spectrumPublicProfile=false
    private var spectrumEnabled:Bool{interfaceStyle != "Legacy"}
    private var spectrumAccent:Color{SpectrumStyle.accent(menuAccent)}
    @Namespace private var difficultyMotion
    @Namespace private var librarySelectionMotion
    @Namespace private var libraryFilterMotion
    private var menuAccent:Color { menuPalette.accent }
    private var displayedTrack:SavedTrack? {
        if game.loading,let pending=game.pendingTrack{
            return game.library.first(where:{$0.id==pending.id}) ?? pending
        }
        if game.loading && game.pendingTitle != nil{return nil}
        return game.library.first(where:{$0.id==game.selectedTrackID})
    }
    private var displayedTitle:String {game.pendingTitle ?? game.title}
    private var menuPalette:ThemeStyle.Palette {
        game.menuPalette(for:theme)
    }
    private var displayedArtist:String {game.pendingTitle != nil ? (game.pendingArtist ?? "") : (displayedTrack?.artist ?? "Import or select a song")}
    private func toggleArtwork(_ expanded:Bool){
        guard !expanded || displayedTrack != nil || game.pendingTitle != nil else{return}
        withAnimation(reduced ? nil : .spring(response:expanded ? 0.42:0.32,dampingFraction:expanded ? 0.88:1,blendDuration:0)){artworkExpanded=expanded}
    }
    @State private var multiplayerOpen=false
    private var game: Game { onlineGame.playing ? onlineGame:soloGame }
    @State private var importing = false
    @State private var reportSheet = false
    @State private var settingsSheet=false
    @State private var statsSheet=false
    @State private var editorSheet=false
    @State private var playlistFilter:UUID?
    @State private var statsTrack:SavedTrack?
    private var spectrumStatisticsOverlay:some View{
        GeometryReader{safe in
            let insets=safe.safeAreaInsets
            ZStack{
                if spectrumEnabled,let track=statsTrack{
                    TrackResultsScreen(game:game,trackID:track.id,onClose:{openTrackStatistics(nil)})
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                        .padding(insets)
                        .background(SpectrumStyle.base)
                        .transition(reduced ? .identity:.spectrumPageSweep(accent:SpectrumStyle.accent(menuAccent)))
                        .zIndex(30)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
                .ignoresSafeArea()
        }.allowsHitTesting(spectrumEnabled && statsTrack != nil)
    }
    private func openTrackStatistics(_ track:SavedTrack?){
        withAnimation(spectrumEnabled && !reduced ? .linear(duration:0.58):nil){statsTrack=track}
    }
    @State private var deleteTrack:SavedTrack?
    @State private var playlistTrack:SavedTrack?
    @State private var deleteError=""
    @AppStorage("MT.theme") private var theme="Classic"
    @State private var query = ""
    @State private var filter = "All"
    @State private var sort = "Recent"
    @Environment(\.displayScale) private var displayScale
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced

    private func openSocial(_ page:SocialPage){
        guard !game.playing,!profileTransitioning else{return}
        if accounts.signedIn{social.message="";socialPage=page}
        else if !profileSheet{showProfile(from:profileAnchor)}
    }
    private func inviteFriend(_ id:String){
        guard accounts.signedIn,!game.playing else{return}
        if let room=multiplayer.room{
            guard multiplayer.host,room.phase=="lobby",room.members.count<4 else{social.message="Open your own available room to invite friends.";return}
            Task{await social.perform(accounts,"invite",SocialPayload(target:id,code:room.code),success:"Invitation sent.")}
        }else{
            guard !multiplayer.active,!multiplayer.busy else{social.message="Wait until your room is connected.";return}
            pendingFriendInvite=id;socialPage=nil;social.message=""
            if profileSheet{hideProfile()}
            multiplayerOpen=true
            multiplayer.enter(server:MultiplayerClient.defaultServer,code:nil)
        }
    }
    private func joinInvitation(_ notice:SocialNotice){
        guard !game.playing,notice.pending,let code=notice.roomCode else{social.message="Invitation expired.";return}
        guard !multiplayer.active,!multiplayer.busy else{social.message="Leave your current room before joining.";return}
        socialPage=nil;social.banner=nil
        if profileSheet{hideProfile()}
        multiplayerOpen=true
        multiplayer.enter(server:MultiplayerClient.defaultServer,code:code,invitation:notice.id)
    }
    private func socialHub(_ page:SocialPage)->some View{
        SocialHub(store:social,accounts:accounts,client:multiplayer,page:page,onInvite:inviteFriend,onJoin:joinInvitation,presentationPalette:multiplayerOpen || profileSheet ? ThemeStyle.followingProfile(profilePalette,appearance:ProfileAppearance.decode(accounts.profile?.appearance)):nil)
    }
    private func respondToBanner(_ notice:SocialNotice,accept:Bool){
        if notice.kind=="invite" && accept{joinInvitation(notice);return}
        social.banner=nil
        Task{
            if notice.kind=="invite"{await social.perform(accounts,"dismiss-invite",SocialPayload(id:notice.id))}
            else{await social.perform(accounts,accept ? "accept":"decline",SocialPayload(target:notice.actor.id))}
        }
    }

    var body: some View {
        ZStack {
            if !game.playing && !multiplayerOpen && spectrumEnabled {
                SpectrumStyle.base.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
            }else if !game.playing && !multiplayerOpen {
                AmbientMenuBackdrop(palette:menuPalette,paused:profileSheet || socialPage != nil || settingsSheet || editorSheet || artworkExpanded)
                    .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
                    .animation(reduced ? nil:SongMenuMotion.palette,value:game.artworkRevision)
                    .animation(reduced ? nil:SongMenuMotion.palette,value:game.pendingTitle)
                    .animation(reduced ? nil:SongMenuMotion.palette,value:game.pendingPalette != nil)
                    .animation(reduced ? nil:SongMenuMotion.palette,value:theme)
            }else{
                ThemeStyle.screen(theme).ignoresSafeArea().allowsHitTesting(false)
            }
            if multiplayerOpen && !onlineGame.playing {
                MultiplayerLobby(client:multiplayer,game:soloGame,accounts:accounts,social:social,openFriends:{openSocial(multiplayer.room == nil ? .friends:.invite)},inviteFriend:inviteFriend,openProfile:{showProfile(from:profileAnchor)},close:{withAnimation(reduced ? nil:.easeInOut(duration:0.25)){multiplayerOpen=false}},profileFlying:profileFlying,profilePresented:profileSheet).transition(.opacity.combined(with:.offset(x:16)))
            } else if game.playing {
                GameFrameView(updates:game.frameUpdates){playScreen}
                    .frame(maxWidth:UIDevice.current.userInterfaceIdiom == .pad ? 650:.infinity)
            } else { menu.frame(maxWidth:UIDevice.current.userInterfaceIdiom == .pad ? 850:.infinity) }
        }
        .onPreferenceChange(AvatarAnchorKey.self){if !profileSheet && !$0.isEmpty && profileAnchor != $0{profileAnchor=$0}}
        .accessibilityHidden(profileSheet || (spectrumEnabled && statsTrack != nil))
        .allowsHitTesting(!profileSheet && (!spectrumEnabled || statsTrack == nil))
        .overlay{
            if profileSheet{
                ZStack{
                        ProfileView(accounts:accounts,game:soloGame,closeProfile:hideProfile,
                                    transitionInProgress:profileTransitioning,initialPalette:profilePalette,
                                    entranceProgress:profileEntranceProgress,heroInFlight:profileFlying,openFriends:{openSocial(.friends)},publicPreview:spectrumPublicProfile)
                            .onPreferenceChange(ProfileDestinationKey.self){rect in
                                guard !rect.isEmpty,(!profileTransitioning || profileOpening) else{return}
                                if profileDestination != rect{profileDestination=rect}
                                if profileOpening{
                                    Task { @MainActor in
                                        guard profileOpening,profileSheet else{return}
                                        beginProfileReveal()
                                    }
                                }
                            }
                            .modifier(ProfilePortalMask(source:profilePortalSource,progress:profileProgress,closing:profileClosing,rectangular:spectrumPublicProfile))
                            .allowsHitTesting(!profileClosing)
                        if profileFlying,let profile=accounts.profile{
                            ProfileHeroFlight(profile:profile,source:profileSource,
                                              destination:profileDestination.isEmpty ? profileSource:profileDestination,
                                              progress:profileProgress,accent:ProfileAppearance.decode(profile.appearance).simplified.accent(profilePalette),closing:profileClosing)
                                .allowsHitTesting(false).accessibilityHidden(true).transition(.identity)
                        }
                }
                .modifier(ProfileMotionCompletion(target:profileProgress,progress:profileProgress,completed:{
                    if #available(iOS 17.0,*){return}
                    finishProfileMotion(target:profileProgress)
                }))
                .transition(.identity)
                .zIndex(20)
            }
        }
        .overlay(alignment:.top){
            if !game.playing,!profileSheet,socialPage==nil,let notice=social.banner{
                SocialBannerView(notice:notice,accent:ThemeStyle.accent(theme),open:{social.banner=nil;openSocial(.notifications)},close:{social.banner=nil},respond:{respondToBanner(notice,accept:$0)})
                    .transition(.move(edge:.top).combined(with:.opacity)).zIndex(25)
                    .animation(reduced ? nil:.easeOut(duration:0.22),value:social.banner?.id)
            }
        }
        .overlay { spectrumStatisticsOverlay }
        .background {
            if multiplayer.active { MPBridge(client:multiplayer).frame(width:1,height:1).allowsHitTesting(false).accessibilityHidden(true) }
        }
        .preferredColorScheme(.dark)
        .tint(menuAccent)
        .background(FrameClock(running: game.playing && !game.failed && ((!game.paused && !game.waitingForStart) || game.resumeRemaining>0), tick: { game.tick() }).frame(width: 0, height: 0).allowsHitTesting(false))
        .onChange(of: phase) { value in if value != .active {game.pauseForInterruption()}else{accounts.retry()} }
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification).receive(on:RunLoop.main)){notification in
            if (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)==AVAudioSession.InterruptionType.began.rawValue,game.playing,!game.failed {game.pauseForInterruption()}
        }
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.routeChangeNotification).receive(on:RunLoop.main)){notification in
            if (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)==AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue,game.playing,!game.failed {game.pauseForInterruption()}
        }
        .sheet(isPresented: $importing) {
            SongDocumentPicker(onPick: { urls in
                game.loadMany(urls)
                importing = false
            }, onCancel: { importing = false })
                .ignoresSafeArea()
        }
        .sheet(isPresented:$reportSheet) { ChartReportView(reports:game.chartReports,bpm:game.detectedBPM,attacks:game.detectedAttacks) }
        .sheet(isPresented:$settingsSheet){GameSettings(game:game)}
        .sheet(isPresented:Binding(get:{statsSheet && !spectrumEnabled},set:{statsSheet=$0})){StatsScreen(game:game)}
        .fullScreenCover(isPresented:Binding(get:{statsSheet && spectrumEnabled},set:{statsSheet=$0})){StatsScreen(game:game)}
        .sheet(item:Binding<SavedTrack?>(get:{spectrumEnabled ? nil:statsTrack},set:{statsTrack=$0})){track in TrackResultsScreen(game:game,trackID:track.id)}
        .sheet(item:$playlistTrack){track in AddSongPlaylist(game:game,track:track)}
        .alert("Delete song?",isPresented:Binding(get:{deleteTrack != nil},set:{if !$0{deleteTrack=nil}}),presenting:deleteTrack){track in
            Button("Delete",role:.destructive){deleteError=game.deleteSong(track);deleteTrack=nil}
            Button("Cancel",role:.cancel){deleteTrack=nil}
        }message:{track in Text("Remove \(track.displayTitle) from this device? Its imported audio, local cover and custom maps will be deleted. Original source file and past results are kept.")}
        .alert("Could not delete",isPresented:Binding(get:{!deleteError.isEmpty},set:{if !$0{deleteError=""}})){Button("OK",role:.cancel){deleteError=""}}message:{Text(deleteError)}
        .onChange(of:game.playlists.map{$0.id}){ids in if let id=playlistFilter,!ids.contains(id){playlistFilter=nil;filter="All"}}
        .fullScreenCover(isPresented:$editorSheet){MapEditor(game:game)}
        .onOpenURL { url in if url.pathExtension.lowercased()=="vion" && !soloGame.loading && !onlineGame.playing {soloGame.loadMany([url])} }
        .sheet(item:Binding<SocialPage?>(get:{spectrumEnabled ? nil:socialPage},set:{socialPage=$0})){page in
            socialHub(page)
                .presentationDragIndicator(.visible)
        }
        .fullScreenCover(item:Binding<SocialPage?>(get:{spectrumEnabled ? socialPage:nil},set:{socialPage=$0})){page in
            socialHub(page)
        }
        .task(id:profilePaletteIdentity){prepareProfilePalette()}
        .onChange(of:customThemeRevision){_ in }
        .onChange(of:profileThemeRevision){_ in }
        .onAppear { multiplayer.game=soloGame;multiplayer.matchGame=onlineGame;multiplayer.accounts=accounts;accounts.start(game:soloGame);soloGame.refreshMetadata();soloGame.syncProgress() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds:45_000_000_000)
                if !Task.isCancelled && phase == .active && !game.playing { await accounts.sync() }
            }
        }
        .task(id:(accounts.owner ?? "")+"|"+String(phase == .active)+"|"+String(game.playing)){
            social.bind(accounts.owner)
            guard accounts.signedIn,phase == .active else{return}
            while !Task.isCancelled{
                if game.playing{await social.pulse(accounts)}
                else{await social.refresh(accounts)}
                if Task.isCancelled{return}
                try? await Task.sleep(nanoseconds:game.playing ? 45_000_000_000:15_000_000_000)
            }
        }
        .onChange(of:accounts.owner){value in
            social.bind(value);socialPage=nil;pendingFriendInvite=nil
            if value==nil && multiplayer.active {multiplayer.leave()}
        }
        .onChange(of:game.playing){playing in if playing{socialPage=nil;social.banner=nil;artworkExpanded=false;resetSpectrumPreview()}}
        .onChange(of:game.loading){loading in
            if !loading && game.selectedTrackID==nil && artworkExpanded{toggleArtwork(false)}
            if !loading && game.chartPlayable{spectrumSweepRevision += 1}
        }
        .onChange(of:multiplayer.room?.code){code in
            guard let code,let id=pendingFriendInvite,multiplayer.host else{return}
            pendingFriendInvite=nil
            Task{await social.perform(accounts,"invite",SocialPayload(target:id,code:code),success:"Invitation sent.")}
        }
        .onChange(of:multiplayer.busy){busy in
            if !busy && !multiplayer.active && pendingFriendInvite != nil{
                pendingFriendInvite=nil;social.message="Could not create an invitation room."
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:NSUbiquitousKeyValueStore.didChangeExternallyNotification)){_ in if !game.playing{game.syncProgress()}}
    }
    var filteredTracks: [SavedTrack] {
        let term=query.trimmingCharacters(in:.whitespacesAndNewlines)
        let tracks=game.library.filter { track in
            let matches=term.isEmpty || [track.displayTitle,track.title,track.artist,track.metadata?.album ?? ""].contains{ $0.localizedCaseInsensitiveContains(term) }
            let inPlaylist=playlistFilter == nil || game.playlists.first(where:{$0.id==playlistFilter})?.fingerprints.contains(track.fingerprint)==true
            return inPlaylist && matches && (playlistFilter != nil || filter=="All" || (filter=="Completed" && track.completions>0) || (filter=="New" && track.completions==0) || (filter=="Favorites" && track.favorite==true))
        }
        switch sort {
        case "Title": return tracks.sorted{$0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending}
        case "Artist": return tracks.sorted{$0.artist.localizedStandardCompare($1.artist) == .orderedAscending}
        case "Best": return tracks.sorted{$0.best>$1.best}
        case "BPM": return tracks.sorted{($0.bpm ?? 0)>($1.bpm ?? 0)}
        case "Duration": return tracks.sorted{$0.duration>$1.duration}
        default: return tracks.sorted{a,b in
            let x=a.lastPlayed ?? a.addedAt ?? .distantPast, y=b.lastPlayed ?? b.addedAt ?? .distantPast
            if x != y{return x>y};return a.id.uuidString<b.id.uuidString
        }
        }
    }
    @ViewBuilder var menu: some View { if spectrumEnabled{spectrumMenu}else{libraryMenu} }


    private var spectrumMenu:some View {
        VStack(spacing:0){
            ZStack{
                if spectrumTab==1{
                    ScrollView(showsIndicators:false){
                        LazyVStack(alignment:.leading,spacing:0){
                            spectrumHeader("RHYTHM",subtitle:"MAGIC TILES / SPECTRUM"){
                                Button{importing=true}label:{SpectrumToolbarIcon(symbol:"plus",accent:.white,size:24)}
                                    .buttonStyle(MenuMotionButtonStyle()).disabled(game.loading).accessibilityLabel("Import music")
                            }.padding(.bottom,12)
                            if game.finished{
                                HStack{
                                    SpectrumLabel(title:"SONG COMPLETE",symbol:"trophy.fill").font(.caption.bold()).foregroundStyle(ThemeStyle.medal)
                                    Spacer();RollingNumber(value:game.score,size:25,animateEntry:true)
                                }.padding(10).background(SpectrumStyle.surface).padding(.bottom,12)
                            }
                            spectrumSongBanner.padding(.bottom,12)
                            spectrumSongControls.padding(.bottom,12)
                            spectrumLibrary
                            Text("Audio and records are saved on this device.").font(.caption2).foregroundStyle(.secondary).padding(.top,12)
                        }.padding(16).padding(.bottom,12)
                    }.clipped()
                     .onPreferenceChange(SpectrumBannerAnchor.self){if !spectrumPreview{spectrumLibraryAnchors.banner=$0}}
                     .onPreferenceChange(SpectrumArtworkAnchor.self){if !spectrumPreview{spectrumLibraryAnchors.artwork=$0}}
                }else if spectrumTab==0{
                    spectrumProfileTab
                }else{
                    GameSettings(game:game,embedded:true)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            SpectrumSegments(labels:["Profile","Play","Settings"],icons:["person.crop.circle","gamecontroller","slider.horizontal.3"],selected:spectrumTab,accent:spectrumAccent,height:62){index in
                guard !spectrumPreview else{return}
                spectrumTab=index
            }.padding(.horizontal,8).padding(.vertical,2).background(SpectrumStyle.base)
        }
        .overlay{
            if spectrumPreview {
                spectrumSongOverlay
            }
        }
        .onDisappear{if spectrumPreview{resetSpectrumPreview()}}
    }
    private func spectrumHeader<T:View>(_ title:String,subtitle:String,@ViewBuilder trailing:()->T)->some View {
        HStack{
            VStack(alignment:.leading,spacing:5){
                Text(subtitle).font(.caption2.bold()).tracking(1.5).foregroundStyle(.secondary)
                Text(title).font(.system(size:32,weight:.heavy)).italic().lineLimit(1)
            }
            Spacer(minLength:8);trailing()
        }
    }
    private var spectrumTrackNumber:String{
        guard let id=displayedTrack?.id,let index=game.library.firstIndex(where:{$0.id==id}) else{return "—"}
        return String(format:"%02d",index+1)
    }
    private func spectrumFramedArt(_ size:CGFloat)->some View{
        selectedArtwork(size:max(1,size-6),cornerRadius:0).padding(3)
            .overlay{SpectrumCoverBorder(accent:spectrumAccent,radius:0,paused:profileSheet || settingsSheet || socialPage != nil)}
            .modifier(SpectrumCoverPulse(trigger:displayedTrack?.id))
    }
    private var spectrumSongBanner:some View{
        HStack(spacing:12){
            VStack(alignment:.leading,spacing:8){
                Text("TRACK / "+spectrumTrackNumber).font(.caption2.bold()).tracking(1.3).foregroundStyle(spectrumAccent)
                Text(displayedTitle.uppercased()).font(.system(size:26,weight:.heavy)).italic().lineLimit(3).minimumScaleFactor(0.65)
                    .layoutPriority(1)
                Text(displayedArtist+(displayedTrack.map{" · "+$0.timeLabel} ?? "")).font(.caption).foregroundStyle(.white.opacity(0.75)).lineLimit(1).minimumScaleFactor(0.8)
            }.frame(maxWidth:.infinity,alignment:.leading)
            Button{openSpectrumPreview()}label:{
                spectrumFramedArt(108)
                    .overlay(alignment:.bottomTrailing){SpectrumIcon(symbol:"arrow.up.left.and.arrow.down.right",size:13).padding(6).background(.black.opacity(0.7)).padding(5)}
                    .background(GeometryReader{geo in Color.clear.preference(key:SpectrumArtworkAnchor.self,value:geo.frame(in:.global))}.allowsHitTesting(false))
                    .opacity(spectrumFlying ? 0:1)
            }.buttonStyle(MenuMotionButtonStyle()).disabled(displayedTrack==nil && game.pendingTitle==nil).accessibilityLabel("Expand artwork")
        // A selected track may have a long title or receive metadata while loading.
        // Keep the hero's layout invariant so the library below never shifts with it.
        }.padding(14).frame(height:max(150,spectrumBannerHeight))
         .background{
             SpectrumBannerPaint(palette:menuPalette,number:spectrumTrackNumber,
                                 stripeTrigger:displayedTrack?.id.uuidString ?? game.pendingTitle)
         }
         .overlay{Rectangle().strokeBorder(.white.opacity(0.13)).allowsHitTesting(false)}
         .background(GeometryReader{geo in Color.clear.preference(key:SpectrumBannerAnchor.self,value:geo.frame(in:.global))}.allowsHitTesting(false))
    }
    private func spectrumMetric(_ title:String,_ value:String)->some View{
        HStack(spacing:7){
            Rectangle().fill(.black.opacity(0.85)).frame(width:2,height:35)
            VStack(alignment:.leading,spacing:3){
                Text(title).font(.caption2.bold()).tracking(0.5).lineLimit(1)
                Text(value).font(.system(size:24,weight:.heavy)).italic().monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    private func spectrumMedalCount(_ track:SavedTrack)->(Int,Int){
        let records=game.history.filter{$0.fingerprint==track.fingerprint && !$0.custom}
        return (records.map(\.stars).max() ?? 0,records.map(\.crowns).max() ?? 0)
    }
    private var spectrumSongControls:some View{
        VStack(alignment:.leading,spacing:10){
            HStack(spacing:5){
                spectrumMetric("BPM",game.loading ? "—":game.detectedBPM.map{String(Int($0.rounded()))} ?? "—")
                spectrumMetric("BEST",game.loading ? "—":String(game.best))
                spectrumMetric("TILES",game.loading ? "—":String(game.notes.count))
            }.padding(9).foregroundStyle(.black).background(SpectrumSlant(left:0.04,right:0.04).fill(Color(white:0.94)))
            if displayedTrack != nil || game.selectedTrackID != nil {
                let medals=displayedTrack.map{spectrumMedalCount($0)} ?? (0,0)
                SpectrumMedals(stars:medals.0,crowns:medals.1,heading:"BEST MEDALS",size:20)
            }
            HStack{
                Text("DIFFICULTY").font(.caption2.bold()).tracking(1.2).foregroundStyle(.secondary)
                Spacer()
                Text("\(Int((game.difficulty.scrollSpeed/TileRules.speed*100).rounded()))% speed").font(.caption2).foregroundStyle(.secondary)
            }
            let modes=Array(Difficulty.allCases)
            SpectrumSegments(labels:modes.map(\.rawValue),icons:[],selected:modes.firstIndex(of:game.difficulty) ?? 0,accent:spectrumAccent){index in
                game.changeDifficulty(modes[index])
            }.disabled(game.loading)
            HStack(spacing:8){
                SpectrumPlayControl(loading:game.loading,playable:game.chartPlayable,engine:game.analysisEngine,status:game.status,fraction:game.analysisProgress,accent:spectrumAccent,trigger:spectrumSweepRevision,action:{game.start()})
                if game.loading && game.canCancelAnalysis{
                    Button{game.cancelAnalysis()}label:{SpectrumIcon(symbol:"xmark",size:22).frame(width:52,height:52).overlay{Rectangle().strokeBorder(.white.opacity(0.25)).allowsHitTesting(false)}}
                        .buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Cancel analysis")
                }else{
                    Button{
                        resetSpectrumPreview()
                        withAnimation(reduced ? nil:.easeInOut(duration:0.25)){multiplayerOpen=true}
                    }label:{SpectrumIcon(symbol:"person.2.fill",size:24).frame(width:52,height:52).overlay{Rectangle().strokeBorder(.white.opacity(0.25)).allowsHitTesting(false)}}
                    .buttonStyle(MenuMotionButtonStyle()).disabled(game.loading).accessibilityLabel("Multiplayer")
                }
            }
            HStack(spacing:8){
                Button{reportSheet=true}label:{SpectrumLabel(title:"Analysis",symbol:"waveform.path").frame(maxWidth:.infinity,minHeight:44)}
                Button{editorSheet=true}label:{SpectrumLabel(title:"Studio",symbol:"pencil.and.outline").frame(maxWidth:.infinity,minHeight:44)}
                Button{openTrackStatistics(game.library.first(where:{$0.id==game.selectedTrackID}))}label:{SpectrumLabel(title:"Results",symbol:"chart.bar").frame(maxWidth:.infinity,minHeight:44)}
            }.font(.caption.bold()).foregroundStyle(.white.opacity(0.7)).buttonStyle(MenuMotionButtonStyle())
                .disabled(game.loading || game.selectedTrackID==nil).opacity(game.loading || game.selectedTrackID==nil ? 0.4:1)
            if !game.loading && (game.selectedTrackID==nil || !game.status.contains(" tiles")){
                Text(game.status).font(.caption).foregroundStyle(.secondary)
            }
            if !game.loading && !game.chartPlayable && !game.notes.isEmpty{
                Text("Chart has structural issues. See analysis.").font(.caption2).foregroundStyle(ThemeStyle.warning)
            }
        }
    }
    private var spectrumFilterKey:String{playlistFilter?.uuidString ?? filter}
    private func spectrumFilterChip(_ title:String,key:String,icon:String?=nil,action:@escaping()->Void)->some View{
        let selected=spectrumFilterKey==key
        return Button(action:action){
            HStack(spacing:5){
                if let icon{SpectrumIcon(symbol:icon,size:14)}
                Text(title).font(.caption.bold()).lineLimit(1)
            }.padding(.horizontal,12).frame(height:44)
             .foregroundStyle(selected ? SpectrumStyle.ink(spectrumAccent):Color.white.opacity(0.75))
             .background{
                 if selected{
                     SpectrumSlant(left:0.15,right:0.15).fill(spectrumAccent)
                         .padding(.horizontal,3).padding(.vertical,5)
                         .matchedGeometryEffect(id:"spectrum-filter",in:libraryFilterMotion)
                         .allowsHitTesting(false)
                 }
             }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected:[])
    }
    // Keep controls and rows separate so the outer lazy stack owns row realization.
    @ViewBuilder private var spectrumLibrary:some View{
        let tracks=filteredTracks
        let medals=spectrumLibraryMedals
        VStack(alignment:.leading,spacing:8){
            HStack{
                Text("TRACKLIST").font(.title2.weight(.heavy)).italic()
                Spacer()
                Menu{
                    Picker("Sort",selection:$sort){
                        ForEach(["Recent","Title","Artist","Best","BPM","Duration"],id:\.self){Text($0).tag($0)}
                    }
                }label:{SpectrumLabel(title:sort,symbol:"arrow.up.arrow.down").font(.caption.bold()).foregroundStyle(spectrumAccent).frame(minHeight:44)}
            }
            HStack(spacing:8){
                SpectrumIcon(symbol:"magnifyingglass",size:19).foregroundStyle(.secondary)
                TextField("Search songs, artists, albums",text:$query).autocorrectionDisabled()
                if !query.isEmpty{Button{query=""}label:{SpectrumIcon(symbol:"xmark.circle.fill",size:17).frame(width:44,height:44)}.buttonStyle(.plain).foregroundStyle(.secondary)}
            }.padding(.horizontal,12).frame(height:44).background(SpectrumStyle.surface)
            ScrollView(.horizontal,showsIndicators:false){
                HStack(spacing:4){
                    ForEach(["All","Completed","New","Favorites"],id:\.self){item in
                        spectrumFilterChip(item,key:item){filter=item;playlistFilter=nil}
                    }
                    ForEach(game.playlists){list in
                        spectrumFilterChip(list.name,key:list.id.uuidString,icon:"music.note.list"){playlistFilter=list.id;filter="All"}
                    }
                }.padding(.horizontal,2)
                 .animation(reduced ? nil:SpectrumStyle.selection,value:spectrumFilterKey)
            }
            Text("\(tracks.count) tracks").font(.caption2).foregroundStyle(.secondary)
            if tracks.isEmpty{Text("No matching tracks. Import music to get started.").font(.subheadline).foregroundStyle(.secondary)}
        }.padding(.bottom,8)
        // Direct children of the outer LazyVStack; keep original row geometry.
        ForEach(Array(tracks.enumerated()),id:\.element.id){entry in
            let track=entry.element
            let count=medals[track.fingerprint] ?? (0,0)
            SpectrumSongRow(track:track,index:entry.offset+1,stars:count.0,crowns:count.1,selected:(game.pendingTitle != nil ? game.pendingTrack?.id:game.selectedTrackID)==track.id,busy:game.loading,accent:spectrumAccent,select:{game.select(track)},favorite:{game.toggleFavorite(track)},stats:{openTrackStatistics(track)},remove:{deleteTrack=track},addPlaylist:{playlistTrack=track})
                .modifier(SpectrumLibraryScrollMotion())
        }
    }
    private var spectrumLibraryMedals:[String:(Int,Int)]{
        var counts:[String:(Int,Int)]=[:]
        for record in game.history where !record.custom{
            let previous=counts[record.fingerprint] ?? (0,0)
            counts[record.fingerprint]=(max(previous.0,record.stars),max(previous.1,record.crowns))
        }
        return counts
    }
    private var spectrumProfileTab:some View {
        ScrollView(showsIndicators:false){
            VStack(alignment:.leading,spacing:16){
                spectrumHeader("PROFILE",subtitle:"MAGIC TILES / SPECTRUM"){
                    SocialToolbarButton(symbol:"bell",label:"Notifications",accent:spectrumAccent,count:social.snapshot.unread,action:{openSocial(.notifications)})
                }
                if let p=accounts.profile{
                    Button{showProfile(from:profileAnchor,portal:spectrumBanner,publicPreview:true)}label:{
                        HStack(spacing:12){
                            VStack(alignment:.leading,spacing:8){
                                Text("PLAYER PROFILE").font(.caption2.bold()).tracking(1.2)
                                Text(p.nickname).font(.custom("AvenirNext-Heavy",size:28)).lineLimit(2).minimumScaleFactor(0.65)
                                Text("@"+p.username).font(.caption).foregroundStyle(.white.opacity(0.8))
                                Text("View as others  ↗").font(.caption.bold())
                            }.frame(maxWidth:.infinity,alignment:.leading)
                            ProfileAvatar(symbol:p.avatar,jpeg:p.avatarJpeg,size:88,nickname:p.nickname,accountID:p.id)
                                .avatarAnchor().opacity(profileFlying ? 0:1)
                                .padding(4).overlay{Circle().strokeBorder(ProfileAppearance.decode(p.appearance).accent(profilePalette),lineWidth:2)}
                        }.padding(16).frame(minHeight:200)
                         .background{ProfileBackdrop(palette:profilePalette,appearance:ProfileAppearance.decode(p.appearance).simplified,seed:BackdropVariation.seed(p.id),motionPaused:profileSheet,compact:true)}
                         .clipped().overlay{Rectangle().strokeBorder(.white.opacity(0.2))}
                         .background(GeometryReader{geo in Color.clear.preference(key:SpectrumBannerAnchor.self,value:geo.frame(in:.global))})
                    }.buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Preview public profile")
                }else{
                    Button{showProfile(from:.zero,portal:spectrumBanner,publicPreview:true)}label:{
                        HStack{SpectrumIcon(symbol:"person.crop.circle",size:30);Text("Sign in or create account").font(.headline);Spacer();SpectrumIcon(symbol:"arrow.right",size:20)}
                            .padding(18).frame(minHeight:130).background(SpectrumStyle.surface)
                    }.buttonStyle(MenuMotionButtonStyle())
                    .background(GeometryReader{geo in Color.clear.preference(key:SpectrumBannerAnchor.self,value:geo.frame(in:.global))})
                }
                HStack(spacing:5){
                    spectrumMetric("TRACKS",String(game.library.count))
                    spectrumMetric("COMPLETED",String(game.library.filter{$0.completions>0}.count))
                }.padding(9).foregroundStyle(.black).background(Color(white:0.94))
                Button{statsSheet=true}label:{SpectrumLabel(title:"Statistics",symbol:"chart.bar").frame(maxWidth:.infinity,alignment:.leading).padding(14).background(SpectrumStyle.surface)}.buttonStyle(MenuMotionButtonStyle())
                Button{showProfile(from:profileAnchor,portal:spectrumBanner,publicPreview:true)}label:{SpectrumLabel(title:"View and edit profile",symbol:"person.crop.circle").frame(maxWidth:.infinity,alignment:.leading).padding(14).background(SpectrumStyle.surface)}.buttonStyle(MenuMotionButtonStyle())
                Button{openSocial(.friends)}label:{SpectrumLabel(title:"Friends",symbol:"person.2.fill").frame(maxWidth:.infinity,alignment:.leading).padding(14).background(SpectrumStyle.surface)}.buttonStyle(MenuMotionButtonStyle())
                Button{openSocial(.notifications)}label:{SpectrumLabel(title:"Notifications",symbol:"bell").frame(maxWidth:.infinity,alignment:.leading).padding(14).background(SpectrumStyle.surface)}.buttonStyle(MenuMotionButtonStyle())
            }.padding(16)
        }.onPreferenceChange(SpectrumBannerAnchor.self){if !profileSheet && !$0.isEmpty && spectrumBanner != $0{spectrumBanner=$0}}
    }
    private func openSpectrumPreview(){
        guard !spectrumPreview else{return}
        let banner=spectrumLibraryAnchors.banner
        guard !banner.isEmpty else{return}
        spectrumBanner=banner
        spectrumArt=spectrumLibraryAnchors.artwork
        spectrumMotionTask?.cancel();spectrumClosing=false;spectrumDestination = .zero
        spectrumFlying = !reduced && !spectrumArt.isEmpty
        spectrumPhase=reduced ? 1:0;spectrumPreview=true
        guard !reduced else{return}
        spectrumMotionTask=Task{@MainActor in
            try? await Task.sleep(nanoseconds:16_000_000)
            guard !Task.isCancelled,spectrumPreview,!spectrumClosing else{return}
            if spectrumDestination.isEmpty{spectrumFlying=false}
            withAnimation(.linear(duration:SpectrumStyle.open)){spectrumPhase=1}
            try? await Task.sleep(nanoseconds:380_000_000)
            guard !Task.isCancelled else{return}
            spectrumFlying=false
        }
    }
    private func closeSpectrumPreview(){
        guard spectrumPreview,!spectrumClosing else{return}
        spectrumMotionTask?.cancel()
        if reduced || spectrumPhase==0{resetSpectrumPreview();return}
        spectrumClosing=true;spectrumFlying = !spectrumArt.isEmpty && !spectrumDestination.isEmpty
        if #available(iOS 17.0,*) {
            withAnimation(SpectrumStyle.closeMotion,completionCriteria:.logicallyComplete){spectrumPhase=0} completion:{
                if spectrumPreview && spectrumClosing{resetSpectrumPreview()}
            }
        }else{
            withAnimation(SpectrumStyle.closeMotion){spectrumPhase=0}
        }
        spectrumMotionTask=Task{@MainActor in
            try? await Task.sleep(nanoseconds:180_000_000)
            guard !Task.isCancelled,spectrumPreview,spectrumClosing else{return}
            resetSpectrumPreview()
        }
    }
    private func resetSpectrumPreview(){
        spectrumMotionTask?.cancel();spectrumMotionTask=nil
        var transaction=Transaction(animation:nil);transaction.disablesAnimations=true
        withTransaction(transaction){
            spectrumPreview=false;spectrumFlying=false;spectrumClosing=false;spectrumPhase=0
        }
    }
    private var spectrumSongOverlay:some View{
        GeometryReader{geo in
            ZStack{
                ScrollView(showsIndicators:false){
                    VStack(alignment:.leading,spacing:14){
                        spectrumHeader("TRACK "+spectrumTrackNumber,subtitle:"SPECTRUM / SELECTED TRACK"){
                            Button{closeSpectrumPreview()}label:{SpectrumIcon(symbol:"chevron.down",size:20).frame(width:44,height:44)}
                                .buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Close track preview")
                        }
                        spectrumFramedArt(min(geo.size.width-44,270))
                            .background(GeometryReader{g in Color.clear.preference(key:SpectrumDestinationAnchor.self,value:g.frame(in:.global))})
                            .opacity(spectrumFlying ? 0:1).frame(maxWidth:.infinity)
                        Text(displayedTitle.uppercased()).font(.system(size:30,weight:.heavy)).italic().lineLimit(3)
                        HStack{
                            Text(displayedArtist).font(.subheadline).foregroundStyle(.secondary)
                            Spacer()
                            if let track=displayedTrack{
                                Button{game.toggleFavorite(track)}label:{SpectrumIcon(symbol:track.favorite==true ? "heart.fill":"heart",size:20).foregroundStyle(spectrumAccent).frame(width:44,height:44)}.buttonStyle(MenuMotionButtonStyle())
                            }
                        }
                        spectrumSongControls
                    }.padding(20)
                }.background{SpectrumBannerPaint(palette:menuPalette,number:spectrumTrackNumber).ignoresSafeArea()}
                 .modifier(ProfilePortalMask(source:spectrumBanner,progress:spectrumPhase,closing:spectrumClosing,rectangular:true))
                 .allowsHitTesting(!spectrumClosing)
                if spectrumFlying,!spectrumDestination.isEmpty{
                    SpectrumFlight(source:spectrumArt,destination:spectrumDestination,progress:spectrumPhase,closing:spectrumClosing){size in spectrumFramedArt(size)}
                }
            }
        }.onPreferenceChange(SpectrumDestinationAnchor.self){if !$0.isEmpty && !spectrumClosing && spectrumDestination != $0{spectrumDestination=$0}}
         .transition(.identity)
    }

    var libraryMenu: some View {
        GeometryReader { geo in
        ScrollViewReader { reader in
        ScrollView(showsIndicators:false) {
            VStack(alignment:.leading,spacing:22) {
                if artworkExpanded {
                    HStack {
                        Button {toggleArtwork(false)}label:{
                            Image(systemName:"chevron.down").font(.headline).frame(width:44,height:44)
                        }.buttonStyle(MenuMotionButtonStyle(scale:0.90)).accessibilityLabel("Collapse artwork")
                        Spacer()
                    }.id("artworkTop").transition(.opacity)
                }
                if !artworkExpanded {
                VStack(alignment:.leading,spacing:22){
                HStack(alignment:.center,spacing:8) {
                    HStack(spacing:12){
                        ElasticProfileAvatar(action:{showProfile(from:profileAnchor)}) {
                            ProfileAvatar(symbol:accounts.profile?.avatar ?? "person.crop.circle",jpeg:accounts.profile?.avatarJpeg,size:60,nickname:accounts.profile?.nickname,accountID:accounts.profile?.id)
                        }.avatarAnchor().opacity(profileFlying ? 0:1)
                        Button { showProfile(from:profileAnchor) } label: {
                            HStack(spacing:12){
                            VStack(alignment:.leading,spacing:4){
                                Text(accounts.profile?.nickname ?? "Your profile").font(.custom("AvenirNext-Heavy",size:25)).lineLimit(1).minimumScaleFactor(0.65)
                                    .foregroundStyle(.white)
                                if accounts.profile==nil{
                                    Text("Sign in or create account").font(.caption.bold()).foregroundStyle(menuAccent).lineLimit(1)
                                }
                            }
                            Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(ThemeStyle.accent(theme))
                        }
                    }.buttonStyle(RippleButtonStyle(color:ThemeStyle.accent(theme))).accessibilityLabel("Open profile")
                    }
                    Spacer(minLength:0)
                    SocialToolbarButton(symbol:"person.2.fill",label:"Friends",accent:ThemeStyle.accent(theme),action:{openSocial(.friends)})
                    SocialToolbarButton(symbol:"bell",label:"Notifications",accent:ThemeStyle.accent(theme),count:social.snapshot.unread,action:{openSocial(.notifications)})
                    Button { settingsSheet=true } label: {
                        Image(systemName:"slider.horizontal.3").font(.system(size:25,weight:.medium))
                            .foregroundStyle(ThemeStyle.accent(theme)).frame(width:52,height:52)
                            .background(ThemeStyle.accent(theme).opacity(0.13),in:RoundedRectangle(cornerRadius:16))
                    }.buttonStyle(RippleButtonStyle()).disabled(game.loading).accessibilityLabel("Settings")
                }
                HStack(spacing:16) {
                    VStack(alignment:.leading,spacing:3){
                        Text("\(game.library.count)").font(.title2.bold()).monospacedDigit()
                        Text("Tracks").font(.caption).foregroundStyle(.secondary)
                    }
                    Rectangle().fill(.white.opacity(0.12)).frame(width:1,height:29)
                    VStack(alignment:.leading,spacing:3){
                        Text("\(game.library.filter { $0.completions > 0 }.count)").font(.title2.bold()).monospacedDigit()
                        Text("Completed").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button{statsSheet=true}label:{
                        Label("Statistics",systemImage:"chevron.right").font(.caption.bold()).foregroundStyle(menuAccent)
                            .frame(minHeight:44)
                    }.buttonStyle(MenuMotionButtonStyle(scale:0.94))
                }
                }.transition(.identity)
                }
                if game.finished && !artworkExpanded {
                    HStack {
                        Image(systemName:"trophy.fill").font(.system(size:30)).foregroundStyle(ThemeStyle.medal)
                        VStack(alignment:.leading,spacing:4) {
                            Text("SONG COMPLETE").font(.caption.bold()).foregroundStyle(ThemeStyle.complete)
                            HStack(spacing:4){RollingNumber(value:game.score,size:25,animateEntry:true);Text("points").font(.caption)}
                        }
                        Spacer()
                        Text("BEST \(game.best)").font(.caption.bold()).foregroundStyle(ThemeStyle.medal)
                    }.padding(16).background(.white.opacity(0.09),in:RoundedRectangle(cornerRadius:20))
                }
                VStack(alignment:.leading,spacing:12) {
                    let layout=artworkExpanded ? AnyLayout(VStackLayout(alignment:.leading,spacing:16)):AnyLayout(HStackLayout(alignment:.center,spacing:13))
                    layout {
                        Button{toggleArtwork(!artworkExpanded)}label:{
                            selectedArtwork(size:artworkExpanded ? max(1,min(geo.size.width-44,340)):92)
                                .frame(maxWidth:artworkExpanded ? .infinity:nil)
                                .contentShape(Rectangle())
                        }.buttonStyle(MenuMotionButtonStyle(scale:0.975))
                            .accessibilityLabel(artworkExpanded ? "Collapse artwork":"Expand artwork")
                            .disabled(displayedTrack==nil && game.pendingTitle==nil)
                        VStack(alignment:.leading,spacing:5){
                            Text(displayedTitle).font(.system(size:artworkExpanded ? 29:19,weight:.bold)).lineLimit(2)
                                .contentTransition(.opacity)
                                .animation(reduced ? nil:SongMenuMotion.content,value:displayedTitle)
                            if !displayedArtist.isEmpty{
                                Text(displayedArtist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    .contentTransition(.opacity)
                                    .animation(reduced ? nil:SongMenuMotion.content,value:displayedArtist)
                            }
                            if let track=displayedTrack{
                                Text(track.timeLabel + (!game.loading ? (game.detectedBPM.map{" · \(Int($0.rounded())) BPM"} ?? ""):""))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }.id("selectedArtwork")
                        .animation(reduced ? nil:.easeInOut(duration:0.22),value:displayedTitle)
                    ZStack(alignment:.leading){
                        HStack(spacing:16) {
                            Button { reportSheet=true } label:{Label("Analysis",systemImage:"waveform.path")}
                            Button { editorSheet=true } label:{Label("Studio",systemImage:"pencil.and.outline")}
                            Button { openTrackStatistics(game.library.first(where:{$0.id==game.selectedTrackID})) } label:{Label("Results",systemImage:"chart.bar")}
                        }.font(.caption.bold()).foregroundStyle(menuAccent)
                            .buttonStyle(MenuMotionButtonStyle(scale:0.95))
                            .frame(maxWidth:.infinity)
                            .opacity(game.loading ? 0 : (game.selectedTrackID==nil ? 0.35:1))
                            .disabled(game.loading || game.selectedTrackID==nil)
                            .accessibilityHidden(game.loading)
                        if game.loading {
                            MenuAnalysisProgress(engine:game.analysisEngine,status:game.status,progress:game.analysisProgress,accent:menuAccent,canCancel:game.canCancelAnalysis,cancel:game.cancelAnalysis)
                                .transition(.opacity)
                        }
                    }.frame(height:60,alignment:.leading)
                        .animation(reduced ? nil:.easeInOut(duration:0.22),value:game.loading)
                    if !game.loading && game.selectedTrackID==nil {
                        Text(game.status).font(.caption).foregroundStyle(.secondary)
                    }else if !game.loading && !game.status.contains(" tiles"){
                        Text(game.status).font(.caption).foregroundStyle(.secondary)
                    }
                    if !game.loading && !game.chartPlayable && !game.notes.isEmpty{
                        Text("Chart has structural issues. See analysis.").font(.caption2).foregroundStyle(ThemeStyle.warning)
                    }
                    HStack {
                        Text("Difficulty").font(.subheadline.bold())
                        Spacer()
                        Text("\(game.notes.count) tiles").font(.caption).foregroundStyle(.secondary)
                            .opacity(game.loading ? 0:1).accessibilityHidden(game.loading)
                    }
                    HStack(spacing:3) {
                        ForEach(Difficulty.allCases) { mode in
                            Button { game.changeDifficulty(mode) } label: {
                                Text(mode.rawValue).font(.system(size:12,weight:.bold))
                                    .frame(maxWidth:.infinity,minHeight:44)
                                    .foregroundStyle(game.difficulty == mode ? Color.black : Color.white)
                                    .background{
                                        if game.difficulty==mode{
                                            DifficultySelectionHighlight(accent:menuAccent,colors:menuPalette.ring,paused:profileSheet || socialPage != nil || settingsSheet || editorSheet)
                                                .matchedGeometryEffect(id:"difficulty",in:difficultyMotion,properties:reduced ? .position:.frame)
                                                .transition(.identity)
                                        }
                                    }
                                    .contentShape(Rectangle())
                            }.buttonStyle(RippleButtonStyle(radius:8,color:game.difficulty==mode ? .black:menuAccent,springRelease:true)).disabled(game.loading)
                                .accessibilityAddTraits(game.difficulty==mode ? .isSelected:[])
                        }
                    }.padding(3).background(.black.opacity(0.15),in:RoundedRectangle(cornerRadius:10))
                        .animation(reduced ? nil:SongMenuMotion.difficulty,value:game.difficulty)
                    Text("\(Int((game.difficulty.scrollSpeed/TileRules.speed*100).rounded()))% scroll speed · Best \(game.best)")
                        .font(.caption).foregroundStyle(.secondary).opacity(game.loading ? 0:1)
                        .accessibilityHidden(game.loading)
                    Button {game.start()}label:{
                        Label("Play",systemImage:"play.fill").font(.headline).frame(maxWidth:.infinity).padding(14)
                            .foregroundStyle(.black).background(menuAccent,in:RoundedRectangle(cornerRadius:10))
                    }.buttonStyle(MenuMotionButtonStyle(scale:0.965)).disabled(!game.chartPlayable || game.loading)
                        .opacity(!game.chartPlayable || game.loading ? 0.32:1)
                        .animation(reduced ? nil:.easeOut(duration:0.26),value:game.loading)
                    if !artworkExpanded {
                        HStack(spacing:8){
                            Button {importing=true}label:{
                                Label("Import music",systemImage:"plus.circle").font(.caption.bold())
                                    .frame(maxWidth:.infinity,minHeight:44)
                                    .background(menuAccent.opacity(0.10),in:RoundedRectangle(cornerRadius:9))
                            }.buttonStyle(MenuMotionButtonStyle()).disabled(game.loading)
                            Button {withAnimation(reduced ? nil:.easeInOut(duration:0.25)){multiplayerOpen=true}}label:{
                                Label("Multiplayer",systemImage:"person.2.fill").font(.caption.bold())
                                    .frame(maxWidth:.infinity,minHeight:44)
                                    .background(menuAccent.opacity(0.10),in:RoundedRectangle(cornerRadius:9))
                            }.buttonStyle(MenuMotionButtonStyle())
                        }.foregroundStyle(menuAccent)
                    }
                }
                if !artworkExpanded {
                VStack(alignment:.leading,spacing:12) {
                    HStack {
                        Text("Library").font(.title2.bold())
                        Spacer()
                        Menu {
                            Picker("Sort",selection:$sort) {
                                ForEach(["Recent","Title","Artist","Best","BPM","Duration"],id:\.self) { Text($0).tag($0) }
                            }
                        } label: { Label(sort,systemImage:"arrow.up.arrow.down").font(.caption.bold()).foregroundStyle(ThemeStyle.accent(theme)) }
                    }
                    HStack {
                        Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                        TextField("Search songs, artists, albums",text:$query).autocorrectionDisabled()
                        if !query.isEmpty { Button { query="" } label: { Image(systemName:"xmark.circle.fill") }.foregroundStyle(.secondary).buttonStyle(RippleButtonStyle(radius:8)) }
                    }.padding(12).background(ThemeStyle.card(theme),in:RoundedRectangle(cornerRadius:14))
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack(spacing:8) {
                            ForEach(["All","Completed","New","Favorites"],id:\.self) { item in
                                Button {
                                    withAnimation(reduced ? nil:SongMenuMotion.filter) {filter=item;playlistFilter=nil}
                                } label: {
                                    Text(item).font(.caption.bold()).padding(.horizontal,14).padding(.vertical,9)
                                        .foregroundStyle(filter==item && playlistFilter==nil ? Color.black : Color.white)
                                        .background {
                                            ZStack {
                                                if filter==item && playlistFilter==nil {
                                                    Capsule().fill(ThemeStyle.accent(theme))
                                                        .matchedGeometryEffect(id:"library-filter-indicator",in:libraryFilterMotion)
                                                }else{Capsule().fill(Color.white.opacity(0.09))}
                                            }
                                        }
                                }.buttonStyle(RippleButtonStyle(radius:18,color:filter==item && playlistFilter==nil ? .black:ThemeStyle.accent(theme)))
                            }
                            ForEach(game.playlists){list in
                                Button {
                                    withAnimation(reduced ? nil:SongMenuMotion.filter) {playlistFilter=list.id;filter="All"}
                                } label: {
                                    Label(list.name,systemImage:"music.note.list").font(.caption.bold()).padding(.horizontal,14).padding(.vertical,9)
                                        .foregroundStyle(playlistFilter==list.id ? Color.black:Color.white)
                                        .background {
                                            ZStack {
                                                if playlistFilter==list.id {
                                                    Capsule().fill(ThemeStyle.accent(theme))
                                                        .matchedGeometryEffect(id:"library-filter-indicator",in:libraryFilterMotion)
                                                }else{Capsule().fill(Color.white.opacity(0.09))}
                                            }
                                        }
                                }.buttonStyle(RippleButtonStyle(radius:18,color:playlistFilter==list.id ? .black:ThemeStyle.accent(theme)))
                            }
                        }
                    }
                    Text("\(filteredTracks.count) tracks").font(.caption).foregroundStyle(.secondary)
                    if filteredTracks.isEmpty { Text("No matching tracks. Import music to get started.").font(.subheadline).foregroundStyle(.secondary) }
                    LazyVStack(spacing:10) { ForEach(filteredTracks) { track in trackRow(track) } }
                        .animation(reduced ? nil:SongMenuMotion.filter,value:filter)
                        .animation(reduced ? nil:SongMenuMotion.filter,value:playlistFilter)
                        .animation(reduced ? nil:SongMenuMotion.selection,value:sort)
                }
                Text("Audio and records are saved on this device.").font(.caption2).foregroundStyle(.secondary).frame(maxWidth:.infinity)
                }
            }.padding(.horizontal,22).padding(.vertical,24)
        }
        .onChange(of:artworkExpanded){expanded in
            if expanded {
                var t=Transaction(animation:nil);t.disablesAnimations=true
                withTransaction(t){reader.scrollTo("artworkTop",anchor:.top)}
            }
        }
        }
        }
    }
    @ViewBuilder private func selectedArtwork(size:CGFloat,cornerRadius:CGFloat=12)->some View {
        if let track=displayedTrack,Game.displayCoverURL(track) != nil || game.pendingCover == nil {
            SongArtwork(track:track,size:size,cornerRadius:cornerRadius).id(track.id)
                .transition(.opacity.combined(with:.scale(scale:0.96)))
        }else if let image=game.pendingCover{
            Image(uiImage:image).resizable().scaledToFill().frame(width:size,height:size).clipShape(RoundedRectangle(cornerRadius:cornerRadius))
                .transition(.opacity.combined(with:.scale(scale:0.96)))
        }else{
            RoundedRectangle(cornerRadius:cornerRadius).fill(menuAccent.opacity(0.10)).frame(width:size,height:size)
                .overlay{Image(systemName:"music.note").font(.title2).foregroundStyle(menuAccent)}
        }
    }
    func libraryStat(_ label:String,value:String,symbol:String,tint:Color) -> some View {
        HStack(spacing:10) {
            Image(systemName:symbol).font(.system(size:22,weight:.medium)).foregroundStyle(tint)
            VStack(alignment:.leading,spacing:3) {
                Text(value).font(.title2.bold()).monospacedDigit()
                Text(label).font(.system(size:9,weight:.bold)).tracking(0.8).foregroundStyle(.secondary)
            }
            Spacer(minLength:0)
        }.padding(13).frame(maxWidth:.infinity).background(ThemeStyle.panel(theme),in:RoundedRectangle(cornerRadius:18))
    }
    func trackRow(_ track:SavedTrack)->some View {
        LibrarySongRow(track:track,selected:(game.pendingTitle != nil ? game.pendingTrack?.id:game.selectedTrackID)==track.id,busy:game.loading,selectionNamespace:librarySelectionMotion,select:{game.select(track)},favorite:{game.toggleFavorite(track)},stats:{openTrackStatistics(track)},remove:{deleteTrack=track},addPlaylist:{playlistTrack=track})
            .transition(.opacity.combined(with:.offset(y:6)))
    }
    var playScreen: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let h = geo.size.height
            let w = width / 4
            let safeTop=UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.flatMap{$0.windows}.first(where:{$0.isKeyWindow})?.safeAreaInsets.top ?? 0
            let hudTop=max(h*0.055+6,max(safeTop,geo.safeAreaInsets.top)+4)
            ZStack(alignment: .topLeading) {
                ZStack {
                let reactiveFrame=game.reactiveColorFrame
                TileBackdrop(clock: game.clock, progress: max(0, min(1, game.clock / max(0.01,game.duration))), combo: game.combo, effect: game.hitEffect,beatPulse:game.beatPulse,particleSeed:game.backgroundSeed,motionFrame:game.motionFrame,reactiveColorFrame:reactiveFrame)
                    .frame(width: width, height: h)
                if GamePreferences.lyricWave,let timeline=game.lyricTicker{
                    BackgroundLyrics(timeline:timeline,clock:game.lyricTime,backgroundClock:game.clock,rate:game.playbackRate,opacity:GamePreferences.lyricOpacity,theme:theme,style:GamePreferences.lyricStyle,reactiveColorFrame:reactiveFrame)
                        .frame(width:width,height:h).allowsHitTesting(false)
                }
                TileBoard(notes: game.waitingForStart || game.stageRemaining>0 ? [] : game.notes, removed: game.removed,
                          successful: game.successful, clock: game.clock, duration: game.duration,
                          holds: game.displayHolds, releasedHolds:game.releasedHolds, failedNote: game.failedNote,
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
                                        if !game.failed {ScoreHUD(score:game.score,best:game.best,chain:game.perfectChain,effect:game.hitEffect,clock:game.clock,rate:game.playbackRate).frame(maxWidth:.infinity)}
                    if game.shieldRemaining > 0 {
                        ShieldBanner(remaining:game.shieldRemaining)
                    }
                }
                .padding(.horizontal, 15)
                .padding(.top,hudTop)
                .allowsHitTesting(false)
                if !spectrumEnabled && game.medalIndex > 0 && !game.waitingForStart && !game.failed && game.stageRemaining<=0 {
                    let age = (game.clock-game.medalAt)/max(0.01,game.playbackRate)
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
                if game.shieldRemaining > 0 && !game.failed {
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
                        PausePanel(track:game.library.first(where:{$0.id==game.selectedTrackID}),title:game.title,score:game.score,mode:game.difficulty.rawValue,progress:max(0,min(1,game.clock/max(0.01,game.duration))),medals:min(6,max(0,Int(game.medalProgress*6))),stage:game.stageLabel,resume:{game.togglePause()},restart:{game.start()},quit:{game.stop()})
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
                    FailureForeground(topInset:max(safeTop,geo.safeAreaInsets.top),bottomInset:max(geo.safeAreaInsets.bottom,12)){
                        FailurePanel(track:game.library.first(where:{$0.id==game.selectedTrackID}),title:game.title,mode:game.difficulty.rawValue,score:game.score,best:game.best,record:game.lastResult,newRecord:game.newRecordOnFailure,continueGame:{game.revive()},retry:{game.start()},quit:{game.stop()})
                    }
                    .zIndex(100)
                }
            }
        }.ignoresSafeArea().statusBarHidden(true)
    }

    var starTrack: some View {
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
