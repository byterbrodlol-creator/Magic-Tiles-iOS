import SwiftUI
import UIKit

@MainActor struct TelegramMusicView: View {
    @Environment(\.musicAppearance) private var skin
    @ObservedObject private var session = TelegramMusicSession.shared
    @ObservedObject var game: Game
    @ObservedObject var player: OfflinePlayback
    @ObservedObject var imports: PlayerArtistImports
    let accent: Color
    var onPlay: () -> Void
    // The catalog belongs to the Online tab; a settings modal only manages
    // authentication and access.
    var embeddedQuery: Binding<String>? = nil
    var openCollection: ((UUID) -> Void)? = nil
    private var embedded: Bool { embeddedQuery != nil }
    private var searchQuery: Binding<String> { embeddedQuery ?? $query }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var apiID = ""
    @State private var apiHash = ""
    @State private var phone = ""
    @State private var code = ""
    @State private var password = ""
    @State private var showPassword = false
    @State private var neededPassword = false
    @State private var showCatalog = false
    @State private var showAccess = false
    @AppStorage("telegram.music.muteNotifications") private var muteMusicChats = true
    @AppStorage("telegram.music.archiveChats") private var archiveMusicChats = true
    @State private var sweep = 0
    @State private var query = ""
    private struct CollectionRequest {
        let offer: TelegramCollectionOffer
        let action: PlayerArtistImports.CollectionAction
        var choose: Bool {
            if case .all = action { return false }
            return true
        }
    }
    @State private var pendingCollection: CollectionRequest?
    @State private var markedTracks = Set<Int64>()
    @FocusState private var searchFocused: Bool
    @State private var selected: TelegramMusicTrack?
    @State private var playAfterImport = false
    @State private var importing = false
    @State private var localError: String?
    @State private var notice: String?
    @FocusState private var phoneFocused: Bool
    @FocusState private var passwordFocused: Bool
    private var tone:Color { SpectrumStyle.accent(accent) }
    private var accessConfirmed:Bool { showAccess && session.phase == .ready && session.access == .open }
    private var catalogOpen:Bool { embedded && showCatalog && accessConfirmed }
    private var authorized:Bool { session.phase == .ready }
    private var codeRequested:Bool { session.phase == .code || session.phase == .password || authorized }
    private var loginProgress:Double {
        TelegramConnectionProgress.login(codeRequested:codeRequested,codeCount:code.count,codeLength:session.codeLength,
            passwordRequested:session.phase == .password,passwordCount:password.count,authorized:authorized)
    }
    private var progressValues:[Double] { [loginProgress, session.channelJoined || accessConfirmed ? 1:0,accessConfirmed ? 1:0] }
    private var stage:Int { !showAccess ? 0:session.channelJoined || accessConfirmed ? 2:1 }
    private var artworkGlyph:TelegramGlyph {
        if showAccess {
            if session.access == .open { return .check }
            return session.channelJoined ? .verification:.channel
        }
        switch session.phase {
        case .code:return .code
        case .password:return .lock
        case .ready:return .check
        default:return .plane
        }
    }

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { reader in
            ScrollView {
                VStack(alignment:.leading,spacing:0) {
                    if !embedded { header.padding(.bottom,22) }
                    if catalogOpen {
                        catalogue
                    } else {
                        TelegramProgressRail(accent:tone,values:progressValues,current:stage).padding(.bottom,22)
                        TelegramConnectionArtwork(accent:tone,progress:TelegramConnectionProgress.overall(
                            login:loginProgress,joined:session.channelJoined,verified:accessConfirmed),glyph:artworkGlyph)
                            .padding(.bottom,24)
                        if showAccess && authorized { accessContent }
                        else { authorization }
                    }
                    if let value = session.downloadProgress, !collectionStarted {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L10n.text("Downloading audio")).font(.caption.bold()).foregroundStyle(tone)
                            SpectrumTransferRail(accent: tone, fraction: value)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(L10n.text("Downloading audio"))
                        .accessibilityValue(value.isFinite ? min(1, max(0, value)).formatted(.percent.precision(.fractionLength(0))) : "")
                        .padding(.top, 12)
                        Button(L10n.text("Cancel")) { session.cancelDownload() }.frame(minHeight:44)
                    }
                    if let error = localError ?? session.error {
                        Text(L10n.notice(error)).font(.caption).foregroundStyle(Color(red:0.95,green:0.69,blue:0.61)).padding(.top,8)
                    }
                    if let notice { Text(notice).font(.caption).foregroundStyle(tone).padding(.top,8) }
                    if let chatNotice = session.chatSettingsNotice, catalogOpen {
                        Text(L10n.text(chatNotice)).font(.caption).foregroundStyle(.secondary).padding(.top,8)
                    }
                    if !catalogOpen {
                        Spacer(minLength:16)
                        footer
                    }
                }.padding(embedded ? 0 : 16)
                    .frame(minHeight: embedded ? 0 : geo.size.height, alignment: .topLeading)
            }.scrollDismissesKeyboard(.interactively)
                .safeAreaInset(edge: .bottom, spacing: 0) { collectionSelectionBar }
                .onChange(of: imports.choosingTracks) { _ in markedTracks.removeAll() }
#if SPECTRUM_VISUAL_CAPTURE
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { TelegramLayoutFixture.viewport = $0 }
                .task {
                    if TelegramLayoutFixture.enabled {
                        await TelegramLayoutFixture.exercise(reader: reader, imports: imports, skin: skin)
                    }
                }
#endif
                .onChange(of: session.collectionSource) { source in
                    guard source != nil else { return }
                    searchFocused = false
                    // The keyboard and the previous search results are both
                    // disappearing. Anchor to the permanent top of the page,
                    // not the growing card underneath the search field.
                    reader.scrollTo("telegram-search", anchor: .top)
                }
                .onChange(of: session.tracks.isEmpty) { empty in
                    guard !empty, session.collectionSource == nil else { return }
                    Task { @MainActor in
                        await Task.yield()
                        withAnimation(reduced ? nil : .easeInOut(duration: 0.22)) {
                            reader.scrollTo("telegram-returned-audio", anchor: .top)
                        }
                    }
                }
            }
        }.background {
            if !embedded { SpectrumStyle.base.ignoresSafeArea() }
        }
            .foregroundStyle(Color(red:0.96,green:0.957,blue:0.929))
            .preferredColorScheme(.dark)
            .interactiveDismissDisabled(importing || session.busy)
            .onAppear {
                session.restore()
                if session.phase == .ready { showAccess=true;showCatalog=session.access == .open;session.prepareAccess() }
                if session.phase == .code && phone.isEmpty { phone=session.loginPhone }
            }
            .onChange(of:session.phase) { phase in
                if phase == .phone { phoneFocused=true }
                if phase == .code {
                    if phone.isEmpty { phone=session.loginPhone }
                    phoneFocused=false
                }
                if phase == .password { neededPassword=true;passwordFocused=true }
                if phase == .ready {
                    passwordFocused=false;showPassword=false;password=""
                    if phone.isEmpty && code.isEmpty { showAccess=true;session.prepareAccess() }
                    sweep+=1
                }
                if phase == .setup || phase == .unavailable {
                    showAccess=false;showCatalog=false;neededPassword=false
                    phone="";code="";password=""
                }
            }
            .onChange(of:session.access) { access in
                if access == .open {
                    sweep += 1
                    if embedded { showCatalog = true }
                } else { showCatalog=false }
            }
            .alert(L10n.text(pendingCollection?.choose == true ? "Album choose tracks" : "Get all"), isPresented: Binding(
                get: { pendingCollection != nil }, set: { if !$0 { pendingCollection = nil } }
            ), presenting: pendingCollection) { request in
                Button(L10n.text("Cancel"), role: .cancel) {}
                Button(L10n.text("I have permission")) {
                    notice = nil
                    localError = nil
                    markedTracks.removeAll()
                    imports.startCollection(request.offer, game: game, player: player, action: request.action)
                }
            } message: { request in
                let info = request.choose ? L10n.text("Album Telegram selection detail") + "\n" : ""
                Text(request.offer.card.title + "\n" + info + L10n.text("Save only audio you have permission to use."))
            }
            .alert(L10n.text("Save Telegram audio"),isPresented:Binding(get:{selected != nil},set:{if !$0 {selected=nil}})) {
                Button(L10n.text("Cancel"),role:.cancel) { selected=nil }
                Button(L10n.text("I have permission")) {
                    if let track=selected { beginImport(track,play:playAfterImport) }
                    selected=nil
                }
            } message: { Text(L10n.text("Save only audio you have permission to use.")) }
    }

    private var header:some View {
        HStack {
            if !skin.apple { Text("MAGIC TILES / MUSIC").font(.system(size:10,weight:.heavy)).tracking(1).foregroundStyle(.secondary) }
            Spacer()
            Button { dismiss() } label: {
                if skin.apple { Image(systemName:"xmark").frame(width:40,height:40).musicBubble(skin) } else { TelegramVectorIcon(glyph:.back,size:20).frame(width:44,height:44).background(SpectrumStyle.surface) }
            }.buttonStyle(.plain).disabled(importing || session.busy || imports.running).accessibilityLabel(L10n.text("Close"))
        }
    }
    private func heading(_ title:String,_ detail:String) -> some View {
        VStack(alignment:.leading,spacing:12) {
            Text(L10n.text(title)).font(skin.apple ? .largeTitle.bold() : .system(size:32,weight:.heavy).italic())
                .fixedSize(horizontal:false,vertical:true)
            Text(L10n.text(detail)).font(.system(size:12)).foregroundStyle(.secondary)
                .fixedSize(horizontal:false,vertical:true)
        }.padding(.bottom,18)
    }
    private func fieldLabel(_ key:String)->some View {
        Text(L10n.text(key).uppercased()).font(.system(size:10,weight:.heavy)).tracking(0.5).foregroundStyle(.secondary)
    }
    private func fieldSurface<Content:View>(@ViewBuilder content:()->Content)->some View {
        HStack(spacing:0,content:content).padding(.leading,13).frame(height:52)
            .musicPanel(skin)
            .overlay(alignment:.bottom) { Rectangle().fill(Color.white.opacity(0.12)).frame(height:1) }
    }
    @ViewBuilder private var authorization:some View {
        heading("Telegram connection title","Telegram connection subtitle")
        switch session.phase {
        case .setup:
            Text(L10n.text("Telegram local session")).font(.caption).foregroundStyle(.secondary).padding(.bottom,8)
            if !session.hasBundledCredentials {
            if let url=URL(string:"https://my.telegram.org") {
                Link("my.telegram.org",destination:url).font(.caption.bold()).foregroundStyle(tone).padding(.bottom,12)
            }
            fieldLabel("API ID").padding(.bottom,8)
            fieldSurface { TextField("API ID",text:$apiID).keyboardType(.numberPad) }.padding(.bottom,16)
            fieldLabel("API hash").padding(.bottom,8)
            fieldSurface { SecureField("API hash",text:$apiHash).textContentType(.none) }
            }
        case .phone,.code,.password,.ready:
            VStack(alignment:.leading,spacing:16) {
                VStack(alignment:.leading,spacing:8) {
                    fieldLabel("Phone number")
                    fieldSurface {
                        TextField(L10n.text("Phone number"),text:$phone)
                            .keyboardType(.phonePad).textContentType(.telephoneNumber)
                            .focused($phoneFocused).disabled(session.phase != .phone || session.busy)
                        if codeRequested {
                            TelegramVectorIcon(glyph:.check).foregroundStyle(tone).frame(width:44,height:44)
                        }
                    }
                }
                if codeRequested {
                    VStack(alignment:.leading,spacing:8) {
                        fieldLabel("Telegram login code")
                        TelegramCodeCells(code:$code,length:session.codeLength,accent:tone,
                            verified:session.phase != .code,editable:session.phase == .code && !session.busy)
                        if session.phase == .code {
                            Text(L10n.text("Telegram code sent hint")).font(.caption).foregroundStyle(.secondary)
                        }
                    }.transition(.offset(y:-8).combined(with:.opacity))
                }
                if session.phase == .password || (authorized && neededPassword) {
                    VStack(alignment:.leading,spacing:8) {
                        fieldLabel("Telegram two-step password")
                        fieldSurface {
                            if authorized {
                                Text("••••••••").foregroundStyle(.secondary)
                                Spacer()
                                TelegramVectorIcon(glyph:.check).foregroundStyle(tone).frame(width:44,height:44)
                            } else {
                                Group {
                                    if showPassword { TextField(L10n.text("Telegram two-step password"),text:$password) }
                                    else { SecureField(L10n.text("Telegram two-step password"),text:$password) }
                                }.textContentType(.password).textInputAutocapitalization(.never).autocorrectionDisabled()
                                    .focused($passwordFocused).disabled(session.busy)
                                Button { showPassword.toggle() } label: {
                                    TelegramVectorIcon(glyph:.eye).foregroundStyle(tone).frame(width:44,height:44)
                                }.buttonStyle(.plain).accessibilityLabel(L10n.text("Telegram toggle password"))
                            }
                        }
                    }.transition(.offset(y:-8).combined(with:.opacity))
                }
            }.animation(reduced ? nil:SpectrumStyle.motion(0.38),value:session.phase)
        case .unavailable:Text(L10n.text("Telegram is not included in this build.")).font(.caption)
        case .unsupported:Text(L10n.text("Telegram requires an additional login step.")).font(.caption)
        default:ProgressView().frame(maxWidth:.infinity)
        }
    }

    private var accessContent:some View {
        VStack(alignment:.leading,spacing:12) {
            heading(accessConfirmed ? "Telegram access ready":session.channelJoined ? "Telegram verification title":"Telegram subscription title",
                    accessConfirmed ? "Telegram access ready detail":session.channelJoined ? "Telegram verification subtitle":"Telegram subscription subtitle")
            if let gate=session.accessGate {
                HStack(spacing:12) {
                    TelegramVectorIcon(glyph:.plane,size:26).foregroundStyle(tone)
                        .frame(width:46,height:46).background(SpectrumStyle.mix(tone,SpectrumStyle.surface,0.86))
                    VStack(alignment:.leading,spacing:4) {
                        Text(session.channelTitle.isEmpty ? "DeezLoad Updates":session.channelTitle).font(.subheadline.bold())
                        Text(gate.url).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                        Text(L10n.text(accessConfirmed ? "Telegram access ready":session.channelJoined ? "Telegram joined channel":"Telegram channel required")).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength:0)
                    if session.channelJoined { TelegramVectorIcon(glyph:.check).foregroundStyle(tone) }
                }.padding(12).frame(minHeight:76).musicPanel(skin)
                if let url = URL(string:gate.url), TelegramChannelLink.parse(gate.url) != nil, !accessConfirmed {
                    Button { openURL(url) } label: {
                        HStack {
                            Text(L10n.text("Telegram open channel")).font(.caption.bold())
                            Spacer()
                            Image(systemName:"arrow.up.right")
                        }.frame(minHeight:44).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(tone).disabled(session.busy)
                    Button(L10n.text("Telegram already subscribed")) { session.recheckAccessAfterSubscription() }
                        .font(.caption.bold()).frame(minHeight:44).foregroundStyle(tone).disabled(session.busy)
                }
            } else if accessConfirmed {
                Text(L10n.text("Telegram access ready detail")).font(.caption).foregroundStyle(tone)
            } else if session.access == .probing {
                Text(L10n.text("Telegram checking provider")).font(.caption).foregroundStyle(.secondary)
            } else {
                Text(L10n.text("Telegram provider response unavailable")).font(.caption).foregroundStyle(.secondary)
            }
            chatSettings
            if !session.note.isEmpty && session.access != .open {
                Text(session.note).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }.animation(reduced ? nil:SpectrumStyle.motion(0.38),value:session.access)
    }

    private var chatSettings: some View {
        VStack(alignment:.leading,spacing:4) {
            Rectangle().fill(Color.white.opacity(0.10)).frame(height:1).padding(.vertical,4)
            fieldLabel("Telegram chat settings")
            chatSetting("Telegram mute chats", detail:"Telegram mute chats detail", glyph:"bell.slash", value:$muteMusicChats)
            chatSetting("Telegram archive chats", detail:"Telegram archive chats detail", glyph:"archivebox", value:$archiveMusicChats)
            Text(L10n.text("Telegram chat settings scope")).font(.caption2).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private func chatSetting(_ title:String,detail:String,glyph:String,value:Binding<Bool>) -> some View {
        if skin.apple {
            Toggle(isOn:value) {
                VStack(alignment:.leading,spacing:4) {
                    Text(L10n.text(title)).font(.body)
                    Text(L10n.text(detail)).font(.caption).foregroundStyle(.secondary)
                }
            }.toggleStyle(.switch).tint(tone).padding(12).musicPanel(skin)
        } else {
        Button {
            withAnimation(reduced ? nil:SpectrumStyle.motion(0.24)) { value.wrappedValue.toggle() }
        } label: {
            HStack(spacing:12) {
                Image(systemName:glyph).font(.system(size:20,weight:.medium))
                    .foregroundStyle(value.wrappedValue ? tone : Color.secondary).frame(width:24)
                VStack(alignment:.leading,spacing:4) {
                    Text(L10n.text(title)).font(.system(size:13,weight:.semibold)).foregroundStyle(.white)
                    Text(L10n.text(detail)).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer(minLength:4)
                ZStack(alignment:value.wrappedValue ? .trailing : .leading) {
                    Rectangle().fill(value.wrappedValue ? tone : SpectrumStyle.surface)
                    Rectangle().fill(value.wrappedValue ? SpectrumStyle.base : Color.secondary)
                        .frame(width:18,height:18).padding(3)
                }.frame(width:46,height:24)
            }.frame(minHeight:52).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(L10n.text(title))
            .accessibilityValue(L10n.text(value.wrappedValue ? "On" : "Off"))
        }
    }

    private var footer:some View {
        VStack(alignment:.leading,spacing:12) {
            if showAccess && authorized {
                switch session.access {
                case .open:
                    TelegramActionButton(title:"Telegram open music",accent:tone,busy:false,sweep:sweep) {
                        session.applyMusicChatSettings(mute:muteMusicChats,archive:archiveMusicChats)
                        if embedded { showCatalog = true } else { dismiss() }
                    }
                case .required:
                    TelegramActionButton(title:session.accessGate == nil ? "Telegram retry check":"Telegram subscribe action",accent:tone,busy:session.busy,sweep:sweep) {
                        if session.accessGate == nil { session.prepareAccess(force:true) }
                        else { session.joinAccessChannel() }
                    }
                case .joined:
                    TelegramActionButton(title:"Telegram confirm subscription",accent:tone,busy:session.busy,sweep:sweep) { session.recheckAccessAfterSubscription() }
                case .probing,.verifying:
                    TelegramActionButton(title:"Telegram checking provider",accent:tone,busy:true,sweep:sweep,action:{})
                default:
                    TelegramActionButton(title:"Telegram retry check",accent:tone,busy:session.busy,sweep:sweep) { session.prepareAccess(force:true) }
                }
            } else {
                TelegramActionButton(title:authAction,accent:tone,busy:session.busy || session.phase == .starting || session.phase == .closing,
                    sweep:sweep,disabled:authDisabled,action:submit)
            }
            if session.phase != .setup && session.phase != .unavailable {
                Button(L10n.text("Disconnect Telegram")) { session.disconnect() }
                    .font(.caption).frame(minHeight:44).disabled(session.busy || importing)
            }
        }
    }
    private var authAction:String {
        switch session.phase {
        case .setup:return "Connect Telegram"
        case .phone:return "Telegram request code"
        case .code:return "Telegram confirm code"
        case .password:return "Telegram sign in"
        case .ready:return "Continue"
        case .unsupported,.unavailable:return "Close"
        default:return "Telegram connecting"
        }
    }
    private var authDisabled:Bool {
        switch session.phase {
        case .setup:return !session.hasBundledCredentials && (apiID.isEmpty || apiHash.isEmpty)
        case .phone:return phone.filter { $0.isNumber }.count < 7
        case .code:return code.count != session.codeLength
        case .password:return password.isEmpty
        default:return false
        }
    }
    private func submit() {
        switch session.phase {
        case .setup:
            if session.hasBundledCredentials { session.connectBundled() }
            else { session.configure(id:apiID,hash:apiHash) }
            if session.phase != .setup { apiID="";apiHash="" }
        case .phone:session.submit(phone)
        case .code:session.submit(code)
        case .password:session.submit(password)
        case .ready:
            code="";password="";showAccess=true;session.prepareAccess()
        case .unavailable,.unsupported:if !embedded { dismiss() }
        default:break
        }
    }

    private var collectionStarted: Bool {
        session.collectionOffer != nil && imports.collectionRevision == session.artistSearchRevision
            && imports.collectionOwner == game.accountOwner
    }

    @ViewBuilder private var collectionSelectionBar: some View {
        if catalogOpen, collectionStarted, imports.choosingTracks, !imports.running,
           let offer = session.collectionOffer, !imports.collectionRows.isEmpty {
            AlbumSelectionBar(selection: $markedTracks,
                available: imports.collectionRows.compactMap { $0.state == .saved ? nil : $0.messageID },
                accent: tone) {
                    imports.startCollection(offer, game: game, player: player, action: .download(markedTracks))
                }
        }
    }

    private func collectionSleeve() -> AnyView? {
        // Keep the preview artwork stable while tracks and their covers arrive.
        // Transition to the final sleeve once, not once per imported track.
        guard collectionStarted, !imports.running, !imports.choosingTracks,
              session.collectionOffer?.card.kind != .album || session.collectionCover == nil,
              let list = game.playlists.first(where: { $0.id == imports.collectionListID }),
              !list.fingerprints.isEmpty else { return nil }
        return AnyView(PlaylistSleeve(list: list, tracks: list.memberTracks(in: game.library),
                                      size: TelegramCollectionView.artSize(for: skin)))
    }

    private func collectionCard(_ offer: TelegramCollectionOffer) -> some View {
        let subtitle: String
        switch offer.source {
        case .spotify: subtitle = "Spotify → Telegram"
        case .inline: subtitle = offer.card.artist ?? ""
        }
        let started = collectionStarted
        return TelegramCollectionView(title: offer.card.title, subtitle: subtitle, kind: offer.card.kind,
            count: started ? imports.collectionTotal(offer.card.count) : offer.card.count,
            cover: session.collectionCover, sleeve: collectionSleeve(),
            accent: tone, started: started, running: imports.running,
            rows: started ? imports.collectionDisplayRows : [], status: started ? imports.progressText : "",
            onGetAll: { pendingCollection = .init(offer: offer, action: .all) },
            retry: { index in imports.startCollection(offer, game: game, player: player, action: .retry(index)) },
            openLibrary: { if let id = imports.collectionListID { openCollection?(id) } },
            cancel: { imports.cancel() },
            selection: started && imports.choosingTracks ? $markedTracks : nil,
            canChooseMore: started && imports.canChooseMore,
            choose: {
                if started && !imports.collectionRows.isEmpty {
                    imports.startCollection(offer, game: game, player: player, action: .choose)
                } else {
                    pendingCollection = .init(offer: offer, action: .choose)
                }
            },
            refresh: started && !imports.collectionRows.isEmpty && imports.collectionRows.count < offer.card.count
                ? { pendingCollection = .init(offer: offer, action: .refresh) } : nil)
            .id(session.artistSearchRevision)
            .disabled(!started && (session.busy || importing))
    }

    private var catalogue: some View {
        VStack(alignment: .leading, spacing: 12) {
            searchField.disabled(imports.running).id("telegram-search")
            if let offer = session.collectionOffer {
                collectionCard(offer)
            } else {
                if session.collectionSource != nil {
                    if session.busy {
                        HStack {
                            ProgressView()
                            Text(L10n.text("Telegram checking collection")).font(.subheadline)
                            Spacer()
                            Button(L10n.text("Cancel")) { session.dismissCollection() }
                                .frame(minHeight: 44)
                        }
                    } else {
                        Text(L10n.text(session.note)).font(.caption).foregroundStyle(.secondary)
                        Button(L10n.text("Retry")) {
                            if let source = session.collectionSource { session.previewCollection(source) }
                        }.frame(minHeight: 44)
                    }
                } else {
                    ArtistImportStatus(imports: imports, accent: tone)
                    HStack {
                        Text("DEEZLOAD").font(.system(size:10,weight:.heavy)).tracking(1).foregroundStyle(tone)
                        Text(L10n.text("Telegram online catalog")).font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        if session.busy { SpectrumTransferRail(accent: tone).frame(width: 56) }
                    }.padding(.vertical,6)
                    searchResults
                    if session.inlineItems.isEmpty && session.tracks.isEmpty && session.choices.isEmpty
                        && session.note.isEmpty && !session.busy {
                        Text(L10n.text("Telegram search hint")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            // Keep one stable action row as the final transfer finishes.
            if session.collectionSource != nil {
                Button(L10n.text("Back to search")) {
                    if case .inline = session.collectionSource { session.returnToInlineResults() }
                    else { searchQuery.wrappedValue = ""; session.dismissCollection() }
                }.frame(minHeight: 44).disabled(imports.running)
#if SPECTRUM_VISUAL_CAPTURE
                    .id("telegram-back")
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { TelegramLayoutFixture.back = $0 }
#endif
            } else {
                Button(L10n.text("Disconnect Telegram")) { session.disconnect() }.font(.caption)
                    .frame(minHeight:44).disabled(importing || session.busy || imports.running)
            }
        }
    }

    private var searchResults: some View {
        LazyVStack(alignment:.leading,spacing:0) {
            if !session.tracks.isEmpty {
                Color.clear.frame(height: 1).id("telegram-returned-audio").accessibilityHidden(true)
            }
            ForEach(session.tracks) { track in
                HStack(spacing:10) {
                    Group {
                        if let data = session.inlineCover, let image = UIImage(data:data) {
                            Image(uiImage:image).resizable().scaledToFill()
                        } else if let item = session.selectedInlineItem,
                                  TelegramMusicResults.matches(track, selection:item) {
                            TelegramInlineArtwork(item:item, session:session, tone:tone)
                        } else { TelegramVectorIcon(glyph:.record,size:32).foregroundStyle(tone.opacity(0.7)) }
                    }.frame(width:46,height:46).background(SpectrumStyle.surface).clipped()
                    VStack(alignment:.leading,spacing:4) {
                        Text(track.title).font(.subheadline.bold()).lineLimit(2)
                        Text((track.artist.isEmpty ? L10n.text("Unknown artist"):track.artist) + " · " +
                            String(format:"%d:%02d",track.duration/60,track.duration%60))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength:0)
                    Button { confirm(track,play:false) } label: {
                        TelegramVectorIcon(glyph:.download,size:18).frame(width:44,height:44)
                    }.accessibilityLabel(L10n.text("Save Telegram audio"))
                    Button { confirm(track,play:true) } label: {
                        TelegramVectorIcon(glyph:.play,size:19).frame(width:44,height:44)
                    }.accessibilityLabel(L10n.text("Play"))
                }.frame(minHeight:66).buttonStyle(.plain).disabled(importing || session.busy || imports.running)
                Divider().overlay(Color.white.opacity(0.08))
            }
            ForEach(session.inlineItems.filter { session.selectedInlineItem == nil || session.tracks.isEmpty || $0 != session.selectedInlineItem }) { item in
                let album = TelegramMusicResults.inlineAlbum(item)
                Button {
                    if let album { session.previewCollection(.inline(item, album)) }
                    else { session.selectInline(item) }
                } label: {
                    HStack(spacing:10) {
                        TelegramInlineArtwork(item:item, session:session, tone:tone)
                            .overlay(alignment: .bottomTrailing) {
                                if album != nil {
                                    Image(systemName: "square.stack.fill").font(.caption.bold())
                                        .padding(5).foregroundStyle(SpectrumStyle.ink(tone)).background(tone)
                                        .accessibilityHidden(true)
                                }
                            }
                        VStack(alignment:.leading,spacing:4) {
                            if album != nil {
                                Text(L10n.text("Album").uppercased()).font(.caption2.weight(.heavy))
                                    .tracking(1).foregroundStyle(tone)
                            }
                            Text(item.title).font(.subheadline.bold()).lineLimit(2)
                            Text(item.detail).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                        }
                        Spacer(minLength:0)
                        TelegramVectorIcon(glyph: .arrow, size:19)
                    }.padding(.vertical, album == nil ? 0 : 6)
                        .frame(minHeight:66).background(tone.opacity(album == nil ? 0 : 0.09)).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(importing || session.busy || imports.running)
                Divider().overlay(Color.white.opacity(0.08))
            }
            ForEach(visibleChoices) { choice in
                Button { session.choose(choice) } label: {
                    HStack {
                        TelegramVectorIcon(glyph:.note).foregroundStyle(tone)
                        Text(choice.label).lineLimit(3)
                        Spacer()
                        TelegramVectorIcon(glyph:.arrow)
                    }.padding(12).frame(minHeight:44).musicPanel(skin)
                }.buttonStyle(.plain).disabled(importing || session.busy || imports.running).padding(.bottom,4)
            }
            if !session.note.isEmpty { Text(L10n.text(session.note)).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).padding(.top,12) }
        }
    }
    private var searchField: some View {
        HStack(spacing: 6) {
            TextField(L10n.text("Telegram search placeholder"), text: searchQuery)
                .focused($searchFocused)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .onChange(of: searchQuery.wrappedValue) { value in
                    guard !imports.running, !importing else { return }
                    let link = SpotifyCollectionLink.parse(value)
                    if let link, session.collectionSource == .spotify(link) { return }
                    session.dismissCollection()
                    // React to an actual edit in the Telegram field. Don't send
                    // a prefilled query when switching tabs or restoring a view.
                    if searchFocused, let link {
                        localError = nil
                        notice = nil
                        session.previewCollection(.spotify(link))
                    }
                }
                .padding(12).musicPanel(skin)
                .submitLabel(.search).onSubmit(performSearch)
            Button(action: performSearch) {
                TelegramVectorIcon(glyph: .search, size: 20).frame(width: 44, height: 44)
                    .foregroundStyle(SpectrumStyle.ink(tone)).background(tone)
                    .contentShape(Rectangle())
            }
            .buttonStyle(OfflineArtworkPressStyle())
            .disabled(importing || session.busy || searchQuery.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel(L10n.text("Search music"))
        }
    }

    private var visibleChoices: [TelegramMusicChoice] {
        session.choices.filter { choice in
            let label = choice.label.trimmingCharacters(in: .whitespacesAndNewlines)
            return !["❌", "✖", "✖️", "×"].contains(label)
        }
    }

    private func performSearch() {
        guard !importing,!session.busy,!imports.running else { return }
        localError = nil
        notice = nil
        searchFocused = false
        if let link = SpotifyCollectionLink.parse(searchQuery.wrappedValue) {
            if session.collectionSource != .spotify(link) || session.collectionOffer == nil {
                session.previewCollection(.spotify(link))
            }
        } else {
            session.searchInline(searchQuery.wrappedValue)
        }
    }
    private func confirm(_ track:TelegramMusicTrack,play:Bool) {
        localError=nil;notice=nil;playAfterImport=play;selected=track
    }
    private func beginImport(_ track:TelegramMusicTrack,play:Bool) {
        guard !importing else { return }
        importing=true
        Task {
            defer { importing=false }
            do {
                let url=try await session.download(track)
                let cover = await session.importArtwork(for: track)
                let id=try await game.importExternalAudio(url,title:track.title,artist:track.artist,fallbackCover:cover,sourceName:"Telegram")
                player.reconcile()
                if play { player.select(id); if !embedded { dismiss() }; onPlay() }
                else { notice=L10n.text("Saved to music library") }
            } catch { localError=(error as? TelegramMusicError)?.localizedDescription ?? "Audio import failed." }
        }
    }
}

@MainActor private struct TelegramInlineArtwork: View {
    let item: TelegramInlineMusicItem
    let session: TelegramMusicSession
    let tone: Color
    @State private var telegram: Data?
    @State private var fallback: URL?

    var body: some View {
        Group {
            if let telegram, let image = UIImage(data:telegram) {
                Image(uiImage:image).resizable().scaledToFill()
            } else if let fallback {
                AsyncImage(url:fallback) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                    else { placeholder }
                }
            } else { placeholder }
        }
        .frame(width:46,height:46).background(SpectrumStyle.surface).clipped()
        .task(id:item.id) {
            telegram = nil; fallback = nil
            let bytes = await session.inlineArtwork(item)
            guard !Task.isCancelled else { return }
            if let bytes { telegram = bytes; return }
            guard let artist = item.audioPerformer ?? TelegramMusicResults.metadataValue(item.detail, key:"Artist"),
                  !artist.isEmpty,
                  let album = TelegramMusicResults.metadataValue(item.detail, key:"Album") else { return }
            let url = await session.inlineInternetArtwork(item, artist:artist, album:album)
            guard !Task.isCancelled else { return }
            fallback = url
        }
    }

    private var placeholder: some View {
        TelegramVectorIcon(glyph:.record,size:30).foregroundStyle(tone.opacity(0.7))
    }
}
