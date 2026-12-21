import SwiftUI
import UIKit
import AVFoundation
import Combine
import ImageIO

@MainActor struct PlayerArtistScreen: View {
    @Environment(\.musicAppearance) private var skin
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
    @State private var related: [PlayerArtistCatalog.RelatedArtist] = []
    @State private var relatedLoading = true
    @State private var article: PlayerArtistCatalog.Article?
    @State private var portrait: UIImage?
    @State private var portraitLoading = true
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
    private var accent: Color { skin.apple ? MusicAppearance.tint : extracted ?? fallback }
    private var followed: Set<String> { (try? JSONDecoder().decode(Set<String>.self, from: following)) ?? [] }
    private var saved: Bool { followed.contains(name.lowercased()) }
    private var local: [SavedTrack] { game.library.filter { PlayerArtistCatalog.same($0.artist, name) } }

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 0) {
                    hero(height: min(450, max(290, geo.size.width * (skin.apple ? 0.86 : 1))))
                    VStack(alignment: .leading, spacing: 16) {
                        if !skin.apple { controls; bio }
                        if loading { ArtistLoadingStatus(title: L10n.text("Artist loading tracks"), accent: accent) }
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
                                    SongArtwork(track: track, size: 46, cornerRadius: skin.apple ? 7 : 0)
                                        .padding(3).overlay {
                                            if player.track?.id == track.id && !skin.apple { SpectrumCoverBorder(accent: accent) }
                                        }
                                    Text(track.displayTitle).font(.headline).multilineTextAlignment(.leading)
                                    Spacer()
                                    Text(track.timeLabel).font(.caption.monospacedDigit())
                                }.contentShape(Rectangle())
                            }
                        }
                        if skin.apple { bio }
                        similarArtists
                    }.padding(16).frame(maxWidth: 650)
                }.frame(maxWidth: .infinity)
            }
            .coordinateSpace(name: "artistScroll")
            .safeAreaInset(edge: .bottom, spacing: 0) { mini }
            .background(skin.apple ? Color.black : SpectrumStyle.base)
            .overlay(alignment: .topLeading) {
                Button(action: back) {
                    Image(systemName: "chevron.left").font(.body.weight(.semibold)).frame(width: 44,height: 44)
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
#if SPECTRUM_VISUAL_CAPTURE
        .task {
            if let track = local.first, let url = SongLibrary.displayCoverURL(track) {
                portrait = CoverCache.shared.image(url)
            }
            portraitLoading = false
            relatedLoading = false
            loading = false
        }
#else
        .task(id: retry) { await loadCatalog() }
        .task { await loadPortrait() }
        .task(id: name) { await loadRelated() }
#endif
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
        Text(skin.apple ? L10n.text(key) : L10n.text(key).uppercased()).font(skin.apple ? .title2.bold() : .system(size: 22, weight: .heavy).italic())
            .accessibilityAddTraits(.isHeader)
    }

    private func hero(height: CGFloat) -> some View {
        GeometryReader { geo in
            let y = geo.frame(in: .named("artistScroll")).minY
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: [accent.opacity(0.45), SpectrumStyle.surface],
                               startPoint: .topTrailing, endPoint: .bottomLeading)
                    .overlay(alignment: .topLeading) {
                        if portraitLoading {
                            SpectrumTransferRail(accent: accent).padding(.horizontal, 12).padding(.top, 6)
                        }
                    }
                if let portrait {
                    Image(uiImage: portrait).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: height).clipped()
                        .offset(y: reduced ? 0 : max(0, -y * 0.28))
                        .transition(reduced ? .identity : .asymmetric(insertion: .opacity.combined(
                            with: .scale(scale: 1.055, anchor: .center)), removal: .opacity))
                }
                LinearGradient(colors: [.clear,.black.opacity(skin.apple ? 0.24 : 0.15),skin.apple ? .black : SpectrumStyle.base], startPoint: .top, endPoint: .bottom)
                if skin.apple {
                    HStack(alignment: .bottom, spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            title
                            if let genre = songs.first?.primaryGenreName { Text(genre).font(.subheadline).foregroundStyle(.secondary) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        if !local.isEmpty {
                            Button(action: toggleArtist) {
                                MusicPlaySymbol(playing: artistPlaying, size: 22)
                                    .foregroundStyle(.black).frame(width: 50, height: 50)
                                    .background(.white, in: Circle())
                            }.accessibilityLabel(L10n.text(artistPlaying ? "Pause" : "Play"))
                        }
                    }.padding(20)
                    VStack {
                        HStack {
                            Spacer()
                            Button(action: toggleFollow) {
                                Label(L10n.text(saved ? "Artist following" : "Artist follow"), systemImage: saved ? "checkmark" : "plus")
                                    .font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(height: 40)
                                    .background(.black.opacity(0.45), in: Capsule())
                            }
                        }
                        Spacer()
                    }.padding(14)
                } else {
                VStack(alignment: .leading, spacing: 10) {
                    if !skin.apple { Text("ARTIST PROFILE").font(.caption2.bold()).tracking(1.7).foregroundStyle(accent) }
                    title
                    if let genre = songs.first?.primaryGenreName { Text(genre).font(.subheadline) }
                }.padding(16).shadow(color: .black.opacity(0.6), radius: 5)
                }
            }.frame(width: geo.size.width,height: height).clipped()
        }.frame(height: height)
    }

    @ViewBuilder private var title: some View {
        let words = name.uppercased().split(separator: " ").map(String.init)
        Group {
            if skin.apple { Text(name).lineLimit(3) }
            else if words.count <= 2 && name.count <= 18 {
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
        }.font(skin.apple ? .largeTitle.bold() : .system(size: 54,weight: .heavy).italic()).minimumScaleFactor(0.48)
            .accessibilityElement(children: .ignore).accessibilityLabel(name)
    }

    private var artistPlaying: Bool {
        player.artworkPlaying && PlayerArtistCatalog.same(player.track?.artist ?? "", name)
    }
    private func toggleArtist() {
        if let track = player.track, PlayerArtistCatalog.same(track.artist, name) { player.toggle() }
        else if let first = local.first { player.select(first.id, source: local.map(\.id)) }
    }
    private func toggleFollow() {
        var set = followed
        if saved { set.remove(name.lowercased()) } else { set.insert(name.lowercased()) }
        withAnimation(reduced ? nil : SpectrumStyle.selection) {
            following = (try? JSONEncoder().encode(set)) ?? following
        }
    }
    private var controls: some View {
        HStack {
            Button(action: toggleFollow) {
                Label(L10n.text(saved ? "Artist following" : "Artist follow"), systemImage: saved ? "checkmark" : "plus")
                    .font(.subheadline.bold()).padding(.horizontal, 12).frame(minHeight: 44)
                    .foregroundStyle(saved ? SpectrumStyle.ink(accent) : Color.white)
                    .background { sweep }.border(saved ? accent : Color.gray)
            }
            Spacer()
            Button(action: toggleArtist) {
                let active = artistPlaying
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
                    Text(skin.apple ? L10n.text("Artist about") : L10n.text("Artist about").uppercased()).font(.subheadline.bold())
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
        }.padding(.horizontal,14).musicPanel(skin)
            .overlay(alignment:.leading) { if !skin.apple { Rectangle().fill(accent).frame(width:3) } }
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
    @ViewBuilder private var similarArtists: some View {
        if relatedLoading || !related.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                heading("Artist similar")
                ZStack(alignment: .topLeading) {
                    if relatedLoading {
                        VStack(alignment: .leading, spacing: 12) {
                            GeometryReader { geo in
                                HStack(spacing: 12) {
                                    ForEach(0..<3) { _ in
                                        Circle().fill(SpectrumStyle.surface)
                                            .frame(width: 108, height: 108)
                                    }
                                }.frame(width: geo.size.width, alignment: .leading).clipped()
                            }
                            .frame(height: 108)
                            .accessibilityHidden(true)
                            SpectrumTransferRail(accent: accent)
                        }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(L10n.text("Artist similar loading"))
                            .transition(.opacity)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 12) {
                                ForEach(related) { artist in
                                    NavigationLink(value: artist.name) {
                                        ArtistRelatedTile(artist: artist, accent: accent)
                                    }.accessibilityLabel(artist.name)
                                }
                            }
                            .padding(.horizontal, 16).padding(.vertical, 6)
                        }
                        .padding(.horizontal, -16)
                        .transition(.opacity)
                    }
                }
            }
        }
    }

    private func cover(_ url: URL?, size: CGFloat) -> some View {
        ArtistCatalogArtwork(url: url, size: size, accent: accent)
            .clipShape(RoundedRectangle(cornerRadius: skin.apple ? (size > 60 ? 10 : 6) : 0))
    }
    private func tracks(_ list: [PlayerArtistCatalog.Song], previewInline: Bool = false) -> some View {
        LazyVStack(spacing: 12) {
            ForEach(Array(list.enumerated()), id: \.element.id) { index, song in
                let match = local.first { PlayerArtistCatalog.same($0.displayTitle,song.trackName) }
                HStack(spacing: 10) {
                    Group {
                        if let match, SongLibrary.displayCoverURL(match) != nil {
                            SongArtwork(track: match, size: 48, cornerRadius: skin.apple ? 6 : 0)
                        } else {
                            cover(song.artworkUrl100, size: 48)
                        }
                    }
                        .padding(3).overlay {
                            if let match, match.id == player.track?.id && !skin.apple { SpectrumCoverBorder(accent: accent) }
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
                }
                .overlay(alignment: .bottom) {
                    if skin.apple { Divider().padding(.leading, 64).offset(y: 6) }
                }
                .modifier(ArtistRowEntrance(position:index))
            }
        }
    }
    @ViewBuilder private var status: some View {
        if !imports.progressText.isEmpty {
            ArtistImportStatus(imports: imports, accent: accent).padding(.horizontal, 12)
        }
    }
    private var mini: some View {
        VStack(spacing: 0) {
            status
            if let track = player.track {
                OfflinePanelMini(track: track, player: player, accent: accent,
                                 vinyl: vinyl, vinylStyle: vinylStyle, artworkAction: returnToSong)
                    .padding(.horizontal, skin.apple && !skin.glass ? 0 : 12)
                    .padding(.bottom, skin.glass ? 8 : 0)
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
            loading = false
            albums = try await PlayerArtistCatalog.releases(name,artistID:hits.first?.artistId)

        } catch { failure = !Task.isCancelled }
        loading = false
    }
    private func loadRelated() async {
        relatedLoading = true
        let hits = await PlayerArtistCatalog.related(to: name)
        guard !Task.isCancelled else { return }
        withAnimation(reduced ? nil : SpectrumStyle.motion(0.32)) {
            related = hits
            relatedLoading = false
        }
    }

    private func loadPortrait() async {
        defer { portraitLoading = false }
        let result = await PlayerArtistCatalog.article(name)
        guard !Task.isCancelled else { return }
        article = result
        var item: ArtistPortraitImage?
        if let url = result?.thumbnail?.source, ArtistPortraitImage.isWikimedia(url) {
            item = await ArtistPortraitImage.fetch(url)
            if let item, !Task.isCancelled {
                await WeeklyArtwork.storePortrait(UIImage(cgImage: item.photo), named: name)
            }
        }
        if item == nil, !Task.isCancelled,
           let url = local.lazy.compactMap(SongLibrary.displayCoverURL).first {
            item = await ArtistPortraitImage.read(url)
        }
        guard let item, !Task.isCancelled else { return }
        let image = UIImage(cgImage: item.photo)
        extracted = SavedGameTheme.decodeColor(item.accent)
        withAnimation(reduced ? nil : SpectrumStyle.motion(0.57)) { portrait = image }
    }
}

private struct ArtistPortraitImage: Sendable {
    let photo: CGImage
    let accent: UInt32
    private static let maximumFileBytes = 8 * 1024 * 1024
    private static let imageTypes: Set<String> = ["image/jpeg", "image/png", "image/webp", "image/gif"]

    static func isWikimedia(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == "upload.wikimedia.org"
            && url.user == nil && url.password == nil && url.port == nil
            && url.path.hasPrefix("/wikipedia/")
    }

    static func fetch(_ url: URL, thumbnail: Bool = false) async -> ArtistPortraitImage? {
        let accepts: @Sendable (URL) -> Bool = if thumbnail && PlayerArtistCatalog.trustedArtistPortrait(url) != nil {
            { $0 == url }
        } else {
            { isWikimedia($0) }
        }
        guard accepts(url), !Task.isCancelled,
              let (file, response) = try? await URLSession.shared.download(
                for: URLRequest(url: url, timeoutInterval: 12), delegate: ArtistPortraitRedirect(accepts: accepts)) else { return nil }
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let finalURL = http.url, accepts(finalURL),
              let mime = http.mimeType?.lowercased(), imageTypes.contains(mime),
              http.expectedContentLength < 0 || http.expectedContentLength <= Int64(maximumFileBytes)
        else { return nil }
        return await read(file, thumbnail: thumbnail)
    }

    static func read(_ url: URL, thumbnail: Bool = false) async -> ArtistPortraitImage? {
        let work = Task.detached(priority: .utility) { () -> ArtistPortraitImage? in
            guard !Task.isCancelled,
                  let file = try? url.resourceValues(forKeys: [.fileSizeKey]), let bytes = file.fileSize,
                  bytes > 0, bytes <= maximumFileBytes,
                  let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                  let source = CGImageSourceCreateWithData(data as CFData,
                                                           [kCGImageSourceShouldCache: false] as CFDictionary),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int,
                  (1...16_384).contains(width), (1...16_384).contains(height),
                  width * height <= 64_000_000,
                  let photo = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: thumbnail ? 330 : 960
                  ] as CFDictionary), !Task.isCancelled else { return nil }
            guard !thumbnail else { return ArtistPortraitImage(photo: photo, accent: 0) }
            let color = SpectrumStyle.accent(ThemeStyle.coverPalette(data: data).accent)
            return ArtistPortraitImage(photo: photo, accent: SavedGameTheme.encodeColor(color))
        }
        return await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
    }
}

