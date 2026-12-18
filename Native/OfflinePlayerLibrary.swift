import SwiftUI
import UniformTypeIdentifiers

private enum OfflineLibraryTab: String, CaseIterable {
    case all = "All"
    case favorites = "Favorites"
    case playlists = "Playlists"
    case flac = "FLAC"
}

private enum OfflineLibrarySource: String, CaseIterable, Hashable {
    case music = "Music library"
    case wave = "Wave"
    case online = "Online"
}

@MainActor struct OfflinePlayerLibrary: View {
    @ObservedObject var game: Game
    @ObservedObject var player: OfflinePlayback
    let accent: Color
    var addOnly = false
    var vinyl = false
    var vinylStyle = false
    var close: () -> Void
    @State private var source: OfflineLibrarySource = .music
    @StateObject private var waveSession = WaveSession()
    @AppStorage("wave.darkness") private var waveDarkness: Double = 0
    @AppStorage("wave.telegram.enabled") private var waveTelegramEnabled = false
    @State private var waveActive = false
    @State private var waveQueue = false
    @State private var confirmWaveTelegram = false
    @State private var telegramSource = false
    @State private var onlineQuery = ""
    @StateObject private var catalog = OnlineMusicModel()
    @State private var query = ""
    @State private var tab: OfflineLibraryTab = .all
    @State private var playlist: UUID?
    @State private var dragged: UUID?
    @State private var deleteTrack: SavedTrack?
    @State private var playlistTrack: SavedTrack?
    @State private var deleteError = ""
    @Environment(\.accessibilityReduceMotion) private var reduced

    @State private var sourceFilter = CloudLibraryFilter.all
    @State private var sort = "Queue"
    @StateObject private var songs = CloudLibraryProjection()
    private var tracks: [SavedTrack] { songs.rows }
    private var songQuery: CloudSongQuery {
        .init(revision:game.songLibrary.revision,scope:sourceFilter,search:query,filter:tab == .favorites ? "Favorites" : "All",
              sort:sort,playlist:tab == .playlists ? playlist : nil,flac:tab == .flac,order:player.queue.order)
    }

    var body: some View {
        Group {
            if source == .wave && !addOnly {
                waveLibrary
            } else {
                standardLibrary
            }
        }
        .onAppear {
#if SPECTRUM_VISUAL_CAPTURE
            if waveCaptureMode != nil && !addOnly { selectSource(.wave) }
#endif
            if source == .wave && !addOnly { startWave() }
        }
        .onDisappear {
            catalog.close()
            stopWave()
        }
        .onChange(of: addOnly) { adding in
            if adding && source == .wave { selectSource(.music) }
        }
    }

