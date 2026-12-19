import SwiftUI
import UIKit
import AVFoundation
import Combine

@MainActor struct PlayerArtistScreen: View {
    let name: String
    @ObservedObject var game: Game
    @ObservedObject var player: OfflinePlayback
    @ObservedObject var imports: PlayerArtistImports
    let fallback: Color
    var vinyl = false
    var vinylStyle = false
    var gameplayAudioActive = false
    @StateObject private var preview = PlayerArtistPreview()
    @State private var deferredPreview: PlayerArtistCatalog.Song?
    let back: () -> Void
    let returnToSong: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var songs: [PlayerArtistCatalog.Song] = []
    @State private var albums: [PlayerArtistCatalog.Release] = []
    @State private var related: [String] = []
    @State private var article: PlayerArtistCatalog.Article?
    @State private var portrait: UIImage?
    @State private var extracted: Color?
    @State private var expanded = false
    @State private var showAll = false
    @State private var loading = true
    @State private var retry = 0
    @State private var drag: CGFloat = 0
    @State private var appeared = false
    private var artistCurve: Animation? {
        reduced ? nil : .timingCurve(0.16, 0.76, 0.25, 1, duration: 0.34)
    }
    @State private var failure = false
    @AppStorage("MT.player.following") private var following = Data()
    private var accent: Color { extracted ?? fallback }
    private var followed: Set<String> { (try? JSONDecoder().decode(Set<String>.self, from: following)) ?? [] }
    private var saved: Bool { followed.contains(name.lowercased()) }
    private var local: [SavedTrack] { game.library.filter { PlayerArtistCatalog.same($0.artist, name) } }

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 0) {
                    hero(height: min(450, max(320, geo.size.width)))
                    VStack(alignment: .leading, spacing: 16) {
                        controls
                        bio
                        if loading { ProgressView().tint(accent).frame(maxWidth: .infinity) }
                        if failure {
                            Button(L10n.text("Artist retry")) { retry += 1 }.foregroundStyle(accent)
                        }
                        if !songs.isEmpty {
                            HStack {
                                heading("Artist popular")
                                Spacer()
                                Button(L10n.text("Artist all")) { showAll = true }
                                    .font(.caption.bold()).foregroundStyle(accent).frame(minHeight: 44)
                            }
                            tracks(Array(songs.prefix(5)))
                        }
                        if !albums.isEmpty { discography }
                        heading("Artist in library")
                        if local.isEmpty { Text(L10n.text("Artist empty")).font(.footnote) }
                        ForEach(local) { track in
                            Button { player.select(track.id); returnToSong() } label: {
                                HStack {
                                    SongArtwork(track: track, size: 46, cornerRadius: 0)
                                        .padding(3).overlay {
                                            if player.track?.id == track.id { SpectrumCoverBorder(accent: accent) }
                                        }
                                    Text(track.displayTitle).font(.headline).multilineTextAlignment(.leading)
                                    Spacer()
                                    Text(track.timeLabel).font(.caption.monospacedDigit())
                                }.contentShape(Rectangle())
                            }
                        }
                        if !related.isEmpty {
                            heading("Artist similar")
                            ForEach(related, id: \.self) { artist in
                                NavigationLink(value: artist) {
                                    HStack {
                                        Text(artist).font(.headline)
                                        Spacer()
                                        Image(systemName: "chevron.right").foregroundStyle(accent)
                                    }.frame(minHeight: 44).contentShape(Rectangle())
                                }
                            }
                        }
                    }.padding(16).frame(maxWidth: 650)
                }.frame(maxWidth: .infinity)
            }
            .coordinateSpace(name: "artistScroll")
            .safeAreaInset(edge: .bottom, spacing: 0) { mini }
            .background(SpectrumStyle.base)
            .overlay(alignment: .topLeading) {
                Button(action: back) {
                    Image(systemName: "chevron.left").frame(width: 44,height: 44)
                        .background(.black.opacity(0.55), in: Circle())
                }.padding(12).accessibilityLabel(L10n.text("Back"))
            }
            .offset(x: drag)
            .simultaneousGesture(DragGesture(minimumDistance: 14)
                .onChanged { value in
                    guard !reduced, value.startLocation.x < 32,
                          value.translation.width > abs(value.translation.height) else { return }
                    drag = min(geo.size.width, value.translation.width)
                }
                .onEnded { value in
                    if drag > 0 && value.predictedEndTranslation.width > geo.size.width * 0.36 { back() }
                    else { withAnimation(.easeOut(duration: 0.20)) { drag = 0 } }
                })
        }
        .foregroundStyle(Color(red: 0.96, green: 0.96, blue: 0.93))
        .buttonStyle(MenuMotionButtonStyle())
        .toolbar(.hidden, for: .navigationBar)
        .task {
            guard !appeared else { return }
            if !reduced { await Task.yield() }
            guard !Task.isCancelled else { return }
            appeared = true
        }
        .onDisappear { preview.stop() }
        .onChange(of: gameplayAudioActive) { if $0 { preview.stop(releaseAudioSession: false) } }
        .onChange(of: player.artworkPlaying) { if $0 { preview.stop(releaseAudioSession: false) } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in
            preview.stop(releaseAudioSession: false)
        }
        .sheet(item: $preview.presented, onDismiss: { preview.stop() }) { song in
            PlayerArtistPreviewSheet(song: song, preview: preview, accent: accent,
                                     canPlay: !gameplayAudioActive, pauseMain: player.remotePause)
        }
        .task(id: retry) { await loadCatalog() }
        .task { await loadPortrait() }
        .sheet(isPresented: $showAll, onDismiss: {
            if let deferredPreview { preview.presented = deferredPreview; self.deferredPreview = nil }
        }) {
            NavigationStack {
                ScrollView { tracks(songs, previewInline: true).padding() }
                    .navigationTitle(L10n.text("Artist all"))
                    .toolbar { Button(L10n.text("Close")) { showAll = false } }
                    .safeAreaInset(edge: .bottom) { status }
            }.preferredColorScheme(.dark)
        }
    }

    private func heading(_ key: String) -> some View {
        Text(L10n.text(key).uppercased()).font(.system(size: 22, weight: .heavy)).italic()
            .accessibilityAddTraits(.isHeader)
    }

    private func hero(height: CGFloat) -> some View {
        GeometryReader { geo in
            let y = geo.frame(in: .named("artistScroll")).minY
            ZStack(alignment: .bottomLeading) {
                if let portrait {
                    Image(uiImage: portrait).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: height).clipped()
                        .offset(y: reduced ? 0 : max(0, -y * 0.28))
                } else {
                    LinearGradient(colors: [accent.opacity(0.45),SpectrumStyle.surface], startPoint: .topTrailing, endPoint: .bottomLeading)
                }
                LinearGradient(colors: [.clear,.black.opacity(0.15),SpectrumStyle.base], startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 10) {
                    Text("ARTIST PROFILE").font(.caption2.bold()).tracking(1.7).foregroundStyle(accent)
                    title
                    if let genre = songs.first?.primaryGenreName { Text(genre).font(.subheadline) }
                }.padding(16).shadow(color: .black.opacity(0.6), radius: 5)
            }.frame(width: geo.size.width,height: height).clipped()
        }.frame(height: height)
    }

    @ViewBuilder private var title: some View {
        let words = name.uppercased().split(separator: " ").map(String.init)
        Group {
            if words.count <= 2 && name.count <= 18 {
                VStack(alignment: .leading,spacing: -6) {
                    ForEach(words.indices,id: \.self) { line in
                        HStack(spacing: -1) {
                            ForEach(Array(words[line].enumerated()),id: \.offset) { i, c in
                                Text(String(c)).opacity(appeared || reduced ? 1 : 0)
                                    .offset(y: appeared || reduced ? 0 : 17)
                            .animation(artistCurve?
                                        .delay(0.13 + Double(i + (line == 0 ? 0 : words[0].count)) * 0.029), value: appeared)
                            }
                        }
                    }
                }
            } else {
                Text(name.uppercased()).lineLimit(4)
                    .opacity(appeared || reduced ? 1 : 0)
                    .offset(y: appeared || reduced ? 0 : 17)
                    .animation(artistCurve?.delay(0.13), value: appeared)
            }
        }.font(.system(size: 54,weight: .heavy)).italic().minimumScaleFactor(0.48)
            .accessibilityElement(children: .ignore).accessibilityLabel(name)
    }

    private var controls: some View {
        HStack {
            Button {
                var set = followed
                if saved { set.remove(name.lowercased()) } else { set.insert(name.lowercased()) }
                withAnimation(reduced ? nil : SpectrumStyle.selection) {
                    following = (try? JSONEncoder().encode(set)) ?? following
                }
            } label: {
                Label(L10n.text(saved ? "Artist following" : "Artist follow"), systemImage: saved ? "checkmark" : "plus")
                    .font(.subheadline.bold()).padding(.horizontal, 12).frame(minHeight: 44)
                    .foregroundStyle(saved ? SpectrumStyle.ink(accent) : Color.white)
                    .background { sweep }.border(saved ? accent : Color.gray)
            }
            Spacer()
            Button {
                if let track = player.track, PlayerArtistCatalog.same(track.artist, name) { player.toggle() }
                else if let first = local.first { player.select(first.id, source: local.map(\.id)) }
            } label: {
                let active = player.artworkPlaying && PlayerArtistCatalog.same(player.track?.artist ?? "", name)
                Image(systemName: active ? "pause.fill" : "play.fill").font(.title2)
                    .foregroundStyle(SpectrumStyle.ink(accent)).frame(width: 56,height: 56)
                    .background(SpectrumSlant(left: 0, right: 0.2).fill(accent))
                    .accessibilityLabel(active ? "Pause" : "Play")
            }.disabled(local.isEmpty).opacity(local.isEmpty ? 0.4 : 1)
        }
    }
    private var sweep: some View {
        GeometryReader { g in
            ZStack {
                ForEach(0..<4,id: \.self) { i in
                    SpectrumSlant(left: 0,right: 0.25)
                        .fill(SpectrumStyle.mix(accent,SpectrumStyle.base,[0.7,0.48,0.24,0][i]))
                        .frame(width:g.size.width + 24)
                        .offset(x: saved ? -4 : -g.size.width - 26)
                        .animation(reduced ? nil : .timingCurve(0.22, 0.75, 0.22, 1, duration: 0.43)
                            .delay(0.05 * Double(i)), value: saved)
                }
            }
        }.clipped()
    }
    private var bio: some View {
        VStack(alignment: .leading,spacing: 8) {
            Button {
                withAnimation(reduced ? nil : .timingCurve(0.20, 0.80, 0.20, 1, duration: 0.38)) { expanded.toggle() }
            } label: {
                HStack {
                    Text(L10n.text("Artist about").uppercased()).font(.subheadline.bold())
                    Spacer()
                    Image(systemName:"plus").rotationEffect(.degrees(expanded ? 135 : 0)).foregroundStyle(accent)
                }.frame(minHeight: 48).contentShape(Rectangle())
            }
            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    if let text = article?.extract { Text(text).font(.subheadline) }
                    if let url = article?.fullurl ?? wikiSearch {
                        Link("Wikipedia ↗",destination: url).foregroundStyle(accent).frame(minHeight: 44)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(reduced ? .identity : .opacity.combined(with: .offset(y: -5)))
            }
        }.padding(.horizontal,14).background(SpectrumStyle.surface)
            .overlay(alignment:.leading) { Rectangle().fill(accent).frame(width:3) }
    }
    private var wikiSearch: URL? {
        OnlineMusicCatalog.endpoint(URL(string:"https://en.wikipedia.org/wiki/Special:Search")!, parameters:["search":name])
    }
    private var discography: some View {
        VStack(alignment: .leading) {
            heading("Artist releases")
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(alignment:.top,spacing:12) {
                    ForEach(albums) { album in
                        NavigationLink {
                            PlayerArtistAlbum(album: album, imports: imports, game: game, player: player, accent: accent,
                                              gameplayAudioActive: gameplayAudioActive)
                        } label: {
                            VStack(alignment:.leading,spacing:5) {
                                cover(album.artworkUrl100, size:132)
                                Text(album.collectionName).font(.subheadline.bold()).lineLimit(2)
                                Text(String(album.releaseDate?.prefix(4) ?? "")).font(.caption)
                            }.frame(width:132,alignment:.leading)
                        }
                    }
                }
            }
        }
    }
    private func cover(_ url: URL?, size: CGFloat) -> some View {
        AsyncImage(url: url, content: { image in image.resizable().scaledToFill() },
                   placeholder: { SpectrumStyle.surface.overlay(Image(systemName:"music.note")) })
            .frame(width:size,height:size).clipped()
    }
    private func tracks(_ list: [PlayerArtistCatalog.Song], previewInline: Bool = false) -> some View {
        LazyVStack(spacing: 12) {
            ForEach(Array(list.enumerated()), id: \.element.id) { index, song in
                let match = local.first { PlayerArtistCatalog.same($0.displayTitle,song.trackName) }
                HStack(spacing: 10) {
                    cover(song.artworkUrl100,size:48)
                        .padding(3).overlay {
                            if let match, match.id == player.track?.id { SpectrumCoverBorder(accent: accent) }
                        }
                    VStack(alignment:.leading,spacing:4) {
                        Text(song.trackName).font(.subheadline.bold()).lineLimit(2)
                        if let url = song.trackViewUrl { Link("Apple Music ↗",destination:url).font(.caption).foregroundStyle(accent) }
                    }
                    Spacer()
                    if let match, match.unavailable != true {
                        Button { player.select(match.id); showAll = false; returnToSong() } label: {
                            Image(systemName:"play.fill").frame(width:44,height:44)
                        }.accessibilityLabel("Play")
                    } else {
                        if song.promotionalPreview != nil {
                            Button {
                                guard !gameplayAudioActive else { return }
                                if previewInline { deferredPreview = song; showAll = false }
                                else { preview.presented = song }
                            } label: {
                                Image(systemName: "play.fill").frame(width: 44, height: 44)
                            }.accessibilityLabel(L10n.text("Artist play preview"))
                        }
                        Button { imports.enqueue([song],game:game,player:player) } label: {
                            Image(systemName:"arrow.down.to.line").frame(width:44,height:44)
                        }.accessibilityLabel(L10n.text("Artist download")).disabled(imports.running)
                    }
                }.modifier(ArtistRowEntrance(position:index))
            }
        }
    }
    @ViewBuilder private var status: some View {
        if !imports.progressText.isEmpty {
            HStack {
                Text(imports.progressText).font(.footnote)
                Spacer()
                if imports.running { Button(L10n.text("Cancel")) { imports.cancel() } }
            }.padding(12).background(SpectrumStyle.surface)
        }
    }
    private var mini: some View {
        VStack(spacing: 0) {
            status
            if let track = player.track {
                OfflinePanelMini(track: track, player: player, accent: accent,
                                 vinyl: vinyl, vinylStyle: vinylStyle, artworkAction: returnToSong)
                    .padding(.horizontal, 12)
            }
        }
    }
    private func loadCatalog() async {
        loading = true
        failure = false
        do {
            let hits = try await PlayerArtistCatalog.songs(name, seed: local.first?.displayTitle ?? "")
            try Task.checkCancellation()
            songs = hits
            albums = try await PlayerArtistCatalog.releases(name,artistID:hits.first?.artistId)
            if let song = hits.first { related = await PlayerArtistCatalog.related(to:song) }
        } catch { failure = !Task.isCancelled }
        loading = false
    }
    private func loadPortrait() async {
        article = await PlayerArtistCatalog.article(name)
        var data: Data?
        if let url = article?.thumbnail?.source, url.scheme == "https" {
            data = try? await URLSession.shared.data(from:url).0
        }
        if data == nil, let track = local.first, let url = SongLibrary.displayCoverURL(track) {
            data = await Task.detached { try? Data(contentsOf:url) }.value
        }
        guard let data, !Task.isCancelled else { return }
        let image = UIImage(data: data)
        let palette = SpectrumStyle.accent(ThemeStyle.coverPalette(data: data).accent)
        withAnimation(reduced ? nil : .easeOut(duration: 0.20)) {
            portrait = image
            extracted = palette
        }
    }
}

