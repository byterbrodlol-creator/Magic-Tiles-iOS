import SwiftUI
import UniformTypeIdentifiers
import QuartzCore

struct MPBridge: UIViewRepresentable {
    let client: MultiplayerClient
    func makeUIView(context: Context) -> UIView { client.bridgeView() }
    func updateUIView(_ uiView: UIView,context: Context) {}
}

struct MultiplayerLobby: View {
    @ObservedObject var client: MultiplayerClient
    @ObservedObject var game: Game
    @ObservedObject var accounts: AccountStore
    let openProfile: ()->Void
    let close: ()->Void
    @AppStorage("MT.theme") private var theme="Classic"
    @AppStorage("MT.multiplayer.server") private var server=MultiplayerClient.defaultServer
    @State private var code=""
    @State private var chosen: UUID?
    @State private var difficulty=Difficulty.normal
    @State private var engine=ChartEngine.classic
    @State private var mode=MPMode.score
    @State private var sharing=false
    @State private var confirmSave=false
    @State private var manualAudio=false
    @State private var manualMap=false
    @State private var copied=false
    @State private var visiting:MPMember?

    private var accent: Color { ThemeStyle.accent(theme) }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                HStack {
                    Button(action:close) { Image(systemName:"chevron.left").frame(width:44,height:44) }
                        .buttonStyle(.plain).disabled(client.active || client.busy)
                    Text("Multiplayer").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Spacer()
                }
                if let room=client.room { lobby(room) }
                else if client.active { ProgressView("Joining room…") }
                else { entry }
                if !client.status.isEmpty {
                    Text(client.status).font(.subheadline).foregroundStyle(.secondary)
                }
                if client.active {
                    Button("Leave Room",role:.destructive) { client.leave() }
                        .buttonStyle(.bordered)
                }
            }.padding(18).frame(maxWidth:580)
            .frame(maxWidth:.infinity)
        }
        .background(LinearGradient(colors:ThemeStyle.menu(theme),startPoint:.topLeading,endPoint:.bottomTrailing).ignoresSafeArea())
        .fullScreenCover(item:$visiting){member in VisitorProfileView(accounts:accounts,member:member)}
        .confirmationDialog("Share your track with this private room?",isPresented:$sharing,titleVisibility:.visible) {
            Button("Use song in room") {
                if let track=game.library.first(where:{$0.id==chosen}) {
                    client.publish(track,difficulty:difficulty,engine:engine,mode:mode)
                }
            }
        } message: { Text("Participants can receive the original audio, cover, lyrics, and tile map. Use files you have permission to share.") }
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

    private var entry: some View {
        VStack(alignment:.leading,spacing:16) {
            VStack(alignment:.leading,spacing:12) {
                if let profile=accounts.profile{
                    Button(action:openProfile){
                        HStack{
                            ProfileAvatar(symbol:profile.avatar,jpeg:profile.avatarJpeg,size:50)
                            VStack(alignment:.leading){
                                Text(profile.nickname).font(.headline).foregroundStyle(.white)
                                Text("@"+profile.username).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName:"chevron.right").foregroundStyle(accent)
                        }
                    }.buttonStyle(.plain)
                    Button {client.enter(server:server,code:nil)} label:{
                        VStack(alignment:.leading,spacing:10){
                            Image(systemName:"person.badge.plus").font(.title)
                            Text("Create room").font(.custom("AvenirNext-Heavy",size:28))
                            Text("Host a private match · 2–4 players").font(.caption.bold())
                        }.frame(maxWidth:.infinity,alignment:.leading).padding(18)
                         .foregroundStyle(.black).background(LinearGradient(colors:[.white,accent],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:14))
                    }.buttonStyle(RippleButtonStyle())
                    VStack(alignment:.leading,spacing:10){
                        Text("Join room").font(.title3.bold())
                        Text("Enter a friend's invitation code").font(.caption).foregroundStyle(.secondary)
                        TextField("000000",text:$code).keyboardType(.numberPad)
                            .font(.system(.title2,design:.monospaced).weight(.bold)).padding(12)
                            .background(Color.black.opacity(0.25),in:RoundedRectangle(cornerRadius:10))
                            .onChange(of:code) { code=String($0.filter{$0.isASCII && $0.isNumber}.prefix(6)) }
                        Button{client.enter(server:server,code:code)}label:{
                            Label("Join match",systemImage:"arrow.right").font(.headline).frame(maxWidth:.infinity).padding(12)
                                .foregroundStyle(accent).background(accent.opacity(0.15),in:RoundedRectangle(cornerRadius:10))
                        }.buttonStyle(.plain).disabled(code.count != 6).opacity(code.count==6 ? 1:0.45)
                    }
                }else{
                    Text("Sign in to play multiplayer.").font(.headline)
                    Button("Open Profile",action:openProfile).buttonStyle(.borderedProminent)
                }
            }.padding(16).background(ThemeStyle.panel(theme),in:RoundedRectangle(cornerRadius:16))
             .disabled(client.busy)
            DisclosureGroup("Server settings") {
                TextField("https://…workers.dev",text:$server).keyboardType(.URL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                if !MultiplayerClient.defaultServer.isEmpty {
                    Button("Restore default") { server=MultiplayerClient.defaultServer }.font(.footnote)
                }
            }
        }
    }

    private func lobby(_ room: MPRoom) -> some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                VStack(alignment:.leading,spacing:3) {
                    Text("ROOM CODE").font(.caption.bold()).foregroundStyle(.secondary)
                    Text(room.code).font(.system(.title,design:.monospaced).bold()).tracking(3)
                }
                Spacer()
                Button {
                    UIPasteboard.general.string=room.code;copied=true
                } label: { Label(copied ? "Copied":"Copy invite",systemImage:"doc.on.doc") }
                .buttonStyle(.bordered)
            }
            if !client.connected { Label("Reconnecting…",systemImage:"wifi.slash").foregroundStyle(.yellow) }
            if room.phase=="results", let song=room.song {
                Text("Results").font(.title2.bold())
                ForEach(room.members) { member in
                    HStack {
                        Text("#\(member.rank)").monospacedDigit().foregroundStyle(accent)
                        Image(systemName:member.avatar)
                        Text(member.name).lineLimit(1)
                        Spacer()
                        Text(member.stats.score.formatted()).bold().monospacedDigit()
                        Text(member.stats.accuracy(song.count).formatted(.percent.precision(.fractionLength(1))))
                            .foregroundStyle(.secondary).monospacedDigit()
                    }.padding(12).background(ThemeStyle.panel(theme),in:RoundedRectangle(cornerRadius:10))
                }
                if client.host { Button("Rematch",action:client.rematch).buttonStyle(.borderedProminent) }
            } else {
                HStack{Text("Players").font(.headline);Spacer();Text("\(room.members.count) / 4").font(.caption).foregroundStyle(.secondary)}
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:9){
                    ForEach(room.members) { member in memberRow(member,room:room) }
                    ForEach(0..<max(0,4-room.members.count),id:\.self){_ in
                        VStack(spacing:9){
                            Image(systemName:"person.badge.plus").font(.title2)
                            Text("Empty slot").font(.caption)
                        }.foregroundStyle(.secondary).frame(maxWidth:.infinity,minHeight:115)
                         .overlay{RoundedRectangle(cornerRadius:12).strokeBorder(accent.opacity(0.25),style:StrokeStyle(lineWidth:1,dash:[5,5]))}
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
        }.onChange(of:room.code) { _ in copied=false }
    }

    private func memberRow(_ member: MPMember,room: MPRoom) -> some View {
        VStack(spacing:6){
            Button {
                if member.id==accounts.owner{openProfile()}else{visiting=member}
            }label:{
                VStack(spacing:6){
                    ProfileAvatar(symbol:member.avatar,jpeg:member.avatarJpeg,size:55)
                        .padding(3).overlay{Circle().strokeBorder(member.ready ? Color.green:accent.opacity(0.4),lineWidth:1.5)}
                    Text(member.name).font(.headline).foregroundStyle(.white).lineLimit(1)
                }
            }.buttonStyle(.plain)
            HStack(spacing:4){
                if member.id==room.host{Text("Host").foregroundStyle(accent)}
                if !member.online{Text("Reconnecting")}
                else if member.ready{Text("Ready").foregroundStyle(.green)}
                else if member.download>0 && !member.loaded{Text("Downloading")}
                else{Text("Not ready")}
            }.font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            if member.online{Text("\(member.ping) ms").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)}
            if client.host && member.id != client.id && room.phase=="lobby" {
                Button(role:.destructive){client.kick(member.id)}label:{Image(systemName:"person.fill.xmark").font(.caption).padding(4)}
                    .buttonStyle(.plain).accessibilityLabel("Remove \(member.name)")
            }
        }.padding(9).frame(maxWidth:.infinity,minHeight:115).background(ThemeStyle.panel(theme),in:RoundedRectangle(cornerRadius:12))
    }

    private func controls(_ room: MPRoom) -> some View {
        VStack(alignment:.leading,spacing:12) {
            if client.host {
                Picker("Song",selection:$chosen) {
                    Text("Choose a song").tag(UUID?.none)
                    ForEach(game.library) { Text($0.displayTitle).tag(Optional($0.id)) }
                }
                Picker("Difficulty",selection:$difficulty) {
                    ForEach(Difficulty.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Chart engine",selection:$engine) {
                    ForEach(ChartEngine.allCases) { Text($0.title).tag($0) }
                }
                Picker("Game mode",selection:$mode) {
                    ForEach(MPMode.allCases) { Text($0.rawValue).tag($0) }
                }
                Button("Use Song") { sharing=true }.buttonStyle(.bordered)
                    .disabled(chosen==nil || client.busy || !client.connected)
                if client.busy { ProgressView() }
            }
            if let song=room.song {
                VStack(alignment:.leading,spacing:10) {
                    Text(song.title).font(.title3.bold())
                    Text([song.artist,song.difficulty,song.mode.rawValue].filter{!$0.isEmpty}.joined(separator:" · "))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let progress=client.transfer {
                        ProgressView(value:min(1,progress.fraction))
                        Text("\(Int(progress.fraction*100))% · \(bytes(progress.size))")
                            .font(.subheadline.monospacedDigit())
                        if let remaining=progress.remaining {
                            Text("\(bytes(Int(progress.bytesPerSecond)))/s · about \(Int(remaining.rounded(.up))) s remaining")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Button("Cancel Transfer",action:client.stopTransfer).buttonStyle(.bordered)
                    } else if !client.verified, !client.host {
                        Button(client.reusedAudio ? "Receive Match Files":"Receive Song",action:client.download).buttonStyle(.borderedProminent)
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
                    if let me=room.members.first(where:{$0.id==client.id}),client.verified {
                        Button(me.ready ? "Not Ready":"Ready") { client.ready(!me.ready) }
                            .buttonStyle(.borderedProminent)
                    }
                }.padding(14).frame(maxWidth:.infinity,alignment:.leading)
                 .background(ThemeStyle.panel(theme),in:RoundedRectangle(cornerRadius:14))
                if client.host {
                    Button("Start Match",action:client.start)
                        .buttonStyle(.borderedProminent)
                        .disabled(room.members.count<2 || !room.members.allSatisfy{$0.ready && $0.loaded && $0.online})
                }
            }
        }.disabled(!client.connected)
    }

    private func bytes(_ count: Int) -> String {
        ByteCountFormatter.string(fromByteCount:Int64(count),countStyle:.file)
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
                HStack(spacing:6) {
                    ForEach(ordered.filter{$0.id != client.id}) { member in
                        HStack(spacing:4) {
                            Image(systemName:member.id==ordered.first?.id ? "crown.fill":member.avatar)
                                .foregroundStyle(ThemeStyle.accent(theme))
                            Text(member.name).lineLimit(1)
                            Text(member.stats.state=="eliminated" ? "OUT":
                                 scoreMode ? member.stats.score.formatted():
                                 member.stats.accuracy(song.count).formatted(.percent.precision(.fractionLength(0))))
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
            if game.clock < -0.05 {
                Text("\(max(1,Int(ceil(-game.clock))))").font(.system(size:44,weight:.heavy,design:.rounded))
                    .monospacedDigit().padding(10).background(ThemeStyle.panel(theme),in:Circle())
                    .allowsHitTesting(false).accessibilityLabel("Starting in \(max(1,Int(ceil(-game.clock)))) seconds")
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