    private var standardLibrary: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if addOnly {
                Button(action: close) {
                    OfflineGlyph("chevron.left", size: 22).frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(L10n.text("Offline back to player"))
                }
                Text(L10n.text(addOnly ? "Offline add to queue" : "MUSIC LIBRARY"))
                    .font(.system(size: 32, weight: .heavy).italic())
                    .lineLimit(1).minimumScaleFactor(0.65)
                Spacer(minLength: 4)
                if source == .music {
                    CloudFilterMenu(scope:$sourceFilter,accent:accent)
                    Menu {
                        Picker(L10n.text("Sort"),selection:$sort) {
                            ForEach(["Queue","Recent","Title","Artist","Best","BPM","Duration"],id:\.self) { Text(L10n.text($0)).tag($0) }
                        }
                    } label: {
                        Image(systemName:"arrow.up.arrow.down").foregroundStyle(accent).frame(width:44,height:44)
                    }.accessibilityLabel(L10n.text("Sort"))
                }
            }.padding(.horizontal, 12)
             .task(id:songQuery) { await songs.update(songQuery,game:game) }
            sourceTabs
            if source == .online {
                onlineSourceContent
            } else {
                TextField(L10n.text("Search songs or artists"), text: $query)
                    .padding(12).background(SpectrumStyle.surface)
                    .submitLabel(.search).padding(.horizontal, 16)
                tabs
                if tab == .playlists && playlist == nil {
                    playlistCollections
                } else {
                if tab == .playlists {
                    Button { playlist = nil } label: {
                        HStack {
                            OfflineGlyph("chevron.left", size: 16)
                            Text(game.playlists.first(where: { $0.id == playlist })?.name ?? L10n.text("Playlists"))
                                .font(.subheadline.bold()).lineLimit(1)
                            Spacer()
                        }.padding(.horizontal, 12).frame(minHeight: 44)
                            .background(SpectrumStyle.surface).contentShape(Rectangle())
                    }.buttonStyle(.plain).padding(.horizontal, 16)
                }
                ScrollView {
                    let visible = tracks
                    LazyVStack(spacing: 0) {
                        if visible.isEmpty {
                            Text(L10n.text("No results")).font(.subheadline)
                                .foregroundStyle(OfflinePlayerPalette.muted).padding(.vertical, 16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        ForEach(Array(visible.enumerated()), id: \.element.id) { index, track in
                            OfflineTrackRow(track: track, number: index + 1,
                                current: track.id == player.track?.id, accent: accent,
                                vinylOpen: vinyl && player.artworkPlaying && track.id == player.track?.id,
                                select: {
                                    if addOnly { player.enqueue(track.id); close() }
                                    else if track.id != player.track?.id {
                                        player.select(track.id, source: visible.map(\.id), autoplay: player.artworkPlaying)
                                    }
                                },
                                trailing: { player.enqueue(track.id); if addOnly { close() } },
                                trailingIcon: "plus", trailingLabel: "Offline add to queue",
                                grip: {
                                    dragged = track.id
                                    return NSItemProvider(object: track.id.uuidString as NSString)
                                },
                                playNext: addOnly ? nil : { player.playNext(track.id) },
                                toggleFavorite: addOnly ? nil : { game.toggleFavorite(track) },
                                delete: addOnly ? nil : { deleteTrack = track },
                                addToPlaylist: addOnly ? nil : { playlistTrack = track })
                            .onDrop(of: [.plainText], delegate: OfflineReorderDrop(target: track.id, dragged: $dragged, move: { id, target in
                                let moved = OfflineQueue.moving(visible.map(\.id), id: id, before: target)
                                withAnimation(reduced ? nil : .easeOut(duration: 0.18)) {
                                    player.reorder(OfflineQueue.replacingVisible(player.queue.order, with: moved))
                                }
                            }))
                        }
                    }.padding(.horizontal, 16)
                }
                }
            }
            if let current = player.track {
                OfflinePanelMini(track: current, player: player, accent: accent, vinyl: vinyl,
                    vinylStyle: vinylStyle, artworkAction: close).padding(.horizontal, 16)
            }
        }.padding(.top, 8).background(vinylStyle ? OfflinePlayerPalette.background : SpectrumStyle.base).foregroundStyle(.white)
            .sheet(item: $playlistTrack) { track in AddSongPlaylist(game: game, track: track) }
            .confirmationDialog(L10n.text("Delete song?"), isPresented: Binding(
                get: { deleteTrack != nil }, set: { if !$0 { deleteTrack = nil } }
            ), presenting: deleteTrack) { track in
                Button(L10n.text("Delete"), role: .destructive) {
                    deleteError = game.deleteSong(track)
                    deleteTrack = nil
                    player.reconcile()
                }
                Button(L10n.text("Cancel"), role: .cancel) { deleteTrack = nil }
            } message: { track in
                Text(L10n.format("Remove %@ from this device? Its imported audio, local cover and custom maps will be deleted. Original source file and past results are kept.", track.displayTitle))
            }
            .alert(L10n.text("Could not delete"), isPresented: Binding(
                get: { !deleteError.isEmpty }, set: { if !$0 { deleteError = "" } }
            )) {
                Button(L10n.text("OK"), role: .cancel) { deleteError = "" }
            } message: { Text(L10n.notice(deleteError)) }

    }

