import SwiftUI

@MainActor struct TelegramMusicView: View {
    @ObservedObject private var session = TelegramMusicSession.shared
    @ObservedObject var game: Game
    @ObservedObject var player: OfflinePlayback
    let accent: Color
    var onPlay: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var apiID = ""
    @State private var apiHash = ""
    @State private var credential = ""
    @State private var query = ""
    @State private var bot = "DeezLoadApp"
    @State private var selected: TelegramMusicTrack?
    @State private var playAfterImport = false
    @State private var importing = false
    @State private var localError: String?
    @State private var notice: String?
    var body: some View {
        VStack(alignment:.leading, spacing:12) {
            HStack {
                Text(L10n.text("Telegram music")).font(.system(size:28,weight:.heavy)).italic()
                Spacer()
                Button { dismiss() } label: { Image(systemName:"xmark").frame(width:44,height:44) }
                    .buttonStyle(.plain).disabled(importing).accessibilityLabel(L10n.text("Close"))
            }
            if session.phase == .ready { catalogue }
            else { authorization }
            if session.busy { ProgressView().frame(maxWidth:.infinity) }
            if let value = session.downloadProgress {
                ProgressView(value:value).tint(accent)
                Button(L10n.text("Cancel")) { session.cancelDownload() }
            }
            if let error = localError ?? session.error {
                Text(L10n.notice(error)).font(.caption).foregroundStyle(.secondary)
            }
            if let notice { Text(notice).font(.caption).foregroundStyle(accent) }
            Spacer(minLength:0)
        }.padding(16).background(SpectrumStyle.base.ignoresSafeArea()).foregroundStyle(.white)
            .preferredColorScheme(.dark)
            .interactiveDismissDisabled(importing)
            .onAppear { session.restore() }
            .onChange(of:session.phase) { _ in credential = "" }
            .alert(L10n.text("Save Telegram audio"), isPresented:Binding(get:{selected != nil},set:{if !$0 {selected = nil}})) {
                Button(L10n.text("Cancel"),role:.cancel) { selected = nil }
                Button(L10n.text("I have permission")) {
                    if let track = selected { beginImport(track,play:playAfterImport) }
                    selected = nil
                }
            } message: { Text(L10n.text("Save only audio you have permission to use.")) }
    }
    @ViewBuilder private var authorization: some View {
        switch session.phase {
        case .setup:
            Text(L10n.text("Telegram local session")).font(.subheadline).foregroundStyle(.secondary)
            if let url = URL(string:"https://my.telegram.org") {
                Link("my.telegram.org",destination:url).foregroundStyle(accent)
            }
            TextField("API ID",text:$apiID).keyboardType(.numberPad).textContentType(.none)
                .padding(12).background(SpectrumStyle.surface)
            SecureField("API hash",text:$apiHash).textContentType(.none)
                .padding(12).background(SpectrumStyle.surface)
            action(L10n.text("Connect Telegram")) {
                session.configure(id:apiID,hash:apiHash)
                if session.phase != .setup { apiID = ""; apiHash = "" }
            }
        case .phone, .code, .password:
            let label = session.phase == .phone ? L10n.text("Phone number") :
                session.phase == .code ? L10n.text("Telegram login code") : L10n.text("Telegram two-step password")
            if session.phase == .password {
                SecureField(label,text:$credential).textContentType(.password)
                    .padding(12).background(SpectrumStyle.surface)
            } else {
                TextField(label,text:$credential).keyboardType(session.phase == .phone ? .phonePad : .numberPad)
                    .textContentType(session.phase == .code ? .oneTimeCode : .telephoneNumber)
                    .padding(12).background(SpectrumStyle.surface)
            }
            action(L10n.text("Continue")) { session.submit(credential); credential = "" }.disabled(session.busy)
            Button(L10n.text("Disconnect Telegram")) { session.disconnect() }.disabled(session.busy)
        case .unavailable:
            Text(L10n.text("Telegram is not included in this build.")).foregroundStyle(.secondary)
        case .unsupported:
            Text(L10n.text("Telegram requires an additional login step.")).foregroundStyle(.secondary)
            Button(L10n.text("Disconnect Telegram")) { session.disconnect() }
        default:
            ProgressView().frame(maxWidth:.infinity)
        }
    }
    private var catalogue: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Label("Telegram",systemImage:"checkmark.circle.fill").font(.caption.bold()).foregroundStyle(accent)
                Spacer()
                Button(L10n.text("Disconnect Telegram")) { session.disconnect() }.font(.caption)
                    .disabled(importing || session.busy)
            }
            HStack {
                Text("@").foregroundStyle(.secondary)
                TextField(L10n.text("Music bot"),text:$bot).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("/start") { session.search(bot:bot,query:"/start") }
                    .font(.caption.bold()).foregroundStyle(accent).disabled(importing || session.busy)
            }.padding(10).background(SpectrumStyle.surface)
            HStack {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField(L10n.text("Search songs or artists"),text:$query).submitLabel(.search)
                    .onSubmit { performSearch() }
                Button { performSearch() } label: { Image(systemName:"arrow.right").frame(width:44,height:40) }
                    .disabled(importing || session.busy || query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }.padding(.leading,12).background(SpectrumStyle.surface)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:8) {
                    ForEach(session.tracks) { track in
                        HStack(spacing:10) {
                            Image(systemName:"music.note").frame(width:44,height:44).background(SpectrumStyle.surface)
                            VStack(alignment:.leading,spacing:4) {
                                Text(track.title).font(.subheadline.bold()).lineLimit(2)
                                Text(track.artist.isEmpty ? L10n.text("Unknown artist") : track.artist)
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength:0)
                            Button { confirm(track,play:false) } label: {
                                Image(systemName:"arrow.down.circle").frame(width:44,height:44)
                            }.accessibilityLabel(L10n.text("Save Telegram audio"))
                            Button { confirm(track,play:true) } label: {
                                Image(systemName:"play.fill").frame(width:44,height:44)
                            }.accessibilityLabel(L10n.text("Play"))
                        }.buttonStyle(.plain).disabled(importing || session.busy)
                        Divider()
                    }
                    ForEach(session.choices) { choice in
                        Button { session.choose(choice) } label: {
                            HStack {
                                Image(systemName:"music.note.list").foregroundStyle(accent)
                                Text(choice.label).lineLimit(2).foregroundStyle(.white)
                                Spacer()
                                Image(systemName:"chevron.right").foregroundStyle(.secondary)
                            }.padding(12).background(SpectrumStyle.surface)
                        }.buttonStyle(.plain).disabled(importing || session.busy)
                    }
                    if !session.note.isEmpty { Text(session.note).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                }
            }
        }
    }
    private func action(_ label:String,perform:@escaping () -> Void) -> some View {
        Button(action:perform) {
            Text(label).font(.subheadline.bold()).frame(maxWidth:.infinity,minHeight:48)
                .background(accent).foregroundStyle(.black)
        }.buttonStyle(.plain)
    }
    private func performSearch() {
        guard !importing, !session.busy else { return }
        localError = nil; notice = nil; session.search(bot:bot,query:query)
    }
    private func confirm(_ track:TelegramMusicTrack,play:Bool) {
        localError = nil; notice = nil; playAfterImport = play; selected = track
    }
    private func beginImport(_ track:TelegramMusicTrack,play:Bool) {
        guard !importing else { return }
        importing = true
        Task {
            defer { importing = false }
            do {
                let url = try await session.download(track)
                let id = try await game.importExternalAudio(url,title:track.title,artist:track.artist)
                player.reconcile()
                if play { player.select(id); dismiss(); onPlay() }
                else { notice = L10n.text("Saved to music library") }
            } catch { localError = (error as? TelegramMusicError)?.localizedDescription ?? "Audio import failed." }
        }
    }
}