private struct ArtistRowEntrance: ViewModifier {
    let position: Int
    @Environment(\.accessibilityReduceMotion) var reduced
    @State private var visible = false
    func body(content: Content) -> some View {
        content.opacity(visible ? 1 : 0).offset(y:visible ? 0 : 12)
            .onAppear {
                withAnimation(reduced ? nil : .easeOut(duration:0.31).delay(Double(min(position,4))*0.06)) {
                    visible = true
                }
            }
    }
}

/// Temporary promotional playback. Never imports, persists or enters the
/// offline queue. AVPlayer plays only the official HTTPS sample URL.
@MainActor private final class PlayerArtistPreview: ObservableObject {
    @Published var presented: PlayerArtistCatalog.Song?
    @Published private(set) var loading = false
    @Published private(set) var playing = false
    @Published private(set) var failure = false
    private var audio: AVPlayer?
    private var activatedSession = false
    private var status: AnyCancellable?
    private var notifications: [AnyCancellable] = []

    func play(_ song: PlayerArtistCatalog.Song) {
        stop()
        guard let url = song.promotionalPreview else { failure = true; return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            activatedSession = true
        } catch { failure = true; return }
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        player.allowsExternalPlayback = false
        audio = player
        loading = true
        status = item.publisher(for: \.status, options: [.initial, .new]).sink { [weak self, weak item] state in
            Task { @MainActor in
                guard let self, let item, self.audio?.currentItem === item else { return }
                if state == .readyToPlay { self.loading = false; self.playing = true }
                else if state == .failed { self.stop(); self.failure = true }
            }
        }
        let center = NotificationCenter.default
        notifications = [
            center.publisher(for: .AVPlayerItemDidPlayToEndTime, object: item).sink { [weak self, weak item] _ in
                Task { @MainActor in
                    guard let self, let item, self.audio?.currentItem === item else { return }
                    self.stop()
                }
            },
            center.publisher(for: .AVPlayerItemFailedToPlayToEndTime, object: item).sink { [weak self, weak item] _ in
                Task { @MainActor in
                    guard let self, let item, self.audio?.currentItem === item else { return }
                    self.stop(); self.failure = true
                }
            }
        ]
        player.play()
    }