    private var playlistCollections: some View {
        let covers = Dictionary(game.library.map { ($0.fingerprint, $0) }, uniquingKeysWith: { first, _ in first })
        return ScrollView {
            LazyVStack(spacing: 0) {
                if game.playlists.isEmpty {
                    Text(L10n.text("No results")).font(.subheadline).foregroundStyle(OfflinePlayerPalette.muted)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 16)
                }
                ForEach(game.playlists) { list in
                    Button { playlist = list.id } label: {
                        HStack(spacing: 12) {
                            if let artwork = list.fingerprints.lazy.compactMap({ covers[$0] }).first {
                                OfflineVinylThumbnail(track: artwork, size: 62, accent: accent, opened: false)
                            } else {
                                Rectangle().fill(SpectrumStyle.surface).frame(width: 62, height: 62)
                            }
                            Text(list.name).font(.system(size: 14, weight: .bold)).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(list.fingerprints.count, format: .number).font(.caption.monospaced())
                                .foregroundStyle(OfflinePlayerPalette.muted)
                        }.frame(minHeight: 74).contentShape(Rectangle())
                    }.buttonStyle(.plain).overlay(alignment: .bottom) {
                        Rectangle().fill(.white.opacity(0.13)).frame(height: 1)
                    }
                }
            }.padding(.horizontal, 16)
        }
    }

    private var sourceTabs: some View {
        let options: [OfflineLibrarySource] = addOnly ? [.music, .online] : OfflineLibrarySource.allCases
        return SpectrumSegments(labels: options.map(\.rawValue), icons: [],
                                selected: options.firstIndex(of: source) ?? 0,
                                accent: accent, height: 44) { index in
            guard options.indices.contains(index) else { return }
            selectSource(options[index])
        }.padding(.horizontal, 16)
    }

    private func selectSource(_ destination: OfflineLibrarySource) {
        guard destination != source, !addOnly || destination != .wave else { return }
        if source == .online { catalog.stopAudio() }
        if source == .wave {
            stopWave()
            waveQueue = false
        }
        source = destination
        if destination == .wave { startWave() }
    }

    private func startWave() {
        guard !waveActive else { return }
        waveActive = true
#if SPECTRUM_VISUAL_CAPTURE
        if let mode = waveCaptureMode {
            loadWaveVisualFixture(mode)
            return
        }
#endif
        waveSession.configure(game: game)
        player.setWaveSession(waveSession)
        waveSession.onEnter()
    }

    private func stopWave() {
        guard waveActive else { return }
        waveActive = false
        waveSession.onExit()
        player.setWaveSession(nil)
    }

    private var displayedWaveDarkness: Double {
#if SPECTRUM_VISUAL_CAPTURE
        if let mode = waveCaptureMode { return mode == "wave-dark" ? 1 : 0 }
#endif
        return waveDarkness
    }

#if SPECTRUM_VISUAL_CAPTURE
    private var waveCaptureMode: String? {
        guard let mode = ProcessInfo.processInfo.environment["SPECTRUM_QA_CASE"],
              mode == "wave-energy" || mode == "wave-dark" else { return nil }
        return mode
    }

    private func loadWaveVisualFixture(_ mode: String) {
        let release = ArchiveRelease(id: "magic-tiles-visual-fixture", title: "Backspin", artist: "Noma")
        let recording = ArchiveRecording(release: release, title: release.title, artist: release.artist,
                                         album: "", filename: "fixture.mp3", duration: 45, size: nil,
                                         license: nil, canStream: false, canImport: false, trackNumber: nil)
        let documents = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents", isDirectory: true)
        let cover = documents.appendingPathComponent("wave-reference-cover.jpg")
        let artwork = FileManager.default.fileExists(atPath: cover.path) ? cover : nil
        let track = WaveCandidate(id: recording.id, title: release.title, artist: release.artist,
                                  mood: .energy, artwork: artwork, duration: 45,
                                  backend: .archive(recording), canSave: false)
        waveSession.loadVisualFixture(track, mood: .energy)
        let marker = "mode=\(mode) mood=\(waveSession.mood.rawValue) darkness=\(displayedWaveDarkness)\n"
        try? marker.write(to: documents.appendingPathComponent("wave-visual-state.txt"),
                          atomically: true, encoding: .utf8)
    }