/// Keep portrait loads within the selected provider's exact image origin.
private final class ArtistPortraitRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    private let accepts: @Sendable (URL) -> Bool
    init(accepts: @escaping @Sendable (URL) -> Bool) { self.accepts = accepts }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(request.url.map(accepts) == true ? request : nil)
    }
}

private actor ArtistRelatedPortraitCache {
    static let shared = ArtistRelatedPortraitCache()
    private var entries: [Int64: (expiry: Date, photo: CGImage?)] = [:]
    private var inFlight: [Int64: Task<CGImage?, Never>] = [:]

    func photo(for artist: PlayerArtistCatalog.RelatedArtist) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        // Fast artist-to-artist navigation cannot start an unbounded pile of
        // downloads. Wait for one result and check visibility before adding work.
        while inFlight.count >= 8, inFlight[artist.id] == nil, let other = inFlight.values.first {
            _ = await other.value
            guard !Task.isCancelled else { return nil }
            // Yield back to the worker's owner so it can clear the entry.
            await Task.yield()
        }
        let now = Date()
        if let result = entries[artist.id], result.expiry > now { return result.photo }
        if let pending = inFlight[artist.id] { return await pending.value }
        let pending = Task { () -> CGImage? in
            if let url = artist.portrait, let result = await ArtistPortraitImage.fetch(url, thumbnail: true) {
                return result.photo
            }
            guard !Task.isCancelled,
                  let url = await PlayerArtistCatalog.exactPortraitURL(artist.name),
                  ArtistPortraitImage.isWikimedia(url) else { return nil }
            return await ArtistPortraitImage.fetch(url, thumbnail: true)?.photo
        }
        inFlight[artist.id] = pending
        let photo = await pending.value
        inFlight[artist.id] = nil
        if entries.count >= 32, let old = entries.min(by: { $0.value.expiry < $1.value.expiry }) {
            entries[old.key] = nil
        }
        entries[artist.id] = (now.addingTimeInterval(photo == nil ? 90 : 3600), photo)
        return photo
    }
}