    func stop(releaseAudioSession: Bool = true) {
        status = nil
        notifications.removeAll()
        audio?.pause()
        audio = nil
        if activatedSession && releaseAudioSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        activatedSession = false
        loading = false
        playing = false
        failure = false
    }
}

@MainActor private struct PlayerArtistPreviewSheet: View {
    let song: PlayerArtistCatalog.Song
    @ObservedObject var preview: PlayerArtistPreview
    let accent: Color
    let canPlay: Bool
    let pauseMain: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    private static let storeBadge: UIImage? = Bundle.main.url(forResource: "ArtistITunesBadge", withExtension: "png")
        .flatMap { UIImage(contentsOfFile: $0.path) }
    private var allowPreview: Bool { canPlay && Self.storeBadge != nil && song.promotionStoreURL != nil }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text(song.trackName).font(.title2.bold())
                Spacer()
                Button(L10n.text("Close")) { dismiss() }
            }
            Text(song.artistName).frame(maxWidth: .infinity, alignment: .leading)
            if let url = song.promotionStoreURL, let badge = Self.storeBadge {
                Link(destination: url) {
                    Image(uiImage: badge).resizable().scaledToFit()
                        .frame(maxWidth: 150, maxHeight: 44)
                        .accessibilityLabel(L10n.text("Artist open iTunes Store"))
                }.buttonStyle(.plain)
            }
            Text(L10n.text("Artist preview courtesy")).font(.caption)
            Button {
                if preview.playing || preview.loading { preview.stop() }
                else if allowPreview { pauseMain(); preview.play(song) }
            } label: {
                Label(L10n.text(preview.playing || preview.loading ? "Pause" : "Artist play preview"),
                      systemImage: preview.playing || preview.loading ? "pause.fill" : "play.fill")
                    .frame(minHeight: 44)
            }.disabled(!allowPreview)
            if preview.loading { ProgressView() }
            if preview.failure { Text(L10n.text("Track unavailable")).font(.footnote) }
        }.padding(24).background(SpectrumStyle.base).tint(accent)
            .presentationDetents([.medium])
            .onAppear { if allowPreview { pauseMain(); preview.play(song) } }
            .onChange(of: scenePhase) { if $0 != .active { preview.stop() } }
            .onDisappear { preview.stop() }
    }
}