#endif

    private var waveLibrary: some View {
        let colors = WaveVisualColors(mood: waveSession.current?.mood ?? waveSession.mood,
                                      darkness: displayedWaveDarkness)
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(L10n.text("Wave media library"))
                    .font(.system(size: 23, weight: .heavy))
                    .tracking(-0.75)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                Spacer(minLength: 4)
                waveTelegramMenu
                Button {
                    withAnimation(reduced ? nil : .easeInOut(duration: 0.20)) { waveQueue.toggle() }
                } label: {
                    Image(systemName: waveQueue ? "xmark" : "music.note.list")
                        .font(.system(size: 22, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.text(waveQueue ? "Close" : "Offline queue"))
            }
            .padding(.leading, 17)
            .padding(.trailing, 7)
            .frame(minHeight: 55)
            waveSourceTabs(colors)
            if waveQueue {
                waveQueueContent(colors)
            } else {
                WaveScreen(model: waveSession, darkness: displayedWaveDarkness)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .foregroundStyle(colors.ink)
        .background(colors.paper)
    }

    private func waveSourceTabs(_ colors: WaveVisualColors) -> some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                ForEach(OfflineLibrarySource.allCases, id: \.self) { item in
                    let selected = item == source
                    let fraction: CGFloat = item == .music ? 0.39 : item == .wave ? 0.27 : 0.34
                    Button { selectSource(item) } label: {
                        HStack(spacing: 4) {
                            if item == .wave {
                                Image(systemName: "waveform")
                                    .font(.system(size: 15, weight: .bold))
                                    .accessibilityHidden(true)
                            }
                            Text(L10n.text(item.rawValue))
                                .font(.system(size: 13, weight: selected ? .heavy : .semibold))
                                .lineLimit(1).minimumScaleFactor(0.65)
                        }
                        .frame(width: geometry.size.width * fraction, height: 46)
                        .foregroundStyle(selected ? colors.plateInk : colors.ink)
                        .background {
                            if selected {
                                SpectrumSlant(left: 0.20, right: 0.20).fill(colors.plate)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .frame(height: 46)
        .overlay(alignment: .top) { colors.ink.opacity(0.24).frame(height: 1) }
        .overlay(alignment: .bottom) { colors.ink.opacity(0.24).frame(height: 1) }
    }

    private var waveTelegramMenu: some View {
        Menu {
            Toggle(L10n.text("Wave use Telegram"), isOn: Binding(
                get: { waveTelegramEnabled },
                set: { enabled in
                    if enabled { confirmWaveTelegram = true }
                    else { waveTelegramEnabled = false }
                }
            ))
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 20, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(L10n.text("Wave options"))
        .alert(L10n.text("Wave enable Telegram?"), isPresented: $confirmWaveTelegram) {
            Button(L10n.text("Wave enable Telegram")) { waveTelegramEnabled = true }
            Button(L10n.text("Cancel"), role: .cancel) {}
        } message: {
            Text(L10n.text("Wave Telegram confirmation"))
        }
    }

    private func waveQueueContent(_ colors: WaveVisualColors) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(L10n.text("Offline queue"))
                    .font(.headline.weight(.heavy))
                    .padding(.vertical, 12)
                if waveSession.upcoming.isEmpty {
                    Text(L10n.text("No results"))
                        .font(.subheadline)
                        .padding(.bottom, 12)
                }
                ForEach(waveSession.upcoming) { track in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.title).font(.subheadline.bold()).lineLimit(1)
                        Text(track.artist).font(.caption).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 10)
                    .overlay(alignment: .bottom) { colors.ink.opacity(0.20).frame(height: 1) }
                }
            }
            .padding(.horizontal, 17)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var onlineSourceContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.text("Music source").uppercased())
                .font(.system(size: 10, weight: .heavy)).tracking(1.3).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                providerButton(.record, title: "Archive filter", subtitle: "Open music catalog",
                    selected: !telegramSource) { telegramSource = false }
                if !addOnly {
                    providerButton(.plane, title: "Telegram", subtitle: "Telegram online catalog",
                        selected: telegramSource) { catalog.stopAudio(); telegramSource = true }
                }
            }
            if telegramSource {
                TelegramMusicView(game: game, player: player, accent: accent, onPlay: close,
                    embeddedQuery: $onlineQuery)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 6) {
                    TextField(L10n.text("Search track, artist or album"), text: $onlineQuery)
                        .padding(12).background(SpectrumStyle.surface)
                        .submitLabel(.search).onSubmit(performOnlineSearch)
                    Button(action: performOnlineSearch) {
                        TelegramVectorIcon(glyph: .search, size: 20).frame(width: 44, height: 44)
                            .foregroundStyle(SpectrumStyle.ink(accent)).background(accent)
                            .contentShape(Rectangle())
                    }.buttonStyle(OfflineArtworkPressStyle()).accessibilityLabel(L10n.text("Search"))
                }
                archiveResults
            }
        }.padding(.horizontal, 16)
    }

    private func providerButton(_ glyph: TelegramGlyph, title: String, subtitle: String,
                                selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                TelegramVectorIcon(glyph: glyph, size: 20)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.text(title)).font(.system(size: 13, weight: .bold)).lineLimit(1)
                    Text(L10n.text(subtitle)).font(.system(size: 10)).lineLimit(1).minimumScaleFactor(0.65)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 55)
                .foregroundStyle(selected ? accent : .white)
                .background(selected ? accent.opacity(0.15) : SpectrumStyle.surface)
                .contentShape(Rectangle())
        }.buttonStyle(OfflineArtworkPressStyle())
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var archiveResults: some View {
        OnlineMusicView(accent: accent, model: catalog, searchText: onlineQuery, pauseLocal: { player.pause() },
            importTrack: { url, title, artist, placement in
                let id = try await game.importExternalAudio(url, title: title, artist: artist, sourceName:"Online")
                player.reconcile()
                if placement == .next { player.playNext(id) }
                else if addOnly || placement == .queue { player.enqueue(id) }
                return id
            }, openTelegram: nil, archivePlayback: { track in
                player.openArchive(track)
                close()
            }, archiveImport: { track, url, lrc, cover, placement in
                guard track.canImport, let license = track.license else { throw ArchiveError.unavailable }
                let credit = ArchiveSourceCredit(details: track.release.page, license: license, album: track.album)
                let id = try await game.importExternalAudio(url, title: track.title, artist: track.artist,
                    archive: credit, fallbackCover: cover, synchronizedLyrics: lrc)
                player.reconcile()
                if placement == .next { player.playNext(id) }
                else if addOnly || placement == .queue { player.enqueue(id) }
            }, embedded: true)
    }

    private var tabs: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(OfflineLibraryTab.allCases, id: \.self) { item in
                        Button {
                            guard item != tab else { return }
                            if source == .online { catalog.stopAudio() }
                            tab = item
                            withAnimation(reduced ? nil : .easeOut(duration: 0.22)) {
                                proxy.scrollTo(item, anchor: .center)
                            }
                        } label: {
                            Text(L10n.text(item.rawValue))
                                .font(.caption.bold()).lineLimit(1).fixedSize()
                                .padding(.horizontal, 12).frame(minWidth: 44, minHeight: 44)
                                .foregroundStyle(tab == item ? SpectrumStyle.ink(accent) : .white)
                                .background(tab == item ? accent : (vinylStyle ? OfflinePlayerPalette.surface : SpectrumStyle.surface))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(OfflineArtworkPressStyle())
                        .accessibilityAddTraits(tab == item ? .isSelected : [])
                        .id(item)
                    }
                }.padding(.horizontal, 16)
            }
        }
    }

    private func performOnlineSearch() {
        catalog.query = onlineQuery
        catalog.search()
    }
}