private struct ArtistRelatedTile: View {
    let artist: PlayerArtistCatalog.RelatedArtist
    let accent: Color
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var photo: UIImage?

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle().fill(SpectrumStyle.surface)
                Text(initials)
                    .font(.title2.bold()).foregroundStyle(accent.opacity(0.75))
                    .opacity(photo == nil ? 1 : 0)
                if let photo {
                    Image(uiImage: photo).resizable().scaledToFill()
                        .frame(width: 108, height: 108)
                        .transition(reduced ? .identity : .opacity.combined(with: .scale(scale: 1.03)))
                }
            }
            .frame(width: 108, height: 108)
            .clipShape(Circle())
            .accessibilityHidden(true)
            Text(artist.name).font(.subheadline.bold()).lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, alignment: .top)
        }
        .frame(width: 108)
        .contentShape(Rectangle())
        .task(id: artist.id) {
            guard photo == nil, !Task.isCancelled,
                  let downloaded = await ArtistRelatedPortraitCache.shared.photo(for: artist),
                  !Task.isCancelled else { return }
            let image = UIImage(cgImage: downloaded)
            withAnimation(reduced ? nil : SpectrumStyle.motion(0.46)) { photo = image }
        }
    }

    private var initials: String {
        String(artist.name.split(whereSeparator: { $0.isWhitespace }).prefix(2).compactMap { $0.first })
            .uppercased()
    }
}

