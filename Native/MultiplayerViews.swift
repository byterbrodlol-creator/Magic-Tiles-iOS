import SwiftUI
import UniformTypeIdentifiers
import QuartzCore

struct MPBridge: UIViewRepresentable {
    let client: MultiplayerClient
    func makeUIView(context: Context) -> UIView { client.bridgeView() }
    func updateUIView(_ uiView: UIView,context: Context) {}
}

private struct ConnectingOrbit:View{
    let accent:Color
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    var body:some View{
        TimelineView(.animation(minimumInterval:1.0/30,paused:reduced || phase != .active)){timeline in
            let angle=reduced ? 0:timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:1.5)/1.5*360
            Circle().trim(from:0.08,to:0.66)
                .stroke(accent,style:StrokeStyle(lineWidth:2,lineCap:.round))
                .rotationEffect(.degrees(angle))
        }
    }
}

struct MultiplayerLobby: View {
    @ObservedObject var client: MultiplayerClient
    @ObservedObject var game: Game
    @ObservedObject var accounts: AccountStore
    @ObservedObject var social:SocialStore
    let openFriends:()->Void
    let inviteFriend:(String)->Void
    let openProfile: ()->Void
    let close: ()->Void
    var profileFlying=false
    var profilePresented=false
    @AppStorage("MT.theme") private var theme="Classic"
    private var server:String{MultiplayerClient.defaultServer}
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var motion:Animation?{reduced ? nil:.easeOut(duration:0.20)}
    private var lobbyStage:Int{
        if client.room != nil{return 2}
        return client.active || client.busy || (entryPending && !createPending) ? 1:0
    }
    @State private var code=""
    @State private var chosen: UUID?
    @State private var difficulty=Difficulty.normal
    @State private var engine=ChartEngine.adaptive
    @State private var mode=MPMode.score
    @State private var sharing=false
    @State private var confirmSave=false
    @State private var manualAudio=false
    @State private var manualMap=false
    @State private var manualTransferOpen=false
    @State private var copied=false
    @State private var copyReset:Task<Void,Never>?
    @State private var copyPulse=false
    @State private var createPending=false
    @State private var entryPending=false
    @State private var requestedCode:String?
    @State private var connectTask:Task<Void,Never>?
    @State private var visiting:MPMember?
    @State private var songPicker=false
    @State private var pendingTrack:UUID?
    @State private var palette=ThemeStyle.fallbackAdaptive
    @State private var leaving=false
    @State private var returnedResultsKey:String?
    private struct MemberStyle {
        let appearance:ProfileAppearance
        let palette:ThemeStyle.Palette
    }
    @State private var memberStyles:[String:MemberStyle]=[:]
    private var memberStyleKey:String{
        guard let room=client.room else{return ""}
        return room.code+"|"+room.members.map(\.id).sorted().joined(separator:"|")
    }
    @MainActor private func loadMemberStyles() async{
        guard let room=client.room else{memberStyles=[:];return}
        let ids=Set(room.members.map(\.id))
        memberStyles=memberStyles.filter{ids.contains($0.key)}
        for member in room.members where member.id != accounts.owner && memberStyles[member.id] == nil{
            guard !Task.isCancelled else{return}
            do{
                let result=try await accounts.visitorProfile(member.id)
                guard !Task.isCancelled,client.room?.members.contains(where:{$0.id==member.id}) == true else{return}
                let p=result.profile
                let style=MemberStyle(appearance:ProfileAppearance.decode(p.appearance).simplified,
                                      palette:ThemeStyle.profilePalette(symbol:p.avatar,jpeg:p.avatarJpeg,accountID:p.id))
                memberStyles[member.id]=style
            }catch{
                // Failed public-profile lookups keep the safe default card.
                if Task.isCancelled{return}
            }
        }
    }
    private var appearance:ProfileAppearance{ProfileAppearance.decode(accounts.profile?.appearance).simplified}
    private var accent: Color {appearance.accent(palette)}
    private var connectionInk:Color{client.connected ? (spectrum ? Color.mint:Color.white.opacity(0.86)):Color.white.opacity(0.58)}
    private var spectrum:Bool{SpectrumStyle.enabled}
    private var spectrumInk:Color{SpectrumStyle.accent(accent)}
    private var panel:Color{spectrum ? SpectrumStyle.surface:Color.black.opacity(0.27)}
    private var selectedTrack:SavedTrack?{game.library.first{$0.id==chosen} ?? game.library.first{$0.fingerprint==client.room?.song?.audio.sha}}
    private var locked:Bool{client.busy || game.loading || !client.connected || sharing || songPicker}
    private var canStart:Bool{
        guard let room=client.room else{return false}
        return !locked && client.currentSongVerified && room.members.count>=2 && room.members.allSatisfy{$0.ready && $0.loaded && $0.online}
    }
    private var lobbyHeader:some View{
        HStack {
                    Button {if client.active{leaving=true}else if !client.busy && !entryPending{close()}} label:{Image(systemName:"chevron.left").frame(width:36,height:44)}
                        .buttonStyle(RippleButtonStyle(color:accent))
                    Text(spectrum ? (client.room == nil ? "MULTIPLAYER":"LOBBY"):"Multiplayer").font(.custom("AvenirNext-Heavy",size:28)).italic().accessibilityAddTraits(.isHeader)
                    Spacer(minLength:2)
                    HStack(spacing:4){
                        if spectrum{
                            Rectangle().fill(client.connected ? Color.mint:Color.white.opacity(0.45)).frame(width:7,height:7)
                        }else{Circle().fill(client.connected ? accent:Color.white.opacity(0.45)).frame(width:6,height:6)}
                        Text(client.connected ? "Online":client.room == nil ? "Connecting":"Reconnecting").font(.caption2.bold()).lineLimit(1)
                    }.foregroundStyle(connectionInk).opacity(client.active || client.busy ? 1:0)
                        .accessibilityHidden(!client.active && !client.busy)
                }
    }
    private var lobbyScroll:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:16){
                if !spectrum{lobbyHeader}
                ZStack(alignment:.top){
                    if let room=client.room { lobby(room).transition(reduced ? .identity:.roomArrival) }
                    else if lobbyStage==1 { connectingCard.transition(reduced ? .identity:.roomArrival) }
                    else { entry.transition(reduced ? .identity:.roomArrival) }
                }.animation(reduced ? nil:.linear(duration:0.32),value:lobbyStage)
                if !social.message.isEmpty {Text(social.message).font(.caption).foregroundStyle(accent)}
                if !client.status.isEmpty && (client.room != nil || (!client.active && !client.busy && !entryPending)) {
                    Text(client.status).font(.subheadline).foregroundStyle(.secondary)
                }
                if client.active && client.room != nil {
                    Button(role:.destructive){leaving=true}label:{
                        Label("Leave room",systemImage:"rectangle.portrait.and.arrow.right").font(.subheadline.bold()).frame(maxWidth:.infinity).padding(12)
                    }.buttonStyle(RippleButtonStyle(color:accent)).foregroundStyle(Color(red:1,green:0.66,blue:0.66))
                }
            }.padding(18).frame(maxWidth:580)
            .frame(maxWidth:.infinity)
        }
    }
    private var matchResultsKey:String?{
        guard let room=client.room,room.phase=="results",room.song != nil else{return nil}
        return room.code+"|"+String(room.round)
    }
    @ViewBuilder private var lobbySurface:some View{
        if spectrum,let room=client.room,let song=room.song,let key=matchResultsKey,returnedResultsKey != key{
            spectrumMatchResults(room,song:song).id(key)
        }else if spectrum{
            VStack(spacing:0){
                lobbyHeader.padding(.horizontal,18).padding(.vertical,8)
                    .frame(maxWidth:580).frame(maxWidth:.infinity)
                    .background(SpectrumStyle.base)
                lobbyScroll.clipped()
            }
        }else{lobbyScroll}
    }
    var body:some View{
        lobbySurface
        .background{
            ZStack{
                if spectrum{SpectrumStyle.base}
                else{
                    LinearGradient(colors:[ProfileAppearance.color(appearance.primary) ?? palette.accent,ProfileAppearance.color(appearance.secondary) ?? palette.accentDeep,palette.screen],startPoint:.topLeading,endPoint:.bottomTrailing)
                    Color.black.opacity(0.69)
                }
            }.ignoresSafeArea()
        }
        .tint(accent)
        .task(id:(accounts.profile?.id ?? "")+"|"+(accounts.profile?.avatarJpeg ?? "")){
            palette=ThemeStyle.profilePalette(symbol:accounts.profile?.avatar ?? "music.note",jpeg:accounts.profile?.avatarJpeg,accountID:accounts.profile?.id)
        }
        .task(id:memberStyleKey){await loadMemberStyles()}
        .onChange(of:client.room?.code){_ in chosen=nil;pendingTrack=nil;returnedResultsKey=nil;resetCopy()}
        .onChange(of:matchResultsKey){key in if key==nil{returnedResultsKey=nil}}
        .onChange(of:client.active){active in if !active{resetCopy()}}
        .onDisappear{resetCopy();connectTask?.cancel();entryPending=false;createPending=false}
        .fullScreenCover(item:$visiting){member in VisitorProfileView(accounts:accounts,member:member,social:social,onSocialInvite:inviteFriend)}
        .sheet(isPresented:Binding(get:{songPicker && !spectrum},set:{songPicker=$0}),onDismiss:{
            if pendingTrack != nil {sharing=true}
        }){
            MPTrackPicker(game:game,accent:accent,background:palette.screen,selected:chosen){track in
                pendingTrack=track.id;songPicker=false
            }
        }
        .fullScreenCover(isPresented:Binding(get:{songPicker && spectrum},set:{songPicker=$0}),onDismiss:publishConfirmedTrack){
            MPTrackPicker(game:game,accent:accent,background:palette.screen,selected:chosen){track in
                pendingTrack=track.id;songPicker=false
            }
        }
        .confirmationDialog("Share your track with this private room?",isPresented:$sharing,titleVisibility:.visible) {
            Button("Share and prepare"){
                if let track=game.library.first(where:{$0.id==pendingTrack}){
                    chosen=track.id
                    client.publish(track,difficulty:difficulty,engine:engine,mode:mode)
                }
                pendingTrack=nil
            }
            Button("Cancel",role:.cancel){pendingTrack=nil}
        } message: { Text("Participants can receive the original audio, cover, lyrics, and tile map. Use files you have permission to share.") }
        .confirmationDialog("Leave this room?",isPresented:$leaving,titleVisibility:.visible){
            Button("Leave room",role:.destructive){client.leave()}
            Button("Cancel",role:.cancel){}
        }
        .confirmationDialog("Save this song to your library?",isPresented:$confirmSave,titleVisibility:.visible) {
            Button("Save song") { client.saveSong() }
        } message: { Text("Save a copy if you have the right to use it.") }
        .fileImporter(isPresented:$manualAudio,allowedContentTypes:[.audio,.mpeg4Movie]) { result in
            if case .success(let url)=result { client.importAudio(url) }
        }
        .fileImporter(isPresented:$manualMap,allowedContentTypes:[.json]) { result in
            if case .success(let url)=result { client.importMetadata(url) }
        }
    }

    private func publishConfirmedTrack(){
        defer{pendingTrack=nil}
        guard !game.loading,client.host,client.connected,let track=game.library.first(where:{$0.id==pendingTrack}) else{return}
        chosen=track.id
        client.publish(track,difficulty:difficulty,engine:engine,mode:mode)
    }

    private func beginEntry(code:String?){
        guard !entryPending,!client.active,!client.busy else{return}
        requestedCode=code
        // The client sets busy synchronously; do not stage a second animated
        // createPending transition or delay the actual connection.
        client.enter(server:server,code:code)
    }

    private func resetCopy(){
        copyReset?.cancel();copyReset=nil;copied=false;copyPulse=false
    }
    private func copyCode(_ code:String){
        UIPasteboard.general.string=code
        UIImpactFeedbackGenerator(style:.light).impactOccurred()
        copyReset?.cancel()
        withAnimation(reduced ? nil:.easeOut(duration:0.14)){copied=true;copyPulse=true}
        copyReset=Task { @MainActor in
            try? await Task.sleep(nanoseconds:120_000_000)
            guard !Task.isCancelled else{return}
            withAnimation(reduced ? nil:.easeOut(duration:0.20)){copyPulse=false}
            try? await Task.sleep(nanoseconds:1_300_000_000)
            guard !Task.isCancelled else{return}
            withAnimation(reduced ? nil:.easeInOut(duration:0.20)){copied=false}
        }
    }

    @ViewBuilder private var connectingCard:some View{
        if spectrum{spectrumConnectingCard}else{legacyConnectingCard}
    }
    private var spectrumConnectingCard:some View{
        VStack(alignment:.leading,spacing:14){
            VStack(alignment:.leading,spacing:7){
                Text("PRIVATE MATCH / 02—04").font(.caption2.weight(.heavy)).tracking(1.5).foregroundStyle(spectrumInk)
                Text(requestedCode==nil ? "CREATING ROOM":"JOINING ROOM")
                    .font(.custom("AvenirNext-Heavy",size:30)).italic().lineLimit(2).minimumScaleFactor(0.7)
                if let requestedCode{Text(requestedCode).font(.system(.title2,design:.monospaced).weight(.bold)).tracking(3).foregroundStyle(spectrumInk)}
            }.frame(maxWidth:.infinity,alignment:.leading).padding(16)
                .background{SpectrumBannerPaint(palette:palette,number:"")}
            HStack(spacing:8){
                Rectangle().fill(client.connected ? Color.mint:spectrumInk).frame(width:7,height:7)
                Text(client.connected ? "PREPARING YOUR LOBBY":client.active ? "CONNECTING TO ROOM":"CONTACTING SERVER")
                    .font(.caption2.weight(.heavy)).tracking(0.8).foregroundStyle(.white)
                Spacer(minLength:0)
            }
            SpectrumConnectionSweep(accent:spectrumInk)
            if client.active{
                Button{client.leave()}label:{
                    HStack{
                        SpectrumIcon(symbol:"xmark",size:20)
                        Text("CANCEL").font(.subheadline.weight(.heavy)).italic()
                        Spacer(minLength:4)
                        SpectrumIcon(symbol:"arrow.right",size:20)
                    }.foregroundStyle(spectrumInk).padding(.horizontal,14).frame(minHeight:48)
                        .overlay{Rectangle().strokeBorder(spectrumInk.opacity(0.5))}
                }.buttonStyle(MenuMotionButtonStyle())
            }
        }.padding(14).background(SpectrumStyle.surface)
    }
    private var legacyConnectingCard:some View{
        VStack(spacing:18){
            if spectrum{
                HStack{
                    VStack(alignment:.leading,spacing:4){
                        Text("MULTIPLAYER").font(.caption.bold()).foregroundStyle(spectrumInk)
                        Text(requestedCode==nil ? "Creating room…":"Joining room…").font(.subheadline.bold())
                    };Spacer();ProgressView().tint(spectrumInk)
                }.padding(12).frame(height:52).background(SpectrumStyle.surface)
            }else{
            ZStack{
                Circle().strokeBorder(accent.opacity(0.13),lineWidth:1).frame(width:104,height:104)
                Circle().fill(accent.opacity(0.09)).frame(width:86,height:86)
                ConnectingOrbit(accent:accent).frame(width:86,height:86)
                Image(systemName:requestedCode==nil ? "person.2.fill":"arrow.right.to.line")
                    .font(.system(size:30,weight:.semibold)).foregroundStyle(accent)
            }.accessibilityHidden(true)
            }
            VStack(spacing:7){
                Text(requestedCode==nil ? "Creating room":"Joining room")
                    .font(.custom("AvenirNext-Heavy",size:26)).foregroundStyle(.white)
                Text(client.connected ? "Preparing your lobby…" : client.active ? "Connecting to your room…" : "Contacting the game server…")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if let requestedCode{
                    Text(requestedCode).font(.system(.title3,design:.monospaced).weight(.bold)).tracking(3).foregroundStyle(accent)
                }
            }
            HStack(spacing:7){
                Circle().fill(accent).frame(width:6,height:6)
                Text("SECURE CONNECTION").font(.caption2.bold()).tracking(1.2)
            }.foregroundStyle(accent.opacity(0.85))
            Button{client.leave()}label:{
                Label("Cancel",systemImage:"xmark").font(.subheadline.bold()).frame(maxWidth:.infinity).padding(12)
                    .foregroundStyle(.white.opacity(0.8)).background(Color.white.opacity(0.07),in:RoundedRectangle(cornerRadius:10))
            }.buttonStyle(RippleButtonStyle(color:accent))
                .opacity(client.active ? 1:0).disabled(!client.active).accessibilityHidden(!client.active)
        }.padding(.horizontal,18).padding(.vertical,30).frame(maxWidth:.infinity)
         .background(panel,in:RoundedRectangle(cornerRadius:16))
         .overlay{RoundedRectangle(cornerRadius:16).strokeBorder(accent.opacity(0.18),lineWidth:1)}
         .padding(.top,30)
    }

    @ViewBuilder private var entry:some View{
        if spectrum{spectrumEntry}else{legacyEntry}
    }
    private var spectrumEntry:some View{
        VStack(alignment:.leading,spacing:12){
            if let profile=accounts.profile{
                Button(action:openProfile){
                    HStack(spacing:10){
                        ProfileAvatar(symbol:profile.avatar,jpeg:profile.avatarJpeg,size:46,nickname:profile.nickname,accountID:profile.id).avatarAnchor().opacity(profileFlying ? 0:1)
                        VStack(alignment:.leading,spacing:4){
                            Text(profile.nickname).font(.headline.weight(.heavy)).foregroundStyle(.white)
                            Text("@"+profile.username).font(.caption).foregroundStyle(.secondary)
                        };Spacer();SpectrumIcon(symbol:"chevron.right",size:18).foregroundStyle(spectrumInk)
                    }.padding(12).background(SpectrumStyle.surface)
                }.buttonStyle(MenuMotionButtonStyle())
                VStack(alignment:.leading,spacing:8){
                    caption("PRIVATE MATCH / 02—04")
                    Text("PLAY TOGETHER.").font(.custom("AvenirNext-Heavy",size:32)).italic().lineLimit(2).minimumScaleFactor(0.7)
                    Text("Your music. Your friends.").font(.caption).foregroundStyle(.white.opacity(0.75))
                }.frame(maxWidth:.infinity,alignment:.leading).padding(16).background{SpectrumBannerPaint(palette:palette,number:"04")}
                Button{beginEntry(code:nil)}label:{SpectrumReadyLabel(title:"CREATE ROOM",accent:spectrumInk,animateOnAppear:false)}.buttonStyle(MenuMotionButtonStyle())
                Text("JOIN ROOM").font(.headline.weight(.heavy)).italic().padding(.top,8)
                VStack(alignment:.leading,spacing:8){
                    Text("Enter a friend's invitation code").font(.caption).foregroundStyle(.secondary)
                    TextField("000000",text:$code).keyboardType(.numberPad).font(.system(.title2,design:.monospaced).weight(.bold))
                        .padding(12).background(SpectrumStyle.base)
                        .onChange(of:code){code=String($0.filter{$0.isASCII && $0.isNumber}.prefix(6))}
                    Button{beginEntry(code:code)}label:{SpectrumReadyLabel(title:"JOIN MATCH",accent:spectrumInk,animateOnAppear:false)}
                        .buttonStyle(MenuMotionButtonStyle()).disabled(code.count != 6).opacity(code.count==6 ? 1:0.4)
                }.padding(12).background(SpectrumStyle.surface)
                Button(action:openFriends){
                    HStack{SpectrumIcon(symbol:"person.2",size:22);Text("Friends").font(.subheadline.bold());Spacer();Text("\(social.snapshot.online) online").font(.caption);SpectrumIcon(symbol:"chevron.right",size:16)}
                        .foregroundStyle(spectrumInk).padding(12).frame(minHeight:52).background(SpectrumStyle.surface)
                }.buttonStyle(MenuMotionButtonStyle())
            }else{
                Text("Sign in to play multiplayer.").font(.headline)
                Button(action:openProfile){SpectrumReadyLabel(title:"OPEN PROFILE",accent:spectrumInk,animateOnAppear:false)}.buttonStyle(MenuMotionButtonStyle())
            }
        }.disabled(client.busy || entryPending)
    }
    private var legacyEntry: some View {
        VStack(alignment:.leading,spacing:16) {
            VStack(alignment:.leading,spacing:12) {
                if let profile=accounts.profile{
                    Button(action:openProfile){
                        HStack{
                            ProfileAvatar(symbol:profile.avatar,jpeg:profile.avatarJpeg,size:50,nickname:profile.nickname,accountID:profile.id).avatarAnchor().opacity(profileFlying ? 0:1)
                            VStack(alignment:.leading){
                                Text(profile.nickname).font(.headline).foregroundStyle(.white)
                                Text("@"+profile.username).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName:"chevron.right").foregroundStyle(accent)
                        }
                    }.buttonStyle(.plain)
                    Button(action:openFriends){HStack{Label("Friends",systemImage:"person.2.fill");Spacer();Text("\(social.snapshot.online) online").font(.caption);Image(systemName:"chevron.right").font(.caption)}}
                        .font(.headline).foregroundStyle(accent).padding(12).background(accent.opacity(0.12),in:RoundedRectangle(cornerRadius:12)).buttonStyle(RippleButtonStyle(color:accent))
                    if spectrum{
                        VStack(alignment:.leading,spacing:10){
                            caption("PRIVATE MATCH / 02—04")
                            Text("PLAY\nTOGETHER.").font(.custom("AvenirNext-Heavy",size:35)).italic().lineSpacing(-3)
                            Text("Your music. Your friends.").font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity,alignment:.leading).padding(15)
                         .background{SpectrumBannerPaint(palette:palette,number:"04")}
                        Button{beginEntry(code:nil)}label:{SpectrumReadyLabel(title:"CREATE ROOM",accent:spectrumInk,animateOnAppear:false)}
                            .buttonStyle(MenuMotionButtonStyle())
                    }else{
                    Button {beginEntry(code:nil)} label:{
                        VStack(alignment:.leading,spacing:10){
                            Image(systemName:"person.badge.plus").font(.title)
                            Text("Create room").font(.custom("AvenirNext-Heavy",size:28))
                            Text("Host a private match · 2–4 players").font(.caption.bold())
                        }.frame(maxWidth:.infinity,alignment:.leading).padding(18)
                         .foregroundStyle(.black).background(LinearGradient(colors:[.white,accent],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:14))
                    }.buttonStyle(RippleButtonStyle(radius:14,color:accent))
                     .overlay{SelectedSongOutline(theme:theme,radius:18,paused:profilePresented).allowsHitTesting(false).accessibilityHidden(true)}
                    }

                    VStack(alignment:.leading,spacing:10){
                        Text("Join room").font(.title3.bold())
                        Text("Enter a friend's invitation code").font(.caption).foregroundStyle(.secondary)
                        TextField("000000",text:$code).keyboardType(.numberPad)
                            .font(.system(.title2,design:.monospaced).weight(.bold)).padding(12)
                            .background(Color.black.opacity(0.25),in:RoundedRectangle(cornerRadius:10))
                            .onChange(of:code) { code=String($0.filter{$0.isASCII && $0.isNumber}.prefix(6)) }
                        Button{beginEntry(code:code)}label:{
                            Label("Join match",systemImage:"arrow.right").font(.headline).frame(maxWidth:.infinity).padding(12)
                                .foregroundStyle(accent).background(accent.opacity(0.15),in:RoundedRectangle(cornerRadius:10))
                        }.buttonStyle(RippleButtonStyle(color:accent)).disabled(code.count != 6).opacity(code.count==6 ? 1:0.45)
                    }
                }else{
                    Text("Sign in to play multiplayer.").font(.headline)
                    Button("Open Profile",action:openProfile).buttonStyle(.borderedProminent)
                }
            }.padding(16).background(panel,in:RoundedRectangle(cornerRadius:16))
             .disabled(client.busy || entryPending)

        }
    }

    private func lobby(_ room: MPRoom) -> some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                VStack(alignment:.leading,spacing:3) {
                    Text("ROOM CODE").font(.caption2.bold()).tracking(1.5).foregroundStyle(accent)
                    Text(String(room.code.prefix(3))+" "+String(room.code.suffix(3))).font(.system(size:28,weight:.heavy,design:.monospaced))
                }
                Spacer()
                Button {
                    copyCode(room.code)
                } label: {
                    HStack(spacing:7){
                        Image(systemName:copied ? "checkmark":"doc.on.doc").font(.subheadline.bold()).frame(width:17)
                        Text(copied ? "Copied":"Copy").font(.subheadline.bold()).lineLimit(1)
                    }.frame(minWidth:76).padding(11).foregroundStyle(accent)
                     .background(accent.opacity(copied ? 0.21:0.13),in:RoundedRectangle(cornerRadius:spectrum ? 0:9))
                     .scaleEffect(copyPulse && !reduced ? 1.06:1)
                }.buttonStyle(RippleButtonStyle(color:accent)).accessibilityLabel("Copy room code")
            }.padding(14).background{
                if spectrum{SpectrumBannerPaint(palette:palette,number:"")}
                else{RoundedRectangle(cornerRadius:spectrum ? 0:13).fill(panel)}
            }
            if room.phase=="results", let song=room.song {
                if spectrum{
                    Text("MATCH COMPLETE").font(.title3.weight(.heavy)).italic()
                    Button{
                        withAnimation(reduced ? nil:.easeOut(duration:0.22)){returnedResultsKey=nil}
                    }label:{SpectrumReadyLabel(title:"MATCH RESULTS",accent:spectrumInk,animateOnAppear:false)}
                        .buttonStyle(MenuMotionButtonStyle())
                    ForEach(room.members){member in
                        spectrumResultMember(member,room:room,song:song,index:0)
                    }
                    if client.host{
                        Button(action:client.rematch){SpectrumReadyLabel(title:"REMATCH",accent:spectrumInk,animateOnAppear:false)}
                            .buttonStyle(MenuMotionButtonStyle()).disabled(!client.connected || client.busy)
                    }else{
                        Text("Waiting for the host to start a rematch.").font(.caption).foregroundStyle(.secondary)
                    }
                }else{
                Text(song.mode == .ensemble ? (room.members.allSatisfy{$0.stats.state=="finished" && $0.stats.miss==0} ? "Ensemble cleared":"Ensemble failed"):"Results").font(.title2.bold())
                if song.mode == .ensemble {
                    if spectrum{
                        VStack(alignment:.leading){
                            Text("TEAM SCORE").font(.caption2.bold()).tracking(1.2)
                            RollingNumber(value:room.members.reduce(0){$0+$1.stats.score},size:48,grouped:true,animateEntry:true).italic()
                        }.frame(maxWidth:.infinity,alignment:.leading).padding(13).foregroundStyle(.black)
                         .background(SpectrumSlant(left:0,right:0.10).fill(Color(white:0.94)))
                    }else{Text("Team score · \(room.members.reduce(0){$0+$1.stats.score})").font(.title3.bold()).foregroundStyle(accent)}
                    Text("One miss ends the entire match.").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(room.members) { member in
                    HStack {
                        Text(song.mode == .ensemble ? (song.role(member.id)?.title ?? "Part"):"#\(member.rank)").font(.caption).monospacedDigit().foregroundStyle(accent)
                        ProfileAvatar(symbol:member.avatar,jpeg:member.avatarJpeg,size:30,nickname:member.name,accountID:member.id)
                        Text(member.name).lineLimit(1)
                        Spacer()
                        Text(member.stats.score.formatted()).bold().monospacedDigit()
                        Text(member.stats.accuracy(song.noteCount(member.id)).formatted(.percent.precision(.fractionLength(1))))
                            .foregroundStyle(.secondary).monospacedDigit()
                    }.padding(12).background(panel,in:RoundedRectangle(cornerRadius:spectrum ? 0:10))
                }
                if client.host {
                    if SpectrumStyle.enabled{Button(action:client.rematch){SpectrumReadyLabel(title:"REMATCH",accent:SpectrumStyle.accent(accent))}.buttonStyle(.plain)}
                    else{Button("Rematch",action:client.rematch).buttonStyle(.borderedProminent)}
                }
                }
            } else {
                HStack{Text(spectrum ? "PLAYERS":"Players").font(.headline.weight(.heavy)).modifier(SpectrumConditionalItalic(enabled:spectrum));Spacer();Text("\(room.members.count) / 4").font(.caption).foregroundStyle(.secondary)}
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:9){
                    ForEach(0..<4,id:\.self){index in
                        let member=room.members.indices.contains(index) ? room.members[index]:nil
                        ZStack{
                            if let member{
                                memberRow(member,room:room).id(member.id)
                                    .transition(reduced ? .identity:.roomArrival)
                            }else{
                                Button(action:openFriends){
                                    VStack(spacing:9){
                                        Image(systemName:"person.badge.plus").font(.title2)
                                        Text(client.host && room.phase=="lobby" ? "Invite friend":"Empty slot").font(.caption)
                                    }.foregroundStyle(client.host && room.phase=="lobby" ? accent:Color.secondary).frame(maxWidth:.infinity).frame(height:132)
                                     .background(panel,in:RoundedRectangle(cornerRadius:spectrum ? 0:12))
                                     .overlay{RoundedRectangle(cornerRadius:spectrum ? 0:12).strokeBorder(accent.opacity(0.18),lineWidth:1)}
                                }.buttonStyle(RippleButtonStyle(radius:12,color:accent))
                                 .disabled(!client.host || room.phase != "lobby").transition(reduced ? .identity:.roomArrival)
                            }
                        }.frame(height:132)
                         .animation(reduced ? nil:.linear(duration:0.28),value:member?.id)
                    }
                }
                if room.phase=="lobby" { controls(room) }
                else {
                    Text("Match in progress").font(.title3.bold())
                    if let me=room.members.first(where:{$0.id==client.id}) {
                        Text(me.stats.state=="eliminated" ? "You’re out. The other players are still playing." : "Waiting for final results…")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // The result screen is a local presentation of the authoritative finished room.
    // Returning to Lobby does not reset results or bypass the host-only rematch.
    private func spectrumMatchResults(_ room:MPRoom,song:MPSong)->some View{
        let team=song.mode == .ensemble
        let ordered=team ? room.members:room.members.sorted{$0.rank<$1.rank}
        let local=room.members.first(where:{$0.id==client.id})
        let cleared=room.members.allSatisfy{$0.stats.state=="finished" && $0.stats.miss==0}
        let victory=local?.rank==1 && local?.stats.state != "left" && room.members.contains{$0.id != client.id && $0.stats.state != "left"}
        return VStack(spacing:0){
            HStack(spacing:10){
                VStack(alignment:.leading,spacing:4){
                    Text("MAGIC TILES / "+song.mode.rawValue.uppercased())
                        .font(.caption2.weight(.heavy)).tracking(1).foregroundStyle(.secondary)
                    Text("MATCH RESULTS").font(.custom("AvenirNext-Heavy",size:28)).italic()
                        .lineLimit(1).minimumScaleFactor(0.65).accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength:4)
                VStack(alignment:.trailing,spacing:3){
                    Text(String(room.members.count)+"/"+String(room.members.count)).font(.caption.weight(.heavy)).monospacedDigit()
                    Text("PLAYERS").font(.caption2).foregroundStyle(.secondary)
                }
            }.padding(.horizontal,18).padding(.vertical,10).background(SpectrumStyle.base)
            ScrollView{
                VStack(alignment:.leading,spacing:12){
                    spectrumResultBanner(song,count:room.members.count,outcome:team ? (cleared ? "TEAM CLEAR":"TEAM FAILED"):(victory ? "VICTORY":"MATCH OVER"))
                    spectrumResultSummary(room,song:song,local:local,cleared:cleared)
                    HStack{
                        Text(team ? "TEAM MEMBERS":"FINAL RANKING").font(.headline.weight(.heavy)).italic()
                        Spacer(minLength:4)
                        Text(song.mode.rawValue.uppercased()).font(.caption2.bold()).foregroundStyle(.secondary)
                    }.padding(.top,5)
                    ForEach(Array(ordered.enumerated()),id:\.element.id){entry in
                        spectrumResultMember(entry.element,room:room,song:song,index:entry.offset)
                    }
                    if team{Text("One miss ends the entire match.").font(.caption).foregroundStyle(.secondary)}
                    if !client.status.isEmpty{Text(client.status).font(.caption).foregroundStyle(.secondary)}
                    if !social.message.isEmpty{Text(social.message).font(.caption).foregroundStyle(spectrumInk)}
                    Button(role:.destructive){leaving=true}label:{
                        Label("Leave room",systemImage:"rectangle.portrait.and.arrow.right")
                            .font(.subheadline.bold()).frame(maxWidth:.infinity).frame(minHeight:44)
                            .foregroundStyle(Color(red:1,green:0.66,blue:0.66))
                    }.buttonStyle(MenuMotionButtonStyle())
                }.padding(.horizontal,18).padding(.bottom,12).frame(maxWidth:580).frame(maxWidth:.infinity)
            }.clipped()
            HStack(spacing:8){
                if client.host{
                    Button(action:client.rematch){
                        SpectrumReadyLabel(title:"REMATCH",accent:spectrumInk,trigger:room.round)
                    }.buttonStyle(MenuMotionButtonStyle()).disabled(!client.connected || client.busy)
                        .opacity(!client.connected || client.busy ? 0.45:1)
                }
                Button{
                    withAnimation(reduced ? nil:.easeOut(duration:0.22)){returnedResultsKey=matchResultsKey}
                }label:{
                    HStack(spacing:6){
                        Text("LOBBY").font(.subheadline.weight(.heavy)).italic()
                        SpectrumIcon(symbol:"arrow.right",size:18)
                    }.padding(.horizontal,14).frame(minHeight:52)
                        .frame(maxWidth:client.host ? nil:.infinity)
                        .background(SpectrumStyle.surface)
                }.buttonStyle(MenuMotionButtonStyle())
            }.padding(.horizontal,18).padding(.vertical,8).background(SpectrumStyle.base)
        }
    }
    private func spectrumResultBanner(_ song:MPSong,count:Int,outcome:String)->some View{
        VStack(alignment:.leading,spacing:8){
            Text("PRIVATE MATCH / "+song.difficulty.uppercased()).font(.caption2.weight(.heavy)).tracking(1.2).foregroundStyle(.white.opacity(0.78))
            Text(outcome).font(.custom("AvenirNext-Heavy",size:38)).italic().foregroundStyle(spectrumInk)
                .lineLimit(1).minimumScaleFactor(0.55)
            Text(song.title+" · "+song.artist).font(.subheadline.weight(.semibold))
                .foregroundStyle(.white).lineLimit(2)
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading).frame(minHeight:126)
            .background{SpectrumBannerPaint(palette:palette,number:String(format:"%02d",count))}
    }
    private func spectrumResultSummary(_ room:MPRoom,song:MPSong,local:MPMember?,cleared:Bool)->some View{
        let team=song.mode == .ensemble
        let title=team ? "TEAM SCORE":song.mode == .accuracy ? "YOUR ACCURACY":song.mode == .survival ? "YOUR PROGRESS":"YOUR SCORE"
        let value:Double=team ? Double(room.members.reduce(0){$0+$1.stats.score}):local.map{SpectrumMatchMetric.value($0,song:song)} ?? 0
        return HStack(spacing:12){
            VStack(alignment:.leading,spacing:4){
                Text(title).font(.caption2.weight(.heavy)).tracking(0.7)
                if team || local != nil{
                    SpectrumMatchCount(value:value,percent:!team && (song.mode == .accuracy || song.mode == .survival),size:30)
                }else{Text("—").font(.title.bold())}
            }.frame(maxWidth:.infinity,alignment:.leading)
                .padding(.leading,9).overlay(alignment:.leading){Rectangle().fill(Color.black).frame(width:2)}
            VStack(alignment:.leading,spacing:4){
                Text(team ? "RESULT":"POSITION").font(.caption2.weight(.heavy)).tracking(0.7)
                Text(team ? (cleared ? "CLEAR":"FAIL"):local.map{"#"+String(format:"%02d",$0.rank)} ?? "—")
                    .font(.system(size:30,weight:.heavy)).italic().lineLimit(1).minimumScaleFactor(0.6)
            }.frame(maxWidth:.infinity,alignment:.leading)
                .padding(.leading,9).overlay(alignment:.leading){Rectangle().fill(Color.black).frame(width:2)}
        }.padding(13).foregroundStyle(Color.black)
            .background{SpectrumSlant(left:0,right:0.035).fill(Color(red:0.941,green:0.937,blue:0.906))}
    }
    private func spectrumResultMember(_ member:MPMember,room:MPRoom,song:MPSong,index:Int)->some View{
        let mine=member.id==accounts.owner
        let memberAppearance=mine ? appearance:(memberStyles[member.id]?.appearance ?? ProfileAppearance())
        let memberPalette=mine ? palette:(memberStyles[member.id]?.palette ?? ThemeStyle.fallbackAdaptive)
        return SpectrumMatchMemberCard(member:member,song:song,appearance:memberAppearance,palette:memberPalette,
            matchAccent:spectrumInk,mine:mine,index:index,paused:profilePresented || visiting != nil,
            avatarHidden:profileFlying && mine){
                if mine{openProfile()}else{visiting=member}
            }
    }
    private func memberRow(_ member: MPMember,room: MPRoom) -> some View {
        let mine=member.id==accounts.owner
        let memberAppearance=mine ? appearance:(memberStyles[member.id]?.appearance ?? ProfileAppearance())
        let memberPalette=mine ? palette:(memberStyles[member.id]?.palette ?? ThemeStyle.fallbackAdaptive)
        let memberAccent=memberAppearance.accent(memberPalette)
        return VStack(spacing:5){
            Button {
                if member.id==accounts.owner{openProfile()}else{visiting=member}
            }label:{
                VStack(spacing:5){
                    ProfileAvatar(symbol:member.avatar,jpeg:member.avatarJpeg,size:49,nickname:member.name,accountID:member.id)
                        .background(GeometryReader{geo in Color.clear.preference(key:AvatarAnchorKey.self,value:member.id==accounts.owner ? geo.frame(in:.global):.zero)})
                        .padding(2).overlay{Circle().strokeBorder(member.ready ? Color.mint:memberAccent.opacity(0.5),lineWidth:1.5)}
                        .opacity(profileFlying && mine ? 0:1)
                    HStack(spacing:4){
                        Text(member.name).font(.subheadline.bold()).foregroundStyle(.white).lineLimit(1)
                        if member.id==room.host{Image(systemName:"crown.fill").font(.caption2).foregroundStyle(accent)}
                    }
                }
            }.buttonStyle(.plain)
            Text(room.song?.role(member.id)?.title ?? (member.online ? "\(member.ping) ms":"Offline")).font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.8)).lineLimit(1).minimumScaleFactor(0.7)
            HStack(spacing:4){
                if spectrum{Rectangle().fill(member.online && member.ready ? Color.black:Color.white.opacity(0.4)).frame(width:6,height:6)}
                else{Circle().fill(member.online && member.ready ? Color.black:Color.white.opacity(0.4)).frame(width:5,height:5)}
                Text(!member.online ? "Reconnecting":member.ready ? "Ready":member.download>0 && !member.loaded ? "Downloading":"Not ready")
            }.font(.caption2.bold()).foregroundStyle(spectrum && member.online && member.ready ? Color.black:Color.white)
                .frame(maxWidth:.infinity).padding(.vertical,5)
                .background(spectrum ? (member.online && member.ready ? Color.mint:Color.black.opacity(0.5)):Color.clear).lineLimit(1)
        }.frame(maxWidth:.infinity).frame(height:132)
         .background{
             ProfileBackdrop(palette:memberPalette,appearance:memberAppearance,seed:BackdropVariation.seed(member.id),
                             motionPaused:profilePresented || visiting != nil,compact:true)
                 .clipShape(RoundedRectangle(cornerRadius:spectrum ? 0:12))
         }
         .overlay{RoundedRectangle(cornerRadius:spectrum ? 0:12).strokeBorder(member.ready ? Color.mint.opacity(0.5):memberAccent.opacity(0.28),lineWidth:1)}
         .overlay(alignment:.topTrailing){
             if client.host && member.id != client.id && room.phase=="lobby" {
                 Button(role:.destructive){client.kick(member.id)}label:{Image(systemName:"xmark").font(.caption.bold()).frame(width:32,height:32)}
                     .buttonStyle(RippleButtonStyle(color:accent)).foregroundStyle(.secondary).accessibilityLabel("Remove \(member.name)")
             }
         }
    }
    private func controls(_ room:MPRoom)->some View {
        VStack(alignment:.leading,spacing:14){
            trackSection(room)
            if client.host && !spectrum { modeSection }
            if client.busy && !spectrum {
                HStack{ProgressView();Text("Preparing song…").font(.caption).foregroundStyle(.secondary)}
            }
            if room.song != nil {
                if !spectrum && (client.transfer != nil || (!client.host && !client.currentSongVerified) || client.canSave || client.host) {
                    legacyTransferSection
                }
                if let me=room.members.first(where:{$0.id==client.id}),client.currentSongVerified {
                    readyButton(me)
                }
            }
            if client.host { startSection(room) }
        }.disabled(!client.connected)
    }

    private func trackSection(_ room:MPRoom)->some View {
        VStack(alignment:.leading,spacing:14){
            HStack{
                Text(spectrum ? "SELECTED TRACK":"Selected track").font(.headline.weight(.heavy)).modifier(SpectrumConditionalItalic(enabled:spectrum))
                Spacer()
                if client.host{
                    Button{pendingTrack=nil;songPicker=true}label:{
                        Label(selectedTrack==nil ? "Choose":"Change",systemImage:"chevron.right").font(.caption.bold())
                    }.buttonStyle(RippleButtonStyle(color:accent)).foregroundStyle(accent).disabled(locked)
                }
            }
            VStack(alignment:.leading,spacing:13){
                trackHeader(room)
                if client.host {
                    Divider()
                    if spectrum{modeSection}
                    caption("DIFFICULTY")
                    if spectrum {
                        let values=Array(Difficulty.allCases)
                        SpectrumSegments(labels:values.map(\.rawValue),icons:[],selected:values.firstIndex(of:difficulty) ?? 0,accent:spectrumInk){i in difficulty=values[i];republish()}.disabled(locked)
                    }else{
                        HStack(spacing:5){
                            ForEach(Difficulty.allCases){value in
                                choice(value.rawValue,selected:difficulty==value){withAnimation(motion){difficulty=value};republish()}
                            }
                        }
                    }
                    caption("CHART ENGINE")
                    if spectrum{spectrumEngineChoices}else{
                        HStack(spacing:6){
                            ForEach(ChartEngine.selectable){value in
                                choice(value.rawValue,selected:engine==value){withAnimation(motion){engine=value};republish()}
                                    .disabled(mode == .ensemble && value != .phonon)
                                    .opacity(mode == .ensemble && value != .phonon ? 0.35:1)
                            }
                        }
                    }
                }else if let song=room.song{
                    songDetails(song)
                }
                if spectrum && room.song != nil{
                    Rectangle().fill(Color.white.opacity(0.10)).frame(height:1)
                    spectrumTransferSection
                }
            }.padding(14).background(panel,in:RoundedRectangle(cornerRadius:spectrum ? 0:13))
        }
    }

    private var spectrumEngineChoices:some View{
        HStack(spacing:8){
            ForEach(ChartEngine.selectable){value in
                Button{
                    withAnimation(reduced ? nil:SpectrumStyle.selection){engine=value};republish()
                }label:{
                    VStack(spacing:6){
                        EngineArtwork(engine:value).frame(width:54,height:54)
                        SpectrumSettingCaption(title:value.rawValue,selected:engine==value,accent:spectrumInk,large:true)
                    }.frame(maxWidth:.infinity).padding(5).modifier(SpectrumSettingsChoice(selected:engine==value,accent:spectrumInk))
                }.buttonStyle(MenuMotionButtonStyle()).disabled(locked || (mode == .ensemble && value != .phonon))
                    .opacity(mode == .ensemble && value != .phonon ? 0.35:1)
                    .accessibilityAddTraits(engine==value ? .isSelected:[])
            }
        }
    }
    private func songDetails(_ song:MPSong)->some View {
        let engineTitle=ChartEngine(rawValue:song.engine)?.rawValue ?? song.engine
        let details=[song.mode.rawValue,song.difficulty,engineTitle].joined(separator:" · ")
        return HStack(spacing:6){
            if song.engine == "Phonon"{EngineArtwork(engine:.phonon).frame(width:22,height:22)}
            Text(details).font(.caption.bold()).foregroundStyle(accent)
        }
    }

    private var modeSection:some View {
        VStack(alignment:.leading,spacing:14){
            caption("GAME MODE")
            if spectrum {
                let modes:[MPMode]=[.score,.survival,.accuracy,.ensemble]
                SpectrumSegments(labels:["Score","Survival","Accuracy","Ensemble"],icons:["trophy","heart","scope","music.note.list"],selected:modes.firstIndex(of:mode) ?? 0,accent:spectrumInk,height:56){i in
                    mode=modes[i];if mode == .ensemble{engine = .phonon};republish()
                }.disabled(locked)
            }else{
                HStack(spacing:7){
                    ForEach([MPMode.score,.survival,.accuracy,.ensemble]){value in modeButton(value)}
                }
            }
            if mode == .ensemble {
                VStack(alignment:.leading,spacing:6){
                    Text("PHONON / ENSEMBLE").font(.caption.bold()).tracking(1).foregroundStyle(spectrum ? spectrumInk:accent)
                    Text("Individual musical parts · shared team score.").font(.caption)
                    Divider()
                    Label("Why Phonon?",systemImage:"info.circle").font(.caption.bold())
                    Text("Phonon analyzes musical layers to assign different parts to each player. Adaptive does not support this feature. All players need a compatible Phonon 3 build.").font(.caption).foregroundStyle(.secondary)
                }.padding(10).background(SpectrumStyle.surface)
            }
        }
    }

    private func modeButton(_ value:MPMode)->some View {
        let selected=mode==value
        let icon=value == .ensemble ? "music.note.list":value == .score ? "trophy":value == .survival ? "heart.fill":"scope"
        let label=value == .ensemble ? "Ensemble":value == .score ? "Score":value == .survival ? "Survival":"Accuracy"
        return Button{withAnimation(motion){mode=value;if value == .ensemble {engine = .phonon}};republish()}label:{
            VStack(spacing:8){
                Image(systemName:icon)
                    .font(.system(size:value == .survival ? 29:25,weight:.regular))
                    .frame(width:34,height:34)
                Text(label).font(.caption.bold()).lineLimit(1)
            }.foregroundStyle(selected ? accent:Color.white)
                .frame(maxWidth:.infinity).padding(.vertical,15)
                .background(selected ? accent.opacity(0.13):panel,in:RoundedRectangle(cornerRadius:spectrum ? 0:12))
                .overlay{RoundedRectangle(cornerRadius:spectrum ? 0:12).strokeBorder(selected ? accent:Color.white.opacity(0.08))}
        }.buttonStyle(RippleButtonStyle(color:accent)).disabled(locked)
    }

    // Compact transfer controls live inside the selected track card.
    private var spectrumTransferSection:some View{
        VStack(alignment:.leading,spacing:4){
            if let progress=client.transfer{
                spectrumTransferProgress(progress)
            }else if !client.currentSongVerified && !client.host{
                if client.reusedAudio{
                    Text("Original audio verified").font(.caption).foregroundStyle(Color.mint)
                }
                Button(action:client.download){
                    HStack(spacing:8){
                        Text(client.reusedAudio ? "RECEIVE MATCH FILES":"RECEIVE SONG")
                            .font(.subheadline.weight(.heavy)).italic().lineLimit(1).minimumScaleFactor(0.75)
                        Spacer(minLength:4)
                        SpectrumIcon(symbol:"arrow.right",size:18)
                    }.foregroundStyle(SpectrumStyle.ink(spectrumInk))
                        .padding(.horizontal,12).frame(minHeight:44)
                        .background{SpectrumSlant(left:0,right:0.10).fill(spectrumInk)}
                        .contentShape(Rectangle())
                }.buttonStyle(MenuMotionButtonStyle())
                Button{
                    withAnimation(reduced ? nil:.spring(response:0.28,dampingFraction:0.78)){manualTransferOpen.toggle()}
                }label:{
                    HStack(spacing:8){
                        Text("Import manually").font(.caption.weight(.medium))
                        Spacer(minLength:4)
                        SpectrumIcon(symbol:"chevron.down",size:14)
                            .rotationEffect(.degrees(manualTransferOpen ? 180:0))
                    }.foregroundStyle(.white.opacity(0.75)).frame(minHeight:44).contentShape(Rectangle())
                }.buttonStyle(MenuMotionButtonStyle()).accessibilityValue(manualTransferOpen ? "Expanded":"Collapsed")
                if manualTransferOpen{
                    VStack(spacing:0){
                        Button{manualAudio=true}label:{
                            compactTransferAction("Import original audio",symbol:"music.note.list")
                        }.buttonStyle(MenuMotionButtonStyle())
                        Rectangle().fill(Color.white.opacity(0.10)).frame(height:1)
                        Button{manualMap=true}label:{
                            compactTransferAction("Import match files",symbol:"square.and.arrow.down")
                        }.buttonStyle(MenuMotionButtonStyle())
                    }.transition(reduced ? .identity:.opacity.combined(with:.offset(y:-4)))
                }
            }else if client.currentSongVerified{
                HStack(spacing:6){
                    SpectrumIcon(symbol:"checkmark",size:14).foregroundStyle(Color.mint)
                    Text("Files verified").font(.caption.weight(.semibold)).foregroundStyle(Color.mint)
                    Spacer(minLength:4)
                    if client.canSave{
                        Button{confirmSave=true}label:{
                            HStack(spacing:5){
                                SpectrumIcon(symbol:"square.and.arrow.down",size:16)
                                Text("Save song").font(.caption.weight(.semibold))
                            }.foregroundStyle(spectrumInk).frame(minHeight:44).contentShape(Rectangle())
                        }.buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Save to library")
                    }
                }.frame(minHeight:client.canSave ? 44:24)
            }else if client.canSave{
                Button{confirmSave=true}label:{
                    compactTransferAction("Save song",symbol:"square.and.arrow.down")
                }.buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Save to library")
            }
            if client.host{
                if let url=client.exportURL{
                    ShareLink(item:url){
                        compactTransferAction("Share match files",symbol:"square.and.arrow.up")
                    }.buttonStyle(MenuMotionButtonStyle())
                }else{
                    Button(action:client.exportMetadata){
                        compactTransferAction("Prepare manual match files",symbol:"square.and.arrow.up")
                    }.buttonStyle(MenuMotionButtonStyle())
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
            .onChange(of:client.room?.song?.id){_ in manualTransferOpen=false}
    }
    private func compactTransferAction(_ title:String,symbol:String)->some View{
        HStack(spacing:8){
            SpectrumIcon(symbol:symbol,size:17).foregroundStyle(spectrumInk)
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(2)
            Spacer(minLength:4)
            SpectrumIcon(symbol:"chevron.right",size:13).foregroundStyle(spectrumInk)
        }.frame(minHeight:44).contentShape(Rectangle())
    }
    private func spectrumTransferProgress(_ progress:MultiplayerClient.Transfer)->some View{
        let fraction=progress.fraction.isFinite ? min(1,max(0,progress.fraction)):0
        let amount=Int(Double(max(0,progress.size))*fraction)
        let speed=progress.bytesPerSecond.isFinite ? max(0,progress.bytesPerSecond):0
        let remaining=progress.remaining.flatMap{$0.isFinite && $0>=0 ? $0:nil}
        let speedLabel=speed>0 ? bytes(Int(min(speed,Double(Int32.max))))+"/s":"—"
        let timeLabel=remaining.map{String(Int(min($0.rounded(.up),Double(Int32.max))))+" s"} ?? "—"
        return VStack(alignment:.leading,spacing:4){
            HStack(spacing:6){
                Text(client.status.isEmpty ? "Receiving song":client.status)
                    .font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.85)).lineLimit(2)
                Spacer(minLength:4)
                Text(fraction.formatted(.percent.precision(.fractionLength(0))))
                    .font(.subheadline.weight(.heavy)).monospacedDigit().foregroundStyle(spectrumInk)
                Button(action:client.stopTransfer){
                    SpectrumIcon(symbol:"xmark",size:16).foregroundStyle(.secondary)
                        .frame(width:44,height:44).contentShape(Rectangle())
                }.buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Cancel transfer")
            }
            GeometryReader{geo in
                ZStack(alignment:.leading){
                    Rectangle().fill(SpectrumStyle.base)
                    Rectangle().fill(spectrumInk).frame(width:geo.size.width*CGFloat(fraction))
                }.clipped()
            }.frame(height:4)
                .animation(reduced ? nil:.linear(duration:0.22),value:fraction)
                .accessibilityLabel("Transfer progress").accessibilityValue(fraction.formatted(.percent.precision(.fractionLength(0))))
            HStack(spacing:6){
                Text(bytes(amount)+" / "+bytes(progress.size))
                Spacer(minLength:4)
                Text(speedLabel+" · "+timeLabel)
            }.font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
    }
    private var legacyTransferSection:some View {
        VStack(alignment:.leading,spacing:10){
            if let progress=client.transfer {
                        ProgressView(value:min(1,progress.fraction))
                        Text("\(Int(progress.fraction*100))% · \(bytes(progress.size))")
                            .font(.subheadline.monospacedDigit())
                        if let remaining=progress.remaining {
                            Text("\(bytes(Int(progress.bytesPerSecond)))/s · about \(Int(remaining.rounded(.up))) s remaining")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Button("Cancel Transfer",action:client.stopTransfer).buttonStyle(.bordered)
                    } else if !client.currentSongVerified, !client.host {
                        Button(client.reusedAudio ? "Receive Match Files":"Receive Song",action:client.download).buttonStyle(.borderedProminent).disabled(client.busy || !client.connected)
                        DisclosureGroup("Import manually") {
                            Button("Import original audio") { manualAudio=true }
                            Button("Import match files") { manualMap=true }
                        }.font(.subheadline)
                    }
                    if client.canSave { Button("Save to Library") { confirmSave=true }.buttonStyle(.bordered) }
                    if client.host {
                        if let url=client.exportURL { ShareLink(item:url) { Label("Share match files",systemImage:"square.and.arrow.up") } }
                        else { Button("Prepare manual match files",action:client.exportMetadata).font(.footnote) }
                    }
        }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(panel,in:RoundedRectangle(cornerRadius:spectrum ? 0:12))
    }

    private func readyButton(_ me:MPMember)->some View {
        let color=me.ready ? Color.mint:accent
        return Button{client.ready(!me.ready)}label:{
            if spectrum{
                SpectrumActionLabel(title:me.ready ? "READY · TAP TO CANCEL":"READY",icon:me.ready ? "checkmark":"plus",accent:SpectrumStyle.accent(color),primary:me.ready)
            }else{
            Label(me.ready ? "Ready · tap to cancel":"Ready",systemImage:me.ready ? "checkmark.circle.fill":"checkmark.circle")
                .font(.headline).frame(maxWidth:.infinity).padding(13)
                .foregroundStyle(color)
                .background(color.opacity(0.12),in:RoundedRectangle(cornerRadius:12))
            }
        }.buttonStyle(MenuMotionButtonStyle()).disabled(locked)
    }

    private func startSection(_ room:MPRoom)->some View {
        let hint=room.members.count<2 ? "At least 2 players required":room.song==nil ? "Choose a song to begin":canStart ? "All players are ready":"Waiting for all players to be ready"
        return VStack(spacing:12){
            if !client.currentSongVerified && !client.busy && chosen != nil{
                Button("Retry preparing song"){republish()}.font(.subheadline.bold()).foregroundStyle(accent)
            }
            if spectrum {
                if client.busy{
                    HStack{
                        VStack(alignment:.leading,spacing:4){
                            Text(engine.rawValue.uppercased()).font(.caption.bold()).foregroundStyle(spectrumInk)
                            Text(client.status.isEmpty ? "Preparing song…":client.status).font(.caption2).lineLimit(2)
                        };Spacer();ProgressView().tint(spectrumInk)
                    }.padding(.horizontal,12).frame(height:52).background(SpectrumStyle.surface).clipShape(SpectrumSlant(left:0,right:0.29))
                }else{
                    Button(action:client.start){SpectrumReadyLabel(title:"START MATCH",accent:spectrumInk,animateOnAppear:canStart,trigger:canStart ? 1:0)}
                        .buttonStyle(MenuMotionButtonStyle()).disabled(!canStart).opacity(canStart ? 1:0.4)
                }
            }else{
                Button(action:client.start){
                    Label("START MATCH",systemImage:"play.fill").font(.headline.bold()).frame(maxWidth:.infinity).padding(15)
                        .foregroundStyle(canStart ? Color.black:Color.white.opacity(0.4))
                        .background(canStart ? accent:Color.white.opacity(0.09),in:RoundedRectangle(cornerRadius:spectrum ? 0:12))
                }.buttonStyle(RippleButtonStyle(color:accent)).disabled(!canStart)
            }
            Text(hint).font(.caption).foregroundStyle(.secondary).frame(maxWidth:.infinity)
        }
    }

    @ViewBuilder private func trackHeader(_ room:MPRoom)->some View{
        if let track=selectedTrack,client.host || room.song?.audio.sha==track.fingerprint{
            HStack(spacing:12){
                SongArtwork(track:track,size:60,cornerRadius:spectrum ? 0:10)
                VStack(alignment:.leading,spacing:4){
                    Text(track.displayTitle).font(.headline).lineLimit(2)
                    Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Text(track.bpm.map{"\(Int($0.rounded())) BPM · "+track.timeLabel} ?? track.timeLabel).font(.caption2.bold()).foregroundStyle(accent)
                }
                Spacer(minLength:0)
            }
        }else if let song=room.song{
            HStack(spacing:12){
                MPRemoteArtwork(url:client.currentCoverURL,accent:accent)
                VStack(alignment:.leading,spacing:4){
                    Text(song.title).font(.headline).lineLimit(2)
                    Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Text("\(song.count) tiles · "+song.difficulty).font(.caption2.bold()).foregroundStyle(accent)
                }
                Spacer(minLength:0)
            }
        }else{
            Button{pendingTrack=nil;songPicker=true}label:{
                HStack(spacing:12){
                    Image(systemName:"music.note.list").font(.title2).foregroundStyle(accent).frame(width:58,height:58)
                        .background(accent.opacity(0.12),in:RoundedRectangle(cornerRadius:spectrum ? 0:10))
                    VStack(alignment:.leading,spacing:4){
                        Text(client.host ? "Choose from library":"Waiting for host").font(.headline).foregroundStyle(.white)
                        Text(client.host ? "Your music, your match":"The host will select a song").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if client.host{Image(systemName:"chevron.right").foregroundStyle(accent)}
                }
            }.buttonStyle(RippleButtonStyle(color:accent)).disabled(!client.host || locked)
        }
    }
    private func caption(_ title:String)->some View{
        Text(title).font(.caption2.bold()).tracking(1.3).foregroundStyle(accent)
    }
    private func choice(_ title:String,selected:Bool,action:@escaping ()->Void)->some View{
        Button(action:action){
            Text(title).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(selected ? Color.black:.white).frame(maxWidth:.infinity).padding(.vertical,11)
                .background(selected ? accent:Color.white.opacity(0.08),in:RoundedRectangle(cornerRadius:8))
        }.buttonStyle(RippleButtonStyle(color:accent)).disabled(locked)
    }
    private func republish(){
        guard let chosen,let track=game.library.first(where:{$0.id==chosen}) else{return}
        client.publish(track,difficulty:difficulty,engine:engine,mode:mode)
    }

    private func bytes(_ count: Int) -> String {
        ByteCountFormatter.string(fromByteCount:Int64(count),countStyle:.file)
    }
}

private struct MPTrackPicker:View {
    @ObservedObject var game:Game
    let accent:Color
    let background:Color
    let selected:UUID?
    let choose:(SavedTrack)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var query=""
    @State private var sort="Recent"
    @State private var sortOpen=false
    @State private var candidate:UUID?
    @State private var importingTrack=false
    @State private var importError=""
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var ink:Color{SpectrumStyle.accent(accent)}
    private var tracks:[SavedTrack]{
        let term=query.trimmingCharacters(in:.whitespacesAndNewlines)
        let list=game.library.filter{term.isEmpty || $0.displayTitle.localizedCaseInsensitiveContains(term) || $0.artist.localizedCaseInsensitiveContains(term)}
        return sort=="Title" ? list.sorted{$0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending}:list.sorted{($0.lastPlayed ?? $0.addedAt ?? .distantPast)>($1.lastPlayed ?? $1.addedAt ?? .distantPast)}
    }
    var body:some View{
        Group{if SpectrumStyle.enabled{spectrumBody}else{legacyBody}}
            .interactiveDismissDisabled(game.loading)
            .fileImporter(isPresented:$importingTrack,allowedContentTypes:[.audio,.mpeg4Movie],allowsMultipleSelection:false){result in
                switch result {
                case .success(let urls):if !game.loading{game.loadMany(urls)}
                case .failure(let error):importError=error.localizedDescription
                }
            }
    }
    @ViewBuilder private var importControl:some View {
        if game.loading {
            VStack(alignment:.leading,spacing:4){
                ProgressView(value:min(1,max(0,game.analysisProgress)))
                Text(game.status).font(.caption).foregroundStyle(.secondary)
                if game.canCancelAnalysis{Button("Cancel import",action:game.cancelAnalysis).font(.caption.bold())}
            }
        }else{
            Button{importError="";importingTrack=true}label:{
                if SpectrumStyle.enabled{SpectrumActionLabel(title:"Import audio",icon:"square.and.arrow.down",accent:ink)}
                else{Label("Import audio",systemImage:"square.and.arrow.down").frame(minHeight:44)}
            }.buttonStyle(MenuMotionButtonStyle())
            if !importError.isEmpty{Text(importError).font(.caption).foregroundStyle(.secondary)}
            else if game.status.hasPrefix("Audio import failed") || game.status.hasPrefix("Could not import"){Text(game.status).font(.caption).foregroundStyle(.secondary)}
        }
    }
    private var pickerHeader:some View{
        HStack(spacing:12){
            Button{if candidate != nil{withAnimation(reduced ? nil:.easeOut(duration:0.22)){candidate=nil}}else{dismiss()}}label:{
                SpectrumToolbarIcon(symbol:candidate==nil ? "xmark":"chevron.left",accent:ink)
            }.buttonStyle(MenuMotionButtonStyle()).accessibilityLabel(candidate==nil ? "Close":"Back")
            VStack(alignment:.leading,spacing:4){
                Text("MAGIC TILES / SPECTRUM").font(.caption2.weight(.heavy)).tracking(1).foregroundStyle(.secondary)
                Text(candidate==nil ? "CHOOSE A SONG":"SHARE TRACK").font(.custom("AvenirNext-Heavy",size:26)).italic().lineLimit(2)
            };Spacer(minLength:0)
        }.padding(.horizontal,16).padding(.vertical,8).background(SpectrumStyle.base)
    }
    private var searchPanel:some View{
        VStack(spacing:8){
            HStack(spacing:10){
                SpectrumIcon(symbol:"magnifyingglass",size:20).foregroundStyle(ink)
                TextField("Search songs or artists",text:$query).autocorrectionDisabled().tint(ink)
                if !query.isEmpty{
                    Button{query=""}label:{SpectrumIcon(symbol:"xmark",size:16).frame(width:44,height:44)}
                        .buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Clear search")
                }
            }.padding(.leading,12).padding(.trailing,4).frame(minHeight:48).background(SpectrumStyle.surface)
            HStack{
                Text("\(tracks.count) TRACKS").font(.caption2.weight(.heavy)).tracking(1).foregroundStyle(.secondary)
                Spacer()
                Button{withAnimation(reduced ? nil:.easeOut(duration:0.22)){sortOpen.toggle()}}label:{
                    HStack(spacing:7){
                        SpectrumIcon(symbol:"arrow.up.arrow.down",size:18)
                        Text(sort).font(.caption.weight(.heavy))
                        SpectrumIcon(symbol:"chevron.down",size:14).rotationEffect(.degrees(sortOpen ? 180:0))
                    }.foregroundStyle(ink).frame(minHeight:44)
                }.buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Sort: "+sort)
            }
            if sortOpen{
                SpectrumChoiceList(options:["Recent","Title"],selected:sort=="Recent" ? 0:1,accent:ink){i in
                    withAnimation(reduced ? nil:.spring(response:0.26,dampingFraction:0.77)){sort=i==0 ? "Recent":"Title";sortOpen=false}
                }.transition(.opacity.combined(with:.offset(y:-4)))
            }
        }.padding(.horizontal,16)
    }
    private func spectrumRow(_ track:SavedTrack)->some View{
        Button{
            withAnimation(reduced ? nil:.easeOut(duration:0.22)){candidate=track.id}
        }label:{
            HStack(spacing:12){
                SongArtwork(track:track,size:57,cornerRadius:0).padding(3)
                    .overlay{if selected==track.id{SpectrumCoverBorder(accent:ink,radius:0)}}
                VStack(alignment:.leading,spacing:4){
                    Text(track.displayTitle).font(.subheadline.weight(.heavy)).foregroundStyle(.white).lineLimit(1)
                    Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if let bpm=track.bpm{Text("\(Int(bpm.rounded())) BPM").font(.caption2.weight(.bold)).foregroundStyle(ink)}
                };Spacer(minLength:4)
                Text(track.timeLabel).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                SpectrumIcon(symbol:selected==track.id ? "checkmark":"chevron.right",size:16).foregroundStyle(ink)
            }.padding(.vertical,7).frame(minHeight:77).contentShape(Rectangle())
        }.buttonStyle(MenuMotionButtonStyle()).accessibilityAddTraits(selected==track.id ? .isSelected:[])
    }
    private var spectrumList:some View{
        VStack(spacing:0){
            searchPanel
            ScrollView{
                LazyVStack(spacing:0){
                    if tracks.isEmpty{Text(game.library.isEmpty ? "Import audio to add your first song.":"No matching songs.").font(.subheadline).foregroundStyle(.secondary).padding(24)}
                    ForEach(tracks){track in
                        spectrumRow(track)
                        Divider().overlay(Color.white.opacity(0.06))
                    }
                }.padding(.horizontal,16)
            }.scrollDismissesKeyboard(.interactively).clipped()
        }
    }
    private func sharePage(_ track:SavedTrack)->some View{
        ScrollView{
            VStack(alignment:.leading,spacing:14){
                HStack(spacing:12){
                    VStack(alignment:.leading,spacing:6){
                        Text("SELECTED TRACK").font(.caption2.weight(.heavy)).tracking(1).foregroundStyle(ink)
                        Text(track.displayTitle.uppercased()).font(.custom("AvenirNext-Heavy",size:24)).italic().lineLimit(3)
                        Text(track.artist+" · "+track.timeLabel).font(.caption).foregroundStyle(.white.opacity(0.75))
                    }.frame(maxWidth:.infinity,alignment:.leading)
                    SongArtwork(track:track,size:82,cornerRadius:0)
                }.padding(16).background{SpectrumBannerPaint(palette:ThemeStyle.current,number:"")}
                Text("PRIVATE ROOM").font(.headline.weight(.heavy)).italic()
                Text("Participants can receive the original audio, cover, lyrics, and tile map. Use files you have permission to share.")
                    .font(.subheadline).foregroundStyle(.secondary).padding(12).frame(maxWidth:.infinity,alignment:.leading).background(SpectrumStyle.surface)
                Button{choose(track)}label:{SpectrumReadyLabel(title:"SHARE AND PREPARE",accent:ink,animateOnAppear:false)}.buttonStyle(MenuMotionButtonStyle()).disabled(game.loading)
                Button{withAnimation(reduced ? nil:.easeOut(duration:0.22)){candidate=nil}}label:{SpectrumActionLabel(title:"Cancel",icon:"xmark",accent:ink)}.buttonStyle(MenuMotionButtonStyle())
            }.padding(16)
        }
    }
    private var spectrumBody:some View{
        VStack(spacing:0){
            pickerHeader
            if candidate==nil{importControl.padding(.horizontal,16)}
            ZStack{
                spectrumList.accessibilityHidden(candidate != nil).allowsHitTesting(candidate==nil)
                if let track=game.library.first(where:{$0.id==candidate}){
                    sharePage(track).frame(maxWidth:.infinity,maxHeight:.infinity).background(SpectrumStyle.base)
                        .transition(.offset(x:20).combined(with:.opacity))
                }
            }.clipped()
        }.background(SpectrumStyle.base.ignoresSafeArea()).preferredColorScheme(.dark)
    }
    private var legacyBody:some View{
        VStack(alignment:.leading,spacing:14){
            HStack{
                Text("Choose a song").font(.custom("AvenirNext-Heavy",size:26))
                Spacer()
                Button{dismiss()}label:{Image(systemName:"xmark").font(.headline).frame(width:44,height:44).background(Color.white.opacity(0.08),in:Circle())}.buttonStyle(RippleButtonStyle(color:accent))
            }
            HStack{
                Image(systemName:"magnifyingglass").foregroundStyle(accent)
                TextField("Search songs or artists",text:$query).autocorrectionDisabled()
                if !query.isEmpty{Button{query=""}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(RippleButtonStyle(color:accent))}
            }.padding(13).background(Color.white.opacity(0.08),in:RoundedRectangle(cornerRadius:11))
            HStack{
                Text("\(tracks.count) tracks").font(.caption.bold()).foregroundStyle(.secondary)
                Spacer()
                Menu{Button("Recent"){sort="Recent"};Button("Title"){sort="Title"}}label:{Label(sort,systemImage:"arrow.up.arrow.down").font(.caption.bold()).foregroundStyle(accent)}
            }
            importControl
            ScrollView{
                LazyVStack(spacing:7){
                    if tracks.isEmpty{Text(game.library.isEmpty ? "Import audio to add your first song.":"No matching songs.").font(.subheadline).foregroundStyle(.secondary).padding(24)}
                    ForEach(tracks){track in
                        Button{if !game.loading{choose(track)}}label:{
                            HStack(spacing:12){
                                SongArtwork(track:track,size:57,cornerRadius:SpectrumStyle.enabled ? 0:8)
                                    .padding(SpectrumStyle.enabled ? 3:0)
                                    .overlay{if SpectrumStyle.enabled && selected==track.id{SpectrumCoverBorder(accent:SpectrumStyle.accent(accent),radius:0)}}
                                VStack(alignment:.leading,spacing:4){
                                    Text(track.displayTitle).font(.headline).foregroundStyle(.white).lineLimit(1)
                                    Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    if let bpm=track.bpm{Text("\(Int(bpm.rounded())) BPM").font(.caption2).foregroundStyle(accent)}
                                }
                                Spacer(minLength:2)
                                Text(track.timeLabel).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                Image(systemName:selected==track.id ? "checkmark.circle.fill":"chevron.right").font(.caption.bold()).foregroundStyle(accent)
                            }.padding(10).background(Color.white.opacity(0.06),in:RoundedRectangle(cornerRadius:12))
                             .overlay{RoundedRectangle(cornerRadius:12).strokeBorder(!SpectrumStyle.enabled && selected==track.id ? accent:Color.clear)}
                        }.buttonStyle(RippleButtonStyle(color:accent))
                    }
                }
            }.scrollDismissesKeyboard(.interactively)
        }.padding(18).background(background.ignoresSafeArea()).preferredColorScheme(.dark).tint(accent)
    }
}
private struct MPRemoteArtwork:View {
    let url:URL?
    let accent:Color
    @State private var image:UIImage?
    var body:some View{
        ZStack{
            RoundedRectangle(cornerRadius:SpectrumStyle.enabled ? 0:10).fill(accent.opacity(0.15))
            if let image{Image(uiImage:image).resizable().scaledToFill()}
            else{Image(systemName:"music.note").font(.title2).foregroundStyle(accent)}
        }.frame(width:60,height:60).clipShape(RoundedRectangle(cornerRadius:SpectrumStyle.enabled ? 0:10))
        .task(id:url){
            image=nil
            guard let url else{return}
            let loaded=await Task.detached(priority:.utility){CoverCache.shared.image(url)}.value
            if !Task.isCancelled{image=loaded}
        }
    }
}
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
                    Text("TEAM \(teamScore) · \(teamCombo) COMBO").font(.caption.bold()).monospacedDigit().padding(6).background(ThemeStyle.panel(theme),in:Capsule())
                    Text(song.role(client.id)?.title ?? "Ensemble").font(.caption.bold()).foregroundStyle(ThemeStyle.accent(theme))
                }
                HStack(spacing:6) {
                    ForEach(ordered.filter{$0.id != client.id}) { member in
                        HStack(spacing:4) {
                            if song.mode != .ensemble && member.id==ordered.first?.id{Image(systemName:"crown.fill").foregroundStyle(ThemeStyle.accent(theme))}
                            else{ProfileAvatar(symbol:member.avatar,jpeg:member.avatarJpeg,size:16,nickname:member.name,accountID:member.id)}
                            Text(member.name).lineLimit(1)
                            Text(member.stats.state=="eliminated" ? "OUT":
                                 scoreMode ? member.stats.score.formatted():
                                 member.stats.accuracy(song.noteCount(member.id)).formatted(.percent.precision(.fractionLength(0))))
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
                        .allowsHitTesting(false).accessibilityLabel("Starting in \(max(1,Int(ceil(-game.clock)))) seconds")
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
private struct SpectrumConnectionSweep:View{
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
private enum SpectrumMatchMetric{
    static func value(_ member:MPMember,song:MPSong)->Double{
        switch song.mode{
        case .accuracy:return member.stats.accuracy(song.noteCount(member.id))
        case .survival:return min(1,max(0,member.stats.progress))
        case .score,.ensemble:return Double(member.stats.score)
        }
    }
    static func format(_ value:Double,percent:Bool)->String{
        percent ? value.formatted(.percent.precision(.fractionLength(1))):Int(value.rounded()).formatted()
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
private struct SpectrumMatchCount:View{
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
private struct SpectrumMatchMemberCard:View{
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
        if team{return song.role(member.id)?.title ?? "Part"}
        if song.mode == .survival{
            switch member.stats.state{
            case "finished":return "Finished"
            case "eliminated":return "Eliminated"
            case "left":return "Left match"
            default:return member.stats.state.capitalized
            }
        }
        if winner{return "WINNER"}
        return member.stats.accuracy(song.noteCount(member.id)).formatted(.percent.precision(.fractionLength(1)))+" accuracy"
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
            Text(detail).font(.caption2.weight(.medium)).foregroundStyle(.white.opacity(0.86))
                .lineLimit(2).minimumScaleFactor(0.75)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    private var metric:some View{
        VStack(alignment:.trailing,spacing:4){
            SpectrumMatchCount(value:SpectrumMatchMetric.value(member,song:song),percent:percent,size:25)
                .foregroundStyle(winner ? matchAccent:Color.white)
            Text(percent ? member.stats.score.formatted()+" pts":team ? "PART SCORE":"POINTS")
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