@MainActor struct OfflineQueuePanel: View {
    @ObservedObject var player: OfflinePlayback
    let accent: Color
    var vinyl = false
    var vinylStyle = false
    var close: () -> Void
    var add: () -> Void
    @State private var dragged: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Spacer(); Capsule().fill(.white.opacity(0.35)).frame(width: 34, height: 4); Spacer() }.padding(.top, 12)
            HStack {
                Text(L10n.text("Offline queue")).font(vinylStyle ? .system(size: 26, weight: .bold) : .system(size: 24, weight: .heavy).italic())
                Spacer()
                Button(action: close) { OfflineGlyph("xmark", size: 20).frame(width: 44, height: 44) }.buttonStyle(.plain).accessibilityLabel(L10n.text("Close"))
            }
            if let track = player.track {
                Text(L10n.text("Playing now")).font(.caption2.bold()).foregroundStyle(.secondary)
                OfflinePanelMini(track: track, player: player, accent: accent, vinyl: vinyl,
                    vinylStyle: vinylStyle, artworkAction: close)
            }
            HStack {
                Text(L10n.text("Next") + " / " + String(player.queue.upcoming.count)).font(.caption.monospaced().bold()).foregroundStyle(.secondary)
                Spacer()
                Button {
                    withAnimation(reduced ? nil : .easeInOut(duration: 0.32)) { player.shuffleUpcoming() }
                } label: {
                    HStack(spacing: 6) { OfflineGlyph("shuffle", size: 19); Text(L10n.text("Offline shuffle queue")).font(.caption.bold()) }.foregroundStyle(accent)
                        .frame(minHeight: 44)
                }.buttonStyle(.plain).disabled(player.queue.upcoming.count < 2)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    if player.queue.upcoming.isEmpty {
                        Text(L10n.text("Offline empty queue")).font(.subheadline).foregroundStyle(OfflinePlayerPalette.muted)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
                    }
                    ForEach(Array(player.queue.upcoming.enumerated()), id: \.element) { index, id in
                        if let track = player.track(id) {
                            OfflineTrackRow(track: track, number: index + 1, current: false, accent: accent,
                                select: { player.select(id) }, trailing: { player.removeUpcoming(id) },
                                trailingIcon: "xmark", trailingLabel: "Remove", grip: {
                                    dragged = id
                                    return NSItemProvider(object: id.uuidString as NSString)
                                })
                                .onDrop(of: [.plainText], delegate: OfflineReorderDrop(target: id, dragged: $dragged, move: { source, target in
                                    withAnimation(reduced ? nil : .easeOut(duration: 0.18)) { player.moveUpcoming(source, before: target) }
                                }))
                        }
                    }
                }
            }
            Button(action: add) {
                HStack(spacing: 7) { OfflineGlyph("plus", size: 19); Text(L10n.text("Offline add to queue")).font(.subheadline.bold()) }
                    .frame(maxWidth: .infinity, minHeight: 44).background(SpectrumStyle.base)
            }.buttonStyle(.plain)
        }.padding(.horizontal, 16).padding(.bottom, 12)
            .background(vinylStyle ? OfflinePlayerPalette.surface : SpectrumStyle.surface)
            .overlay(alignment: .top) { Rectangle().fill(accent).frame(height: 2) }
    }
}