private struct ArtistLoadingStatus: View {
    let title: String
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.caption.bold()).foregroundStyle(accent)
            SpectrumTransferRail(accent: accent)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SpectrumStyle.surface)
        .accessibilityElement(children: .combine)
    }
}

@MainActor struct ArtistImportStatus: View {
    @ObservedObject var imports: PlayerArtistImports
    let accent: Color
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if !imports.progressText.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(imports.progressText).font(.footnote.monospacedDigit())
                        .lineLimit(imports.running && !typeSize.isAccessibilitySize ? 1 : nil)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if imports.running {
                        Button(L10n.text("Cancel")) { imports.cancel() }
                            .frame(minHeight: 44).foregroundStyle(accent)
                    }
                }.frame(minHeight: 44)
                if imports.running { SpectrumTransferRail(accent: accent, fraction: imports.progress) }
                else { Color.clear.frame(height: 4).accessibilityHidden(true) }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(SpectrumStyle.surface)
        }
    }
}

private struct ArtistCatalogArtwork: View {
    let url: URL?
    let size: CGFloat
    let accent: Color

    var body: some View {
        ZStack {
            SpectrumStyle.surface
            AsyncImage(url: PlayerArtistCatalog.trustedArtwork(url)) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    Image(systemName: "music.note").foregroundStyle(accent.opacity(0.48))
                }
            }
        }
        .frame(width: size, height: size).clipped()
        .accessibilityHidden(true)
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
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var duration: Double?
    private var wantsPlayback = false
    private var audio: AVPlayer?
    private var timeObserver: Any?
    private var activatedSession = false
    private var status: AnyCancellable?
    private var control: AnyCancellable?
    private var notifications: [AnyCancellable] = []

    func toggle(_ song: PlayerArtistCatalog.Song) {
        guard let audio else { play(song); return }
        wantsPlayback.toggle()
        if wantsPlayback {
            loading = true
            audio.play()
        } else {
            audio.pause()
            loading = false
            playing = false
        }
    }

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
        wantsPlayback = true
        loading = true
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600),
                                                     queue: .main) { [weak self, weak item] time in
            Task { @MainActor in
                guard let self, let item, self.audio?.currentItem === item else { return }
                if time.seconds.isFinite { self.elapsed = max(0, time.seconds) }
                self.readDuration(item)
            }
        }
        control = player.publisher(for: \.timeControlStatus, options: [.initial, .new]).sink { [weak self, weak player] _ in
            Task { @MainActor in
                guard let self, let player, self.audio === player else { return }
                self.playing = self.wantsPlayback && player.timeControlStatus == .playing
                self.loading = self.wantsPlayback && !self.playing
            }
        }
        status = item.publisher(for: \.status, options: [.initial, .new]).sink { [weak self, weak item] state in
            Task { @MainActor in
                guard let self, let item, self.audio?.currentItem === item else { return }
                if state == .readyToPlay { self.readDuration(item) }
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

    private func readDuration(_ item: AVPlayerItem) {
        let seconds = item.duration.seconds
        if seconds.isFinite, seconds > 0, seconds < 600, duration != seconds { duration = seconds }
    }

    func stop(releaseAudioSession: Bool = true) {
        status = nil
        control = nil
        notifications.removeAll()
        if let timeObserver { audio?.removeTimeObserver(timeObserver) }
        timeObserver = nil
        audio?.pause()
        audio = nil
        wantsPlayback = false
        elapsed = 0
        duration = nil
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
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                HStack {
                    Text(L10n.text("Preview").uppercased())
                        .font(.caption.bold()).tracking(2.2).foregroundStyle(accent)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.subheadline.bold()).frame(width: 44, height: 44)
                            .background(SpectrumStyle.surface, in: Circle())
                    }.accessibilityLabel(L10n.text("Close"))
                }
                HStack(spacing: 12) {
                    ArtistCatalogArtwork(url: song.artworkUrl100, size: 62, accent: accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(song.trackName).font(.title3.bold()).lineLimit(2)
                        Text(song.artistName).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        guard allowPreview else { return }
                        if !preview.playing && !preview.loading { pauseMain() }
                        preview.toggle(song)
                    } label: {
                        Image(systemName: preview.playing || preview.loading ? "pause.fill" : "play.fill")
                            .font(.headline).frame(width: 48, height: 48)
                            .foregroundStyle(SpectrumStyle.ink(accent))
                            .background(SpectrumSlant(left: 0, right: 0.18).fill(accent))
                    }
                    .accessibilityLabel(L10n.text(preview.playing || preview.loading ? "Pause" : "Artist play preview"))
                    .disabled(!allowPreview).opacity(allowPreview ? 1 : 0.42)
                }
                VStack(spacing: 5) {
                    let fraction = preview.duration.map { preview.elapsed / $0 }
                    SpectrumTransferRail(accent: accent, fraction: preview.loading ? nil : fraction ?? 0)
                    HStack {
                        Text(time(preview.elapsed))
                        Spacer()
                        if preview.loading { Text(L10n.text("Artist preview loading")).foregroundStyle(accent) }
                        if preview.failure { Text(L10n.text("Track unavailable")).foregroundStyle(accent) }
                        if let duration = preview.duration { Text(time(duration)) }
                    }.font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
                if let url = song.promotionStoreURL, let badge = Self.storeBadge {
                    VStack(alignment: .leading, spacing: 4) {
                        Link(destination: url) {
                            Image(uiImage: badge).resizable().scaledToFit()
                                .frame(width: 150, height: 44)
                                .accessibilityLabel(L10n.text("Artist open iTunes Store"))
                        }.buttonStyle(.plain)
                        Text(L10n.text("Artist preview courtesy")).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }.padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 18)
        }
        .background(SpectrumStyle.base.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .tint(accent)
        .buttonStyle(MenuMotionButtonStyle())
        .presentationDetents([.height(310), .large])
        .presentationDragIndicator(.visible)
        .onAppear { if allowPreview { pauseMain(); preview.play(song) } }
        .onChange(of: scenePhase) { if $0 != .active { preview.stop() } }
        .onDisappear { preview.stop() }
    }

    private func time(_ seconds: Double) -> String {
        let value = Int(min(599, max(0, seconds)))
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}

@MainActor private struct PlayerArtistAlbum: View {
    @Environment(\.musicAppearance) private var skin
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
    @State private var choosing = false
    @State private var selected = Set<Int64>()
    private var tone: Color { skin.apple ? MusicAppearance.tint : accent }
    private var largeAlbum: Bool { max(album.trackCount ?? 0, tracks.count) > PlayerArtistImports.batchLimit }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                HStack(spacing: 12) {
                    ArtistCatalogArtwork(url: album.artworkUrl100, size: 68, accent: accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(album.collectionName).font(.title2.bold()).italic(!skin.apple).lineLimit(3)
                        Text(album.artistName).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Button {
                    if choosing {
                        selected.removeAll()
                        choosing = false
                    } else {
                        imports.enqueueAlbum(album, game: game, player: player)
                    }
                } label: {
                    HStack(spacing: 10) {
                        Text(L10n.text(choosing ? "Cancel" : "Artist album get all")).textCase(skin.apple ? nil : .uppercase)
                            .font(.subheadline.bold()).italic(!skin.apple)
                        Spacer()
                        Image(systemName: choosing ? "xmark" : "arrow.down.to.line").font(.subheadline.bold())
                    }
                    .padding(.horizontal, 15).frame(maxWidth: .infinity, minHeight: 52)
                    .foregroundStyle(skin.apple ? Color.white : SpectrumStyle.ink(tone))
                    .background {
                        if skin.apple { RoundedRectangle(cornerRadius: skin.glass ? 26 : 11).fill(tone) }
                        else { SpectrumSlant(left: 0, right: 0.26).fill(tone) }
                    }
                }
                .buttonStyle(MenuMotionButtonStyle())
                .disabled(imports.running)
                .accessibilityLabel(L10n.text(choosing ? "Cancel" : "Artist album get all"))
#if SPECTRUM_VISUAL_CAPTURE
                .onAppear {
                    guard ProcessInfo.processInfo.environment["SPECTRUM_QA_CASE"] == "artist-album-empty",
                          tracks.isEmpty, !imports.running else { return }
                    let file = URL(fileURLWithPath: NSHomeDirectory())
                        .appendingPathComponent("Documents/artist-album-verified")
                    try? "get-all visible tracks=0\n".write(to: file, atomically: true, encoding: .utf8)
                }
#endif
                if !tracks.isEmpty && !choosing {
                    Button { choosing = true } label: {
                        Label(L10n.text("Album choose tracks"), systemImage: "checkmark.circle")
                            .font(.subheadline.bold()).foregroundStyle(tone)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .musicPanel(skin).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(imports.running)
                        .accessibilityIdentifier("album-choose")
                }
                if choosing && largeAlbum {
                    Text(L10n.count("Album selection limit", PlayerArtistImports.batchLimit))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(L10n.text("Artist album playlist detail")).font(.caption).foregroundStyle(.secondary)
                }
                Text(L10n.text("Save only audio you have permission to use.")).font(.caption)
                if loading { ArtistLoadingStatus(title: L10n.text("Artist loading tracks"), accent: accent) }
                else if tracks.isEmpty {
                    Button(L10n.text("Artist retry")) { retry += 1 }
                } else if let total = album.trackCount, total > tracks.count {
                    Text(String(format: L10n.text("Artist tracks listed"), tracks.count, total)).font(.caption)
                }
                ArtistImportStatus(imports: imports, accent: accent)
                ForEach(tracks) { song in
                    if choosing {
                        AlbumTrackChoice(id: song.id, selection: $selected, accent: tone) {
                            songLabel(song)
                        }
                        .disabled(!selected.contains(song.id) && selected.count >= PlayerArtistImports.batchLimit)
                    } else {
                        HStack(spacing: 10) {
                            songLabel(song)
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
                }
            }.padding()
        }.background(skin.apple ? Color.black : SpectrumStyle.base)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if choosing {
                AlbumSelectionBar(selection: $selected, available: tracks.map(\.id), accent: tone,
                                  limit: PlayerArtistImports.batchLimit) {
                    let songs = tracks.filter { selected.contains($0.id) }
                    guard !songs.isEmpty, !imports.running else { return }
                    if largeAlbum {
                        // Larger albums exceed the verified album API limit.
                        // Keep the normal per-song path, scoped to this batch.
                        imports.enqueue(songs, game: game, player: player)
                    } else {
                        imports.enqueueAlbum(album, game: game, player: player, selection: songs)
                    }
                    choosing = false
                    selected.removeAll()
                }
                .disabled(imports.running)
                .padding(.horizontal)
            }
        }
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
#if SPECTRUM_VISUAL_CAPTURE
            if ProcessInfo.processInfo.environment["SPECTRUM_QA_CASE"] == "artist-album-empty" {
                loading = false
                return
            }
#endif
            guard tracks.isEmpty else { return }
            loading = true
            let fetched = (try? await PlayerArtistCatalog.tracks(album)) ?? []
            guard !Task.isCancelled else { return }
            tracks = fetched
            loading = false
        }
    }

    @ViewBuilder private func songLabel(_ song: PlayerArtistCatalog.Song) -> some View {
        ArtistCatalogArtwork(url: song.artworkUrl100 ?? album.artworkUrl100, size: 46, accent: tone)
        Text(song.trackName).font(.subheadline.bold()).lineLimit(2)
        Spacer(minLength: 4)
    }
}

#if SPECTRUM_VISUAL_CAPTURE
@MainActor struct ArtistAlbumVisualFixture: View {
    @ObservedObject var game: Game
    @StateObject private var player = OfflinePlayback()
    @StateObject private var imports = PlayerArtistImports()

    var body: some View {
        NavigationStack {
            PlayerArtistAlbum(album: .init(collectionId: 1, collectionName: "Unlisted fixture album",
                artistName: "Spectrum QA", artistId: 1, artworkUrl100: nil, releaseDate: nil, trackCount: 20),
                imports: imports, game: game, player: player, accent: .cyan, gameplayAudioActive: false)
        }.preferredColorScheme(.dark)
    }
}
#endif