@MainActor private struct PlayerArtistAlbum: View {
    let album: PlayerArtistCatalog.Release
    @ObservedObject var imports: PlayerArtistImports
    @ObservedObject var game: Game
    @ObservedObject var player: OfflinePlayback
    let accent: Color
    let gameplayAudioActive: Bool
    @StateObject private var preview = PlayerArtistPreview()
    @State private var retry = 0
    @State private var tracks: [PlayerArtistCatalog.Song] = []
    @State private var loading = true
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                Text(album.collectionName).font(.title.bold()).italic()
                if loading { ProgressView() }
                else if tracks.isEmpty {
                    Button(L10n.text("Artist retry")) { retry += 1 }
                }
                else {
                    Button {
                        imports.enqueue(tracks,game:game,player:player)
                    } label: {
                        Label(String(format: L10n.text("Artist available album tracks"),
                                     min(tracks.count, PlayerArtistImports.batchLimit)), systemImage: "arrow.down.to.line")
                            .frame(maxWidth:.infinity,minHeight:52)
                            .foregroundStyle(SpectrumStyle.ink(accent)).background(accent)
                    }.disabled(imports.running)
                    Text(L10n.text("Artist tracks individually")).font(.caption)
                    if let total = album.trackCount, total > tracks.count {
                        Text(String(format: L10n.text("Artist tracks listed"), tracks.count, total)).font(.caption)
                    }
                    Text(L10n.text("Save only audio you have permission to use.")).font(.caption)
                }
                Text(imports.progressText).font(.footnote)
                if imports.running { Button(L10n.text("Cancel")) { imports.cancel() } }
                ForEach(tracks) { song in
                    HStack {
                        Text(song.trackName)
                        Spacer()
                        if song.promotionalPreview != nil {
                            Button { preview.presented = song } label: {
                                Image(systemName: "play.circle").frame(width: 44, height: 44)
                            }.accessibilityLabel(L10n.text("Artist play preview")).disabled(gameplayAudioActive)
                        }
                        Button { imports.enqueue([song],game:game,player:player) } label: {
                            Image(systemName:"arrow.down.to.line").frame(width:44,height:44)
                        }.accessibilityLabel(L10n.text("Artist download")).disabled(imports.running)
                    }
                }
            }.padding()
        }.background(SpectrumStyle.base)
        .toolbar(.visible,for:.navigationBar)
        .sheet(item: $preview.presented, onDismiss: { preview.stop() }) { song in
            PlayerArtistPreviewSheet(song: song, preview: preview, accent: accent,
                                     canPlay: !gameplayAudioActive, pauseMain: player.remotePause)
        }
        .onChange(of: gameplayAudioActive) { if $0 { preview.stop(releaseAudioSession: false) } }
        .onChange(of: player.artworkPlaying) { if $0 { preview.stop(releaseAudioSession: false) } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in
            preview.stop(releaseAudioSession: false)
        }
        .onDisappear { preview.stop() }
        .task(id: retry) {
            loading = true
            tracks = (try? await PlayerArtistCatalog.tracks(album)) ?? []
            loading = false
        }
    }
}