/// The library, queue and lyrics share the same controls and real playback.
@MainActor struct OfflinePanelMini: View {
    let track: SavedTrack
    @ObservedObject var player: OfflinePlayback
    let accent: Color
    let vinyl: Bool
    let vinylStyle: Bool
    let artworkAction: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button(action: artworkAction) {
                HStack(spacing: 7) {
                    OfflineVinylThumbnail(track: track, size: 37, accent: accent, opened: vinyl && player.artworkPlaying)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.displayTitle).font(.system(size: 13, weight: .bold)).lineLimit(1)
                        Text(L10n.artist(track)).font(.system(size: 11)).lineLimit(1).foregroundStyle(OfflinePlayerPalette.muted)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button { player.toggle() } label: {
                OfflinePlayMorph(playing: player.artworkPlaying, size: 23)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(L10n.text(player.artworkPlaying ? "Pause" : "Play"))
            Button { player.skip(1) } label: {
                OfflineGlyph("forward.end.fill", size: 23).frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(L10n.text("Next"))
        }.padding(6).background(vinylStyle ? OfflinePlayerPalette.surface : SpectrumStyle.surface)
         .overlay(alignment: .top) {
            OfflineMiniProgress(clock: player.clock, duration: player.duration, accent: accent)
         }
    }
}

private struct OfflineMiniProgress: View {
    @ObservedObject var clock: OfflinePlaybackClock
    let duration: Double
    let accent: Color

