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
    var cloud: CloudProgress? = nil
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var fraction:Double {cloud?.fraction ?? (progress.isFinite ? min(1,max(0,progress)):0)}
    var body:some View {
        VStack(alignment:.leading,spacing:8){
            HStack(spacing:9){
                if let engine {
                    EngineArtwork(engine:engine).frame(width:29,height:29).clipShape(RoundedRectangle(cornerRadius:6))
                }else{Image(systemName:cloud == nil ? "music.note":"icloud.and.arrow.down").frame(width:29,height:29)}
                VStack(alignment:.leading,spacing:2){
                    Text(L10n.notice(status)).font(.caption.bold()).lineLimit(2)
                        .contentTransition(.opacity)
                        .animation(reduced ? nil:.easeOut(duration:0.16),value:status)
                    if let engine{Text(L10n.text(engine.title)).font(.caption2).foregroundStyle(.secondary)}
                }.frame(maxWidth:.infinity,alignment:.leading)
                if engine != nil || cloud?.fraction != nil{Text(L10n.format("%lld%%", Int64(Int(fraction*100)))).font(.caption.monospacedDigit()).foregroundStyle(accent)}
                if canCancel{
                    Button(action:cancel){Image(systemName:"xmark").font(.caption.bold()).frame(width:44,height:44)}
                        .buttonStyle(MenuMotionButtonStyle(scale:0.92)).accessibilityLabel("Cancel analysis")
                }
            }.frame(height:44)
            if engine == nil && cloud?.fraction == nil{
                ProgressView().tint(accent).frame(maxWidth:.infinity)
            }else{
                GeometryReader{geo in
                    ZStack(alignment:.leading){
                        Capsule().fill(.white.opacity(0.12))
                        Capsule().fill(accent).frame(width:geo.size.width*CGFloat(fraction))
                            .animation(reduced ? nil:.easeOut(duration:0.15),value:fraction)
                    }
                }.frame(height:4)
                    .accessibilityLabel("Analysis progress").accessibilityValue(L10n.format("%lld percent", Int64(Int(fraction*100))))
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
private struct AppNavigation {
    var importing = false
    var reportSheet = false
    var settingsSheet=false
    var statsSheet=false
    var editorSheet=false
    var statsTrack:SavedTrack?
    var deleteTrack:SavedTrack?
    var playlistTrack:SavedTrack?
    var deleteError=""
    var socialPage:SocialPage?
    var pendingFriendInvite:String?
    var multiplayerOpen=false
    var spectrumTab=1
}

struct ContentView: View {
    @State private var navigation = AppNavigation()
    @AppStorage(FirstExperienceState.completedKey) private var firstExperienceCompleted = false
    @AppStorage(FirstExperienceState.tipsKey) private var firstExperienceTips = false
    @State private var firstExperiencePresented = false
    @State private var replayAfterSettings = false

    private func replayFirstExperience() {
        if navigation.settingsSheet {
            replayAfterSettings = true
            navigation.settingsSheet = false
        } else { firstExperiencePresented = true }
    }
    @AppStorage("MT.startupMode") private var startupMode = "game"
    @State private var musicMode = false
    @State private var musicTab = 1
    @State private var musicDockAccent: Color?
    @State private var startupModeApplied = false
    private var allowsModeSwitch: Bool {
        !game.loading && !game.playing && !navigation.multiplayerOpen && !spectrumPreview &&
        !profileSheet && !firstExperiencePresented && navigation.statsTrack == nil
    }
    private func applyStartupMode() {
        guard firstExperienceCompleted, !firstExperiencePresented, !startupModeApplied else { return }
        startupModeApplied = true
        musicMode = startupMode == "music"
    }
    @StateObject private var soloGame = Game()
    @StateObject private var onlineGame = Game()
    @StateObject private var multiplayer = MultiplayerClient()
    @StateObject private var accounts = AccountStore()
    @StateObject private var social = SocialStore()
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
    private var displayedTitle:String { game.pendingTitle ?? (displayedTrack == nil ? L10n.text(game.title) : game.title) }
    private var menuPalette:ThemeStyle.Palette {
        game.menuPalette(for:theme)
    }
    private var displayedArtist:String {game.pendingTitle != nil ? (game.pendingArtist ?? "") : (displayedTrack.map(L10n.artist) ?? L10n.text("Import or select a song"))}
    private func toggleArtwork(_ expanded:Bool){
        guard !expanded || displayedTrack != nil || game.pendingTitle != nil else{return}
        withAnimation(reduced ? nil : .spring(response:expanded ? 0.42:0.32,dampingFraction:expanded ? 0.88:1,blendDuration:0)){artworkExpanded=expanded}
    }
    private var game: Game { onlineGame.playing ? onlineGame:soloGame }
    @State private var playlistFilter:UUID?
    @State private var sourceFilter = CloudLibraryFilter.all
    @StateObject private var songs = CloudLibraryProjection()
    private var spectrumStatisticsOverlay:some View{
        GeometryReader{safe in
            let insets=safe.safeAreaInsets
            ZStack{
                if spectrumEnabled,let track=navigation.statsTrack{
                    TrackResultsScreen(game:game,trackID:track.id,onClose:{openTrackStatistics(nil)})
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                        .padding(insets)
                        .background(SpectrumStyle.base)
                        .transition(reduced ? .identity:.spectrumPageSweep(accent:SpectrumStyle.accent(menuAccent)))
                        .zIndex(30)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
                .ignoresSafeArea()
        }.allowsHitTesting(spectrumEnabled && navigation.statsTrack != nil)
    }
    private func openTrackStatistics(_ track:SavedTrack?){
        withAnimation(spectrumEnabled && !reduced ? .linear(duration:0.58):nil){navigation.statsTrack=track}
    }
    @AppStorage("MT.theme") private var theme="Classic"
    @State private var query = ""
    @State private var filter = "All"
    @State private var sort = "Recent"
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduced

    private func openSocial(_ page:SocialPage){
        guard !game.playing,!profileTransitioning else{return}
        if accounts.signedIn{social.message="";navigation.socialPage=page}
        else if !profileSheet{showProfile(from:profileAnchor)}
    }
    private func inviteFriend(_ id:String){
        guard accounts.signedIn,!game.playing else{return}
        if let room=multiplayer.room{
            guard multiplayer.host,room.phase=="lobby",room.members.count<4 else{social.message="Open your own available room to invite friends.";return}
            Task{await social.perform(accounts,"invite",SocialPayload(target:id,code:room.code),success:"Invitation sent.")}
        }else{
            guard !multiplayer.active,!multiplayer.busy else{social.message="Wait until your room is connected.";return}
            navigation.pendingFriendInvite=id;navigation.socialPage=nil;social.message=""
            if profileSheet{hideProfile()}
            navigation.multiplayerOpen=true
            multiplayer.enter(server:MultiplayerClient.defaultServer,code:nil)
        }
    }
    private func joinInvitation(_ notice:SocialNotice){
        guard !game.playing,notice.pending,let code=notice.roomCode else{social.message="Invitation expired.";return}
        guard !multiplayer.active,!multiplayer.busy else{social.message="Leave your current room before joining.";return}
        navigation.socialPage=nil;social.banner=nil
        if profileSheet{hideProfile()}
        navigation.multiplayerOpen=true
        multiplayer.enter(server:MultiplayerClient.defaultServer,code:code,invitation:notice.id)
    }
    private func socialHub(_ page:SocialPage)->some View{
        SocialHub(store:social,accounts:accounts,client:multiplayer,page:page,onInvite:inviteFriend,onJoin:joinInvitation,presentationPalette:navigation.multiplayerOpen || profileSheet ? ThemeStyle.followingProfile(profilePalette,appearance:ProfileAppearance.decode(accounts.profile?.appearance)):nil)
    }
    private func respondToBanner(_ notice:SocialNotice,accept:Bool){
        if notice.kind=="invite" && accept{joinInvitation(notice);return}
        social.banner=nil
        Task{
            if notice.kind=="invite"{await social.perform(accounts,"dismiss-invite",SocialPayload(id:notice.id))}
            else{await social.perform(accounts,accept ? "accept":"decline",SocialPayload(target:notice.actor.id))}
        }
    }

    private var gameModeScene: some View {
        ZStack {
            if !game.playing && !navigation.multiplayerOpen && spectrumEnabled {
                SpectrumStyle.base.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
            }else if !game.playing && !navigation.multiplayerOpen {
                AmbientMenuBackdrop(palette:menuPalette,paused:profileSheet || navigation.socialPage != nil || navigation.settingsSheet || navigation.editorSheet || artworkExpanded)
                    .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
                    .animation(reduced ? nil:SongMenuMotion.palette,value:game.artworkRevision)
                    .animation(reduced ? nil:SongMenuMotion.palette,value:game.pendingTitle)
                    .animation(reduced ? nil:SongMenuMotion.palette,value:game.pendingPalette != nil)
                    .animation(reduced ? nil:SongMenuMotion.palette,value:theme)
            }else{
                ThemeStyle.screen(theme).ignoresSafeArea().allowsHitTesting(false)
            }
            if navigation.multiplayerOpen && !onlineGame.playing {
                MultiplayerLobby(client:multiplayer,game:soloGame,accounts:accounts,social:social,openFriends:{openSocial(multiplayer.room == nil ? .friends:.invite)},inviteFriend:inviteFriend,openProfile:{showProfile(from:profileAnchor)},close:{withAnimation(reduced ? nil:.easeInOut(duration:0.25)){navigation.multiplayerOpen=false}},profileFlying:profileFlying,profilePresented:profileSheet).transition(.opacity.combined(with:.offset(x:16)))
            } else if game.playing {
                GameplayScreen(game:game,multiplayer:multiplayer,spectrumEnabled:spectrumEnabled,theme:theme)
                    .frame(maxWidth:UIDevice.current.userInterfaceIdiom == .pad ? 650:.infinity)
            } else { menu.frame(maxWidth:UIDevice.current.userInterfaceIdiom == .pad ? 850:.infinity) }
        }
    }

    var body: some View {
        SpectrumModeHost(
            musicMode: $musicMode, gameTab: $navigation.spectrumTab, musicTab: $musicTab,
            accent: musicMode ? musicDockAccent ?? spectrumAccent : spectrumAccent, canSwitch: allowsModeSwitch,
            showDock: spectrumEnabled && !game.playing && !navigation.multiplayerOpen,
            gameplayActive: game.playing
        ) {
            gameModeScene
        } musicScene: {
            OfflinePlayerView(game: soloGame, close: { musicMode = false }, embeddedTab: $musicTab,
                gameplayAudioActive: soloGame.playing || onlineGame.playing, reportAccent: { musicDockAccent = $0 },
                weeklyProfile: accounts.profile, openWeeklyProfile: { showProfile(from: $0) })
                .environment(\.weeklyProfilePalette, profilePalette)
        }
        .onPreferenceChange(AvatarAnchorKey.self){if !profileSheet && !$0.isEmpty && profileAnchor != $0{profileAnchor=$0}}
        .accessibilityHidden(profileSheet || (spectrumEnabled && navigation.statsTrack != nil))
        .allowsHitTesting(!profileSheet && (!spectrumEnabled || navigation.statsTrack == nil))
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
            if !game.playing,!profileSheet,navigation.socialPage==nil,let notice=social.banner{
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
        .sheet(isPresented: $navigation.importing) {
            SongDocumentPicker(onPick: { urls in
                game.loadMany(urls)
                navigation.importing = false
            }, onCancel: { navigation.importing = false })
                .ignoresSafeArea()
        }
        .sheet(isPresented:$navigation.reportSheet) { ChartReportView(reports:game.chartReports,bpm:game.detectedBPM,attacks:game.detectedAttacks) }
        .sheet(isPresented:$navigation.settingsSheet,onDismiss:{
            if replayAfterSettings { replayAfterSettings=false; firstExperiencePresented=true }
        }){GameSettings(game:game,openFirstExperience:replayFirstExperience)}
        .fullScreenCover(isPresented:$firstExperiencePresented){
            FirstExperienceView(game:soloGame,accounts:accounts){ tips in
                firstExperienceTips=tips
                firstExperienceCompleted=true
                firstExperiencePresented=false
                navigation.spectrumTab=1
            }
        }
        .task {
            guard !firstExperienceCompleted else { applyStartupMode(); return }
            if FirstExperienceState.shouldPresent(completed:firstExperienceCompleted,hasLibrary:!soloGame.library.isEmpty,signedIn:accounts.signedIn) {
                firstExperiencePresented=true
            } else { firstExperienceCompleted=true; applyStartupMode() }
        }
        .onChange(of:firstExperiencePresented){visible in if !visible{applyStartupMode()}}
        .sheet(isPresented:Binding(get:{navigation.statsSheet && !spectrumEnabled},set:{navigation.statsSheet=$0})){StatsScreen(game:game)}
        .fullScreenCover(isPresented:Binding(get:{navigation.statsSheet && spectrumEnabled},set:{navigation.statsSheet=$0})){StatsScreen(game:game)}
        .sheet(item:Binding<SavedTrack?>(get:{spectrumEnabled ? nil:navigation.statsTrack},set:{navigation.statsTrack=$0})){track in TrackResultsScreen(game:game,trackID:track.id)}
        .sheet(item:$navigation.playlistTrack){track in AddSongPlaylist(game:game,track:track)}
        .alert(L10n.text("Delete song?"),isPresented:Binding(get:{navigation.deleteTrack != nil},set:{if !$0{navigation.deleteTrack=nil}}),presenting:navigation.deleteTrack){track in
            Button("Delete",role:.destructive){navigation.deleteError=game.deleteSong(track);navigation.deleteTrack=nil}
            Button("Cancel",role:.cancel){navigation.deleteTrack=nil}
        }message:{track in Text(L10n.format("Remove %@ from this device? Its imported audio, local cover and custom maps will be deleted. Original source file and past results are kept.", track.displayTitle))}
        .alert("Could not delete",isPresented:Binding(get:{!navigation.deleteError.isEmpty},set:{if !$0{navigation.deleteError=""}})){Button("OK",role:.cancel){navigation.deleteError=""}}message:{Text(L10n.notice(navigation.deleteError))}
        .onChange(of:game.playlists.map{$0.id}){ids in if let id=playlistFilter,!ids.contains(id){playlistFilter=nil;filter="All"}}
        .fullScreenCover(isPresented:$navigation.editorSheet){MapEditor(game:game)}
        .sheet(item:Binding<SocialPage?>(get:{spectrumEnabled ? nil:navigation.socialPage},set:{navigation.socialPage=$0})){page in
            socialHub(page)
                .presentationDragIndicator(.visible)
        }
        .fullScreenCover(item:Binding<SocialPage?>(get:{spectrumEnabled ? navigation.socialPage:nil},set:{navigation.socialPage=$0})){page in
            socialHub(page)
        }
        .task(id:profilePaletteIdentity){prepareProfilePalette()}
        .onChange(of:customThemeRevision){_ in }
        .onChange(of:profileThemeRevision){_ in }
        .onChange(of:accounts.owner){value in
            social.bind(value);navigation.socialPage=nil;navigation.pendingFriendInvite=nil
            if value==nil && multiplayer.active {multiplayer.leave()}
        }
        .onChange(of:game.playing){playing in if playing{musicMode=false;navigation.socialPage=nil;social.banner=nil;artworkExpanded=false;resetSpectrumPreview()}}
        .onChange(of:navigation.multiplayerOpen){open in if open{musicMode=false}}
        .onChange(of:game.loading){loading in
            if !loading && game.selectedTrackID==nil && artworkExpanded{toggleArtwork(false)}
            if !loading && game.chartPlayable && game.cloudPreparation.retry == nil{spectrumSweepRevision += 1}
        }
        .onChange(of:multiplayer.room?.code){code in
            guard let code,let id=navigation.pendingFriendInvite,multiplayer.host else{return}
            navigation.pendingFriendInvite=nil
            Task{await social.perform(accounts,"invite",SocialPayload(target:id,code:code),success:"Invitation sent.")}
        }
        .onChange(of:multiplayer.busy){busy in
            if !busy && !multiplayer.active && navigation.pendingFriendInvite != nil{
                navigation.pendingFriendInvite=nil;social.message="Could not create an invitation room."
            }
        }
        .modifier(AppLifecycle(game:game,soloGame:soloGame,onlineGame:onlineGame,multiplayer:multiplayer,accounts:accounts,social:social))
    }
    private var songQuery: CloudSongQuery {
        .init(revision:game.songLibrary.revision,scope:sourceFilter,search:query,filter:filter,sort:sort,playlist:playlistFilter)
    }
    var filteredTracks: [SavedTrack] { songs.rows }
    // Keep individual song actions available in search, favorites and playlists.
    private var gameLibraryRows: [LibraryAlbumRow] {
        let groupAlbums = sort == "Recent" && filter == "All" && playlistFilter == nil
            && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (sourceFilter == .all || sourceFilter == .telegram)
        return SongLibrary.groupedRows(filteredTracks, playlists: groupAlbums ? game.playlists : [])
    }

    private func gameAlbumRow(_ album: SongPlaylist, cover: SavedTrack, index: Int? = nil) -> some View {
        let spectrum = index != nil
        return Button {
            sourceFilter = .all
            playlistFilter = album.id
        } label: {
            HStack(spacing: spectrum ? 10 : 12) {
                if let index {
                    Text(String(format: "%02d", index)).font(.caption2.weight(.heavy)).italic()
                        .monospacedDigit().foregroundStyle(.secondary).frame(width: 22, alignment: .leading)
                }
                PlaylistSleeve(list: album, tracks: [cover], size: spectrum ? 43 : 56)
                    .clipShape(RoundedRectangle(cornerRadius: spectrum ? 0 : 12))
                    .padding(spectrum ? 3 : 0)
                VStack(alignment: .leading, spacing: 4) {
                    Text(album.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(L10n.text("Album") + " · " + L10n.count("%lld tracks", album.fingerprints.count))
                        .font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    .frame(width: 44, height: 44).accessibilityHidden(true)
            }
            .padding(.horizontal, spectrum ? 4 : 12).frame(height: spectrum ? 68 : 104)
            .background(spectrum ? SpectrumStyle.base : ThemeStyle.card(theme),
                        in: RoundedRectangle(cornerRadius: spectrum ? 0 : 17))
            .overlay(alignment: .bottom) {
                if spectrum { Rectangle().fill(.white.opacity(0.08)).frame(height: 1) }
            }
            .contentShape(Rectangle())
        }.buttonStyle(MenuMotionButtonStyle())
    }

    var menu: some View {
        Group { if spectrumEnabled { spectrumMenu } else { libraryMenu } }
            .task(id:songQuery) { await songs.update(songQuery,game:game) }
    }


    private var spectrumMenu:some View {
        VStack(spacing:0){
            ZStack{
                if navigation.spectrumTab==1{
                    ScrollView(showsIndicators:false){
                        LazyVStack(alignment:.leading,spacing:0){
                            spectrumHeader("RHYTHM",subtitle:"MAGIC TILES / SPECTRUM"){
                                Button{navigation.importing=true}label:{SpectrumToolbarIcon(symbol:"plus",accent:.white,size:24)}
                                    .buttonStyle(MenuMotionButtonStyle()).disabled(game.loading).accessibilityLabel("Import music").experienceTip("import",available:!game.loading).experienceTip("files",available:!game.loading && soloGame.library.isEmpty)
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
                     .modifier(FirstExperienceSpotlight(accent:spectrumAccent))
                     .onPreferenceChange(SpectrumBannerAnchor.self){if !spectrumPreview{spectrumLibraryAnchors.banner=$0}}
                     .onPreferenceChange(SpectrumArtworkAnchor.self){if !spectrumPreview{spectrumLibraryAnchors.artwork=$0}}
                }else if navigation.spectrumTab==0{
                    spectrumProfileTab.modifier(FirstExperienceSpotlight(accent:spectrumAccent))
                }else{
                    GameSettings(game:game,embedded:true,openFirstExperience:replayFirstExperience)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)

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
                Text(L10n.text(subtitle)).font(.caption2.bold()).tracking(1.5).foregroundStyle(.secondary)
                Text(L10n.text(title)).font(.system(size:32,weight:.heavy)).italic().lineLimit(2)
            }
            Spacer(minLength:8)
            trailing()
        }
    }
    private var spectrumTrackNumber:String{
        guard let id=displayedTrack?.id,let index=game.library.firstIndex(where:{$0.id==id}) else{return "—"}
        return String(format:"%02d",index+1)
    }
    private func spectrumFramedArt(_ size:CGFloat)->some View{
        selectedArtwork(size:max(1,size-6),cornerRadius:0).padding(3)
            .overlay{SpectrumCoverBorder(accent:spectrumAccent,radius:0,paused:profileSheet || navigation.settingsSheet || navigation.socialPage != nil)}
            .modifier(SpectrumCoverPulse(trigger:displayedTrack?.id))
    }
    private var spectrumSongBanner:some View{
        HStack(spacing:12){
            VStack(alignment:.leading,spacing:8){
                Text(L10n.text("TRACK / ")+spectrumTrackNumber).font(.caption2.bold()).tracking(1.3).foregroundStyle(spectrumAccent)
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
                Text(L10n.text(title)).font(.caption2.bold()).tracking(0.5).lineLimit(1)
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
                Text(L10n.format("%lld%% speed", Int64(Int((game.difficulty.scrollSpeed/TileRules.speed*100).rounded())))).font(.caption2).foregroundStyle(.secondary)
            }
            let modes=Array(Difficulty.allCases)
            SpectrumSegments(labels:modes.map(\.rawValue),icons:[],selected:modes.firstIndex(of:game.difficulty) ?? 0,accent:spectrumAccent){index in
                game.changeDifficulty(modes[index])
            }.disabled(game.loading).experienceTip("difficulty",available:!game.loading && game.selectedTrackID != nil)
            HStack(spacing:8){
                SpectrumPlayControl(loading:game.loading,playable:game.chartPlayable,engine:game.analysisEngine,status:game.status,fraction:game.analysisProgress,accent:spectrumAccent,trigger:spectrumSweepRevision,action:game.playOrRetry,cloud:game.cloudPreparation.progress,retry:game.cloudPreparation.retry != nil).experienceTip("play",available:game.chartPlayable && !game.loading)
                if game.loading && game.canCancelAnalysis{
                    Button{game.cancelAnalysis()}label:{SpectrumIcon(symbol:"xmark",size:22).frame(width:52,height:52).overlay{Rectangle().strokeBorder(.white.opacity(0.25)).allowsHitTesting(false)}}
                        .buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Cancel analysis")
                }else{
                    Button{
                        resetSpectrumPreview()
                        withAnimation(reduced ? nil:.easeInOut(duration:0.25)){navigation.multiplayerOpen=true}
                    }label:{SpectrumIcon(symbol:"person.2.fill",size:24).frame(width:52,height:52).overlay{Rectangle().strokeBorder(.white.opacity(0.25)).allowsHitTesting(false)}}
                    .buttonStyle(MenuMotionButtonStyle()).disabled(game.loading).accessibilityLabel("Multiplayer").experienceTip("multi")
                }
            }
            HStack(spacing:8){
                Button{navigation.reportSheet=true}label:{SpectrumLabel(title:"Analysis",symbol:"waveform.path").frame(maxWidth:.infinity,minHeight:44)}.experienceTip("analysis",available:!game.loading && game.selectedTrackID != nil)
                Button{navigation.editorSheet=true}label:{SpectrumLabel(title:"Studio",symbol:"pencil.and.outline").frame(maxWidth:.infinity,minHeight:44)}.experienceTip("studio",available:!game.loading && game.selectedTrackID != nil)
                Button{openTrackStatistics(game.library.first(where:{$0.id==game.selectedTrackID}))}label:{SpectrumLabel(title:"Results",symbol:"chart.bar").frame(maxWidth:.infinity,minHeight:44)}.experienceTip("results",available:!game.loading && game.selectedTrackID != nil)
            }.font(.caption.bold()).foregroundStyle(.white.opacity(0.7)).buttonStyle(MenuMotionButtonStyle())
                .disabled(game.loading || game.selectedTrackID==nil).opacity(game.loading || game.selectedTrackID==nil ? 0.4:1)
            if !game.loading && (game.selectedTrackID==nil || !game.status.contains(" tiles")){
                Text(L10n.notice(game.status)).font(.caption).foregroundStyle(.secondary)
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
                CloudFilterMenu(scope:$sourceFilter,accent:spectrumAccent)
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
                        spectrumFilterChip(L10n.text(item),key:item){filter=item;playlistFilter=nil}
                    }
                    ForEach(game.playlists){list in
                        spectrumFilterChip(list.name,key:list.id.uuidString,icon:"music.note.list"){playlistFilter=list.id;filter="All"}
                    }
                }.padding(.horizontal,2)
                 .animation(reduced ? nil:SpectrumStyle.selection,value:spectrumFilterKey)
            }
            Text(L10n.count("%lld tracks", tracks.count)).font(.caption2).foregroundStyle(.secondary)
            if tracks.isEmpty{Text("No matching tracks. Import music to get started.").font(.subheadline).foregroundStyle(.secondary)}
        }.padding(.bottom,8)
        // Direct children of the outer LazyVStack; keep original row geometry.
        ForEach(Array(gameLibraryRows.enumerated()),id:\.element.id){entry in
            let track=entry.element.track
            if let album=entry.element.album {
                gameAlbumRow(album,cover:track,index:entry.offset+1).modifier(SpectrumLibraryScrollMotion())
            } else {
                let count=medals[track.fingerprint] ?? (0,0)
                SpectrumSongRow(track:track,index:entry.offset+1,stars:count.0,crowns:count.1,selected:(game.pendingTitle != nil ? game.pendingTrack?.id:game.selectedTrackID)==track.id,busy:game.loading,accent:spectrumAccent,select:{game.select(track)},favorite:{game.toggleFavorite(track)},stats:{openTrackStatistics(track)},remove:{navigation.deleteTrack=track},addPlaylist:{navigation.playlistTrack=track})
                    .modifier(SpectrumLibraryScrollMotion())
            }
        }
    }
    private var spectrumLibraryMedals:[String:(Int,Int)]{
        spectrumLibraryMedalIndex(game.history)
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
                                Text(p.nickname).font(L10n.font("AvenirNext-Heavy", size: 28)).lineLimit(2).minimumScaleFactor(0.65)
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
                Button{navigation.statsSheet=true}label:{SpectrumLabel(title:"Statistics",symbol:"chart.bar").frame(maxWidth:.infinity,alignment:.leading).padding(14).background(SpectrumStyle.surface)}.buttonStyle(MenuMotionButtonStyle())
                Button{showProfile(from:profileAnchor,portal:spectrumBanner,publicPreview:true)}label:{SpectrumLabel(title:"View and edit profile",symbol:"person.crop.circle").frame(maxWidth:.infinity,alignment:.leading).padding(14).background(SpectrumStyle.surface)}.buttonStyle(MenuMotionButtonStyle()).experienceTip("profile")
                Button{openSocial(.friends)}label:{SpectrumLabel(title:"Friends",symbol:"person.2.fill").frame(maxWidth:.infinity,alignment:.leading).padding(14).background(SpectrumStyle.surface)}.buttonStyle(MenuMotionButtonStyle()).experienceTip("friends")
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
                        spectrumHeader(L10n.format("TRACK %@", spectrumTrackNumber),subtitle:"SPECTRUM / SELECTED TRACK"){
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
        let tracks = filteredTracks
        return GeometryReader { geo in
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
                                Text(accounts.profile?.nickname ?? L10n.text("Your profile")).font(L10n.font("AvenirNext-Heavy", size: 25)).lineLimit(1).minimumScaleFactor(0.65)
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
                    Button { navigation.settingsSheet=true } label: {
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
                    Button{navigation.statsSheet=true}label:{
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
                        Text(L10n.format("BEST %lld", Int64(game.best))).font(.caption.bold()).foregroundStyle(ThemeStyle.medal)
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
                            .accessibilityLabel(artworkExpanded ? L10n.text("Collapse artwork"):L10n.text("Expand artwork"))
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
                                Text(track.timeLabel + (!game.loading ? (game.detectedBPM.map{L10n.format(" · %lld BPM", Int64(Int($0.rounded())))} ?? ""):""))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }.id("selectedArtwork")
                        .animation(reduced ? nil:.easeInOut(duration:0.22),value:displayedTitle)
                    ZStack(alignment:.leading){
                        HStack(spacing:16) {
                            Button { navigation.reportSheet=true } label:{Label("Analysis",systemImage:"waveform.path")}
                            Button { navigation.editorSheet=true } label:{Label("Studio",systemImage:"pencil.and.outline")}
                            Button { openTrackStatistics(game.library.first(where:{$0.id==game.selectedTrackID})) } label:{Label("Results",systemImage:"chart.bar")}
                        }.font(.caption.bold()).foregroundStyle(menuAccent)
                            .buttonStyle(MenuMotionButtonStyle(scale:0.95))
                            .frame(maxWidth:.infinity)
                            .opacity(game.loading ? 0 : (game.selectedTrackID==nil ? 0.35:1))
                            .disabled(game.loading || game.selectedTrackID==nil)
                            .accessibilityHidden(game.loading)
                        if game.loading {
                            MenuAnalysisProgress(engine:game.analysisEngine,status:game.status,progress:game.analysisProgress,accent:menuAccent,canCancel:game.canCancelAnalysis,cancel:game.cancelAnalysis,cloud:game.cloudPreparation.progress)
                                .transition(.opacity)
                        }
                    }.frame(height:60,alignment:.leading)
                        .animation(reduced ? nil:.easeInOut(duration:0.22),value:game.loading)
                    if !game.loading && game.selectedTrackID==nil {
                        Text(L10n.notice(game.status)).font(.caption).foregroundStyle(.secondary)
                    }else if !game.loading && !game.status.contains(" tiles"){
                        Text(L10n.notice(game.status)).font(.caption).foregroundStyle(.secondary)
                    }
                    if !game.loading && !game.chartPlayable && !game.notes.isEmpty{
                        Text("Chart has structural issues. See analysis.").font(.caption2).foregroundStyle(ThemeStyle.warning)
                    }
                    HStack {
                        Text("Difficulty").font(.subheadline.bold())
                        Spacer()
                        Text(L10n.count("%lld tiles", game.notes.count)).font(.caption).foregroundStyle(.secondary)
                            .opacity(game.loading ? 0:1).accessibilityHidden(game.loading)
                    }
                    HStack(spacing:3) {
                        ForEach(Difficulty.allCases) { mode in
                            Button { game.changeDifficulty(mode) } label: {
                                Text(L10n.text(mode.rawValue)).font(.system(size:12,weight:.bold))
                                    .frame(maxWidth:.infinity,minHeight:44)
                                    .foregroundStyle(game.difficulty == mode ? Color.black : Color.white)
                                    .background{
                                        if game.difficulty==mode{
                                            DifficultySelectionHighlight(accent:menuAccent,colors:menuPalette.ring,paused:profileSheet || navigation.socialPage != nil || navigation.settingsSheet || navigation.editorSheet)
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
                    Text(L10n.format("%lld%% scroll speed · Best %lld", Int64(Int((game.difficulty.scrollSpeed/TileRules.speed*100).rounded())), Int64(game.best)))
                        .font(.caption).foregroundStyle(.secondary).opacity(game.loading ? 0:1)
                        .accessibilityHidden(game.loading)
                    Button {game.playOrRetry()}label:{
                        Label(L10n.text(game.cloudPreparation.retry == nil ? "Play" : "RETRY"),systemImage:"play.fill").font(.headline).frame(maxWidth:.infinity).padding(14)
                            .foregroundStyle(.black).background(menuAccent,in:RoundedRectangle(cornerRadius:10))
                    }.buttonStyle(MenuMotionButtonStyle(scale:0.965)).disabled((!game.chartPlayable && game.cloudPreparation.retry == nil) || game.loading)
                        .opacity((!game.chartPlayable && game.cloudPreparation.retry == nil) || game.loading ? 0.32:1)
                        .animation(reduced ? nil:.easeOut(duration:0.26),value:game.loading)
                    if !artworkExpanded {
                        HStack(spacing:8){
                            Button {navigation.importing=true}label:{
                                Label("Import music",systemImage:"plus.circle").font(.caption.bold())
                                    .frame(maxWidth:.infinity,minHeight:44)
                                    .background(menuAccent.opacity(0.10),in:RoundedRectangle(cornerRadius:9))
                            }.buttonStyle(MenuMotionButtonStyle()).disabled(game.loading)
                            Button {withAnimation(reduced ? nil:.easeInOut(duration:0.25)){navigation.multiplayerOpen=true}}label:{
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
                        CloudFilterMenu(scope:$sourceFilter,accent:menuAccent)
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
                                    Text(L10n.text(item)).font(.caption.bold()).padding(.horizontal,14).padding(.vertical,9)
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
                    Text(L10n.count("%lld tracks", tracks.count)).font(.caption).foregroundStyle(.secondary)
                    if tracks.isEmpty { Text("No matching tracks. Import music to get started.").font(.subheadline).foregroundStyle(.secondary) }
                    legacyGameRows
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
    private var legacyGameRows: some View {
        LazyVStack(spacing: 10) {
            ForEach(gameLibraryRows) { row in
                if let album = row.album { gameAlbumRow(album, cover: row.track) }
                else { trackRow(row.track) }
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
                Text(L10n.text(label)).font(.system(size:9,weight:.bold)).tracking(0.8).foregroundStyle(.secondary)
            }
            Spacer(minLength:0)
        }.padding(13).frame(maxWidth:.infinity).background(ThemeStyle.panel(theme),in:RoundedRectangle(cornerRadius:18))
    }
    func trackRow(_ track:SavedTrack)->some View {
        LibrarySongRow(track:track,selected:(game.pendingTitle != nil ? game.pendingTrack?.id:game.selectedTrackID)==track.id,busy:game.loading,selectionNamespace:librarySelectionMotion,select:{game.select(track)},favorite:{game.toggleFavorite(track)},stats:{openTrackStatistics(track)},remove:{navigation.deleteTrack=track},addPlaylist:{navigation.playlistTrack=track})
            .transition(.opacity.combined(with:.offset(y:6)))
    }
}