    var body: some View {
        GeometryReader { geo in
            let progress = duration > 0 ? min(1, max(0, clock.time / duration)) : 0
            Rectangle().fill(accent).frame(width: geo.size.width * CGFloat(progress))
        }.frame(height: 2).allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct OfflineTrackRow: View {
    let track: SavedTrack
    let number: Int
    let current: Bool
    let accent: Color
    var vinylOpen = false
    var select: () -> Void
    var trailing: () -> Void
    let trailingIcon: String
    let trailingLabel: String
    let grip: () -> NSItemProvider
    var playNext: (() -> Void)? = nil
    var toggleFavorite: (() -> Void)? = nil
    var delete: (() -> Void)? = nil
    var addToPlaylist: (() -> Void)? = nil
    var body: some View {
        HStack(spacing: 4) {
            Text(number, format: .number).font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(OfflinePlayerPalette.muted).frame(width: 22, alignment: .leading)
            Button(action: select) {
                HStack(spacing: 6) {
                    OfflineVinylThumbnail(track: track, size: 43, accent: accent, opened: vinylOpen).padding(3)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.displayTitle).font(.system(size: 13, weight: .bold))
                            .foregroundStyle(current ? accent : OfflinePlayerPalette.text).lineLimit(1)
                        Text(track.sourceLabel + L10n.artist(track) + " · " + (track.filename as NSString).pathExtension.uppercased() + " · " + track.timeLabel)
                            .font(.system(size: 11)).foregroundStyle(OfflinePlayerPalette.muted).lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
             .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
                let travel = value.translation
                guard abs(travel.width) >= 52, abs(travel.width) > abs(travel.height) * 1.65 else { return }
                if travel.width < 0 { delete?() } else { addToPlaylist?() }
             })
             .contextMenu {
                if track.cloud != nil { CloudPinButton(track:track) }
                if let playNext { Button(L10n.text("Offline play next"), action: playNext) }
                if let addToPlaylist { Button(L10n.text("Add to playlist"), action: addToPlaylist) }
                if let delete { Button(L10n.text("Delete"), role: .destructive, action: delete) }
                if let credit = track.archiveCredit {
                    Link(L10n.text("Online open source"), destination: credit.details)
                    Link(L10n.text("Archive license"), destination: credit.license)
                }
                if let toggleFavorite {
                    Button(L10n.text(track.favorite == true ? "Remove from favorites" : "Add to favorites"), action: toggleFavorite)
                }
             }
            OfflineGlyph("line.3.horizontal", size: 18).foregroundStyle(OfflinePlayerPalette.muted)
                .frame(width: 44, height: 44).contentShape(Rectangle())
                .onDrag(grip).accessibilityHidden(true)
            Button(action: trailing) {
                OfflineGlyph(trailingIcon, size: 19).frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(L10n.text(trailingLabel))
            if let toggleFavorite {
                let favorite = track.favorite == true
                Button(action: toggleFavorite) {
                    OfflineGlyph(favorite ? "heart.fill" : "heart", size: 20)
                        .foregroundStyle(favorite ? accent : OfflinePlayerPalette.muted)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(L10n.text(favorite ? "Remove from favorites" : "Add to favorites"))
            }
        }.frame(height: 68)
         .background(current ? accent.opacity(0.09) : .clear)
         .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.13)).frame(height: 1) }
         .contentShape(Rectangle())
    }
}

private struct OfflineReorderDrop: DropDelegate {
    let target: UUID
    @Binding var dragged: UUID?
    var move: (UUID, UUID) -> Void
    func dropEntered(info: DropInfo) {
        guard let id = dragged, id != target else { return }
        move(id, target)
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { dragged = nil; return true }
}
