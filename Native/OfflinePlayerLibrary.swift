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
    @ObservedObject var imports: PlayerArtistImports
    let accent: Color
    var addOnly = false
    var vinyl = false
    var vinylStyle = false
    var close: () -> Void
    var waveAccentChanged: ((Color?) -> Void)? = nil
    var openTelegramSetup: (() -> Void)? = nil
    var inactive = false
    // Reserve the expanded controls even while the glass dock is compact.
    // Changing the content height on scroll makes the last rows jump.
    var dockInset: CGFloat = 0
    var minimizeDock: ((Bool) -> Void)? = nil
    @Environment(\.musicAppearance) private var skin
    @State private var pages: [MusicPage] = []
    @State private var recentAlbums: [LibraryAlbumRow] = []
    @State private var source: OfflineLibrarySource = .music
    @StateObject private var waveSession = WaveSession()
    @AppStorage("wave.darkness") private var waveDarkness: Double = 0
    @AppStorage(WaveTelegram.enabledKey) private var waveTelegramEnabled = false
    @AppStorage(WaveTelegram.automaticEnabledKey) private var waveTelegramAutomatic = false
    @AppStorage(MusicBrainzClient.enabledKey) private var waveMusicBrainzEnabled = false
    @AppStorage(ListenBrainzClient.enabledKey) private var waveListenBrainz = false
    @State private var confirmRadio = false
#if DEBUG
    @State private var waveDebug = false
    @State private var debugSkips = 0
    @State private var debugReplay = ""
#endif
    @State private var confirmWaveMusicBrainz = false
    private var allowsWaveTelegram: Bool { waveTelegramEnabled && waveTelegramAutomatic }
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
    @State private var editTrack: SavedTrack?
    @State private var fadeTrack: SavedTrack?
    @State private var deleteError = ""
    @State private var choosing = false
    @State private var selected = Set<UUID>()
    @State private var confirmSelectionDelete = false
    @State private var addSelection = false
    @State private var pickLocal = false
    @State private var localFiles: [URL] = []
    @State private var importingLocal = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    @State private var sourceFilter = CloudLibraryFilter.all
    @AppStorage("player.library.sort") private var sort = "Queue"
    @AppStorage("player.library.reverse") private var reverse = false
    @State private var speechLanguage = "Device"
    @State private var coverSource = "Auto"
    @State private var lyricSource = "Auto"
    private var canReorder: Bool {
        !choosing && sort == "Queue" && sourceFilter != .recent && !(tab == .playlists && playlist != nil)
    }
    private var reversedOrder: Bool {
        guard sort != "Queue" else { return false }
        // The shared game comparator sorts these numeric fields largest first.
        return ["Duration", "BPM"].contains(sort) ? !reverse : reverse
    }
    private var panel: some View { shellPaper.overlay(accent.opacity(0.09)) }
    @StateObject private var songs = CloudLibraryProjection()
    private var tracks: [SavedTrack] { songs.rows }
    private var songQuery: CloudSongQuery {
        .init(revision:game.songLibrary.revision,scope:sourceFilter,search:query,filter:tab == .favorites ? "Favorites" : "All",
              sort:sort,playlist:tab == .playlists ? playlist : nil,flac:tab == .flac,order:player.queue.order, reverse:reversedOrder)
    }

    private var showingWave: Bool { source == .wave && !addOnly }
    private var waveColors: WaveVisualColors {
        WaveVisualColors(mood: waveSession.current?.mood ?? waveSession.mood, darkness: skin.apple ? 0.93 : displayedWaveDarkness)
    }
    private var shellPaper: Color {
        showingWave ? waveColors.paper : skin.apple ? Color.black : (vinylStyle ? OfflinePlayerPalette.background : SpectrumStyle.base)
    }
    private var shellInk: Color { showingWave ? waveColors.ink : .white }
    private var reportedWaveAccent: Color? { showingWave ? waveColors.accent : nil }
    private var waveReveal: AnyTransition {
        reduced ? .identity : .modifier(active: LibraryWaveReveal(fraction: 0),
                                       identity: LibraryWaveReveal(fraction: 1))
    }

    var body: some View {
        browser
            .sheet(isPresented: $pickLocal, onDismiss: { importingLocal = !localFiles.isEmpty }) {
                SongDocumentPicker(onPick: { urls in
                    localFiles = urls
                    pickLocal = false
                }, onCancel: { pickLocal = false }).ignoresSafeArea()
            }
            .sheet(isPresented: $importingLocal, onDismiss: {
                localFiles = []
                player.reconcile()
            }) {
                LocalMusicImport(game: game, files: localFiles, accent: accent)
            }
            .sheet(isPresented: $addSelection) {
                PlayerPlaylistPicker(game: game, accent: skin.apple ? .white : accent,
                    fingerprints: scopedTracks(pages.last).filter { selected.contains($0.id) }.map(\.fingerprint),
                    didAdd: endSelection)
            }
            .alert(L10n.count("Library delete %lld", selected.count), isPresented: $confirmSelectionDelete) {
                Button(L10n.text("Delete"), role: .destructive) {
                    guard songs.isCurrent(songQuery) else { return }
                    let ids = selected.intersection(scopedTracks(pages.last).map(\.id))
                    guard !ids.isEmpty else { return }
                    deleteError = game.deleteSongs(ids)
                    player.reconcile()
                    if deleteError.isEmpty { endSelection() }
                }
                Button(L10n.text("Cancel"), role: .cancel) {}
            } message: { Text(L10n.text("Library delete detail")) }
            .onChange(of: game.songLibrary.revision) { _ in
                if choosing { selected.formIntersection(game.library.map(\.id)) }
                if let playlist, !game.playlists.contains(where: { $0.id == playlist }) {
                    self.playlist = nil
                    if pages.last == .playlist(playlist) { pages.removeLast() }
                    endSelection()
                }
            }
            .onChange(of: query) { _ in selected.removeAll() }
    }

    private var browser: some View {
        // Keep the actual header and source buttons alive: the selector remains the visual
        // origin of the reveal, the accessibility focus and the target of an interrupted tap.
        Group {
            if skin.apple { appleBrowser }
            else {
        VStack(spacing: 0) {
            if choosing { selectionBar(tracks) }
            else { libraryHeader }
            sourceTabs
            ZStack(alignment: .top) {
                if showingWave {
                    waveContent
                        .background(waveColors.paper)
                        .transition(waveReveal)
                        .zIndex(1)
                } else {
                    standardContent
                        .padding(.top, 12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .transition(.opacity)
                }
            }
            .layoutPriority(1)
        }
            }
        }
        .background {
            shellPaper.animation(reduced ? nil : .easeInOut(duration: 0.27),
                                 value: waveSession.current?.mood ?? waveSession.mood)
        }
        .foregroundStyle(shellInk)
            .task(id: songQuery) { await songs.update(songQuery, game: game) }
            .sheet(item: $playlistTrack) { track in
                AddSongPlaylist(game: game, track: track, playerContext: true)
#if SPECTRUM_VISUAL_CAPTURE
                    .onAppear {
                        guard ProcessInfo.processInfo.environment["SPECTRUM_QA_CASE"] == "library-playlist",
                              game.playlists.contains(where: { $0.name == "Fixture album" }) else { return }
                        let file = URL(fileURLWithPath: NSHomeDirectory())
                            .appendingPathComponent("Documents/library-playlist-verified")
                        try? "library-playlist visible\n".write(to: file, atomically: true, encoding: .utf8)
                    }
#endif
            }
            .sheet(item: $editTrack, onDismiss: { player.reconcile() }) { track in
                SongMetadataEditor(game: game, track: track, spectrum: !skin.apple, speechLanguage: $speechLanguage,
                    coverSource: $coverSource, lyricSource: $lyricSource, close: { editTrack = nil }, playerAccent: accent)
            }
            .sheet(item: $fadeTrack) { TrackCrossfadeEditor(player: player, track: $0, accent: accent) }
            .alert(L10n.text("Delete song?"), isPresented: Binding(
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
        .onAppear {
            if showingWave { startWave() }
            waveAccentChanged?(reportedWaveAccent)
        }
#if SPECTRUM_VISUAL_CAPTURE
        .task {
            guard !addOnly else { return }
            if TelegramLayoutFixture.enabled {
                do { try await Task.sleep(nanoseconds: 350_000_000) } catch { return }
                TelegramLayoutFixture.prepare(game: game, imports: imports)
                telegramSource = true
                if skin.apple { pages = [.online] } else { selectSource(.online) }
                return
            }
            if ProcessInfo.processInfo.environment["SPECTRUM_QA_CASE"] == "library-playlist" {
                for _ in 0..<40 {
                    if Task.isCancelled { return }
                    if let track = tracks.first {
                        playlistTrack = track
                        return
                    }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
                return
            }
            guard let mode = waveCaptureMode else { return }
            if mode == "wave-opening" {
                do { try await Task.sleep(nanoseconds: 600_000_000) } catch { return }
            }
            guard !Task.isCancelled else { return }
            if skin.apple {
                // The fixture starts on the player, then changes to the library.
                // Push only after that tab change and the initial queue restore.
                do { try await Task.sleep(nanoseconds: 1_200_000_000) } catch { return }
                pages = [.wave]
            } else { selectSource(.wave) }
        }
#endif
        .onDisappear {
            waveAccentChanged?(nil)
            catalog.close()
            stopWave()
        }
        .onChange(of: inactive) { leaving in
            if leaving {
                if showingWave { selectSource(.music) }
                if source == .online { catalog.stopAudio() }
            }
        }
        .onChange(of: reportedWaveAccent) { value in waveAccentChanged?(value) }
        .onChange(of: allowsWaveTelegram) { _ in waveSession.telegramPermissionChanged() }
        .onChange(of: waveListenBrainz) { _ in waveSession.cataloguePermissionChanged() }
        .onChange(of: waveMusicBrainzEnabled) { _ in waveSession.cataloguePermissionChanged() }
        .onChange(of: game.accountOwner) { _ in
            endSelection()
            importingLocal = false
            pickLocal = false
            localFiles = []
            playlist = nil
            pages = []
            if waveActive { waveSession.configure(game: game) }
        }
        .onChange(of: addOnly) { adding in
            if adding { endSelection() }
            if adding && source == .wave { selectSource(.music) }
        }
    }

    private var libraryHeader: some View {
        HStack(spacing: 8) {
            if addOnly {
                Button(action: close) {
                    OfflineGlyph("chevron.left", size: 22).frame(width: 44, height: 44)
                }.buttonStyle(MenuMotionButtonStyle()).accessibilityLabel(L10n.text("Offline back to player"))
            }
            Text(L10n.text(addOnly ? "Offline add to queue" : skin.apple ? "Music library" : "MUSIC LIBRARY"))
                .font(skin.apple ? .largeTitle.bold() : .system(size: 32, weight: .heavy).italic())
                .lineLimit(1).minimumScaleFactor(0.65)
                .scaleEffect(showingWave ? 0.82 : 1, anchor: .leading)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            if showingWave {
                waveTelegramMenu
                Button {
                    withAnimation(reduced ? nil : SpectrumStyle.motion(0.22)) { waveQueue.toggle() }
                } label: {
                    OfflineGlyph(waveQueue ? "xmark" : "music.note.list", size: 22)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(MenuMotionButtonStyle())
                .accessibilityLabel(L10n.text(waveQueue ? "Close" : "Offline queue"))
            } else if source == .music {
                if !addOnly { libraryMenu }
                sortOptions
            }
        }
        .padding(.horizontal, showingWave ? 16 : 12)
        .frame(minHeight: 55)
    }

    private var standardContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if source == .online {
                onlineSourceContent
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        TextField(L10n.text("Search songs or artists"), text: $query)
                            .padding(12).background(panel).clipShape(RoundedRectangle(cornerRadius: skin.apple ? 13 : 0)).tint(accent)
                            .submitLabel(.search).padding(.horizontal, 16)
                        tabs
                        if tab == .playlists && playlist == nil {
                            playlistCollections
                        } else {
                            if tab == .playlists {
                                Button { endSelection(); playlist = nil } label: {
                                    HStack {
                                        OfflineGlyph("chevron.left", size: 16)
                                        Text(game.playlists.first(where: { $0.id == playlist })?.name ?? L10n.text("Playlists"))
                                            .font(.subheadline.bold()).lineLimit(1)
                                        Spacer()
                                    }.padding(.horizontal, 12).frame(minHeight: 44)
                                        .background(SpectrumStyle.surface).contentShape(Rectangle())
                                }.buttonStyle(.plain).padding(.horizontal, 16)
                            }
                            trackRows(tracks)
                        }
                    }.padding(.vertical, 6)
                }.scrollDismissesKeyboard(.interactively)
                    .modifier(MusicScrollObserver(minimize: skin.glass ? minimizeDock : nil))
            }
            if !skin.apple, let current = player.track {
                OfflinePanelMini(track: current, player: player, accent: accent, vinyl: vinyl,
                    vinylStyle: vinylStyle, artworkAction: close).padding(.horizontal, 16)
#if SPECTRUM_VISUAL_CAPTURE
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { TelegramLayoutFixture.mini = $0 }
#endif
            }
        }.foregroundStyle(.white)


    }

    @ViewBuilder private func librarySongRow(_ track: SavedTrack, number: Int, visible: [SavedTrack]) -> some View {
        let current = track.id == player.track?.id
        let reorder: () -> NSItemProvider = {
            dragged = track.id
            return NSItemProvider(object: track.id.uuidString as NSString)
        }
        if choosing {
            selectionRow(track, number: number, current: current)
        } else if skin.apple {
            HStack(spacing: 6) {
                Button {
                    if addOnly { player.enqueue(track.id); close() }
                    else { player.select(track.id, source: visible.map(\.id)) }
                } label: { MusicRowLabel(track: track, current: current, wavePick: player.isWavePick(track.id)) }
                .accessibilityIdentifier("apple-song-\(number)")
                .accessibilityAddTraits(current ? .isSelected : [])
                if addOnly {
                    Button { player.enqueue(track.id); close() } label: { Image(systemName: "plus.circle").foregroundStyle(.white) }
                } else {
                    if canReorder && pages.last == .songs {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.secondary).frame(width: 28, height: 44).onDrag(reorder)
                    }
                    Menu {
                        Button { game.toggleFavorite(track) } label: { Label(L10n.text("Favorites"), systemImage: track.favorite == true ? "star.slash" : "star") }
                        Button(L10n.text("Offline play next")) { player.playNext(track.id) }
                        Button(L10n.text("Offline add to queue")) { player.enqueue(track.id) }
                        TrackCrossfadeAction(player: player, track: track, selection: $fadeTrack)
                        Button(L10n.text("Add to playlist")) { playlistTrack = track }
                        Button(L10n.text("Edit song")) { editTrack = track }
                        if let playlist {
                            Button(L10n.text("Remove from playlist")) { game.togglePlaylistTrack(playlist, track.fingerprint) }
                        }
                        Button(L10n.text("Delete"), role: .destructive) { deleteTrack = track }
                    } label: { Image(systemName: "ellipsis").frame(width: 40, height: 44).contentShape(Rectangle()) }
                }
            }.frame(minHeight: 60).buttonStyle(.plain)
                .overlay(alignment: .bottom) { Divider().padding(.leading, 58) }
                .onLongPressGesture { if !addOnly { editTrack = track } }
        } else if addOnly {
            OfflineTrackRow(track: track, number: number, current: current, accent: accent,
                            wavePick: player.isWavePick(track.id),
                            vinylOpen: vinyl && player.artworkPlaying && current,
                            select: { player.enqueue(track.id); close() },
                            trailing: { player.enqueue(track.id); close() },
                            trailingIcon: "plus", trailingLabel: "Offline add to queue", grip: reorder)
        } else {
            SpectrumSongRow(track: track, index: number,
                selected: current, busy: game.loading, accent: accent,
                select: {
                    if !current { player.select(track.id, source: visible.map(\.id), autoplay: player.artworkPlaying) }
                }, favorite: { game.toggleFavorite(track) }, stats: { editTrack = track },
                remove: { deleteTrack = track }, addPlaylist: { playlistTrack = track },
                playerActions: .init(enqueue: { player.enqueue(track.id) },
                                     playNext: { player.playNext(track.id) },
                                     reorder: canReorder ? reorder : nil,
                                     vinyl: vinylStyle, opened: vinyl && current && player.artworkPlaying,
                                     paper: shellPaper, wavePick: player.isWavePick(track.id)))
        }
    }

    private var playlistCollections: some View {
        PlaylistDirectory(game: game, accent: accent) { openPlaylist($0) }
            .id(game.accountOwner).padding(.horizontal, 16)
    }

    private var sortOptions: some View {
                Menu {
                    CloudFilterMenu(scope: $sourceFilter, accent: accent, nested: true)
                    Divider()
                    Picker(L10n.text("Sort"), selection: $sort) {
                        ForEach(["Queue","Date added","Title","Artist","Album","Duration","BPM"], id: \.self) {
                            Text(L10n.text($0 == "Queue" && tab == .playlists && playlist != nil ? "Playlist order" : $0)).tag($0)
                        }
                    }
                    if sort != "Queue" {
                        Divider()
                        Picker(L10n.text("Order"), selection: $reverse) {
                            Text(L10n.text("Ascending")).tag(false)
                            Text(L10n.text("Descending")).tag(true)
                        }
                    }
                } label: {
                    Group {
                        if skin.apple { Image(systemName: "arrow.up.arrow.down") }
                        else { SpectrumIcon(symbol: "arrow.up.arrow.down", size: 20) }
                    }
                        .foregroundStyle(skin.apple ? .white : accent).frame(width: 44, height: 44)
                        .overlay(alignment: .topTrailing) {
                            if sourceFilter != .all {
                                Circle().fill(accent).frame(width: 7, height: 7).padding(6)
                            }
                        }
                }.accessibilityLabel(L10n.text("Sort"))
    }

    private func trackRows(_ visible: [SavedTrack]) -> some View {
        LazyVStack(spacing: 0) {
            if visible.isEmpty {
                Text(L10n.text("No results")).font(.subheadline)
                    .foregroundStyle(OfflinePlayerPalette.muted).padding(.vertical, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(Array(visible.enumerated()), id: \.element.id) { index, track in
                librarySongRow(track, number: index + 1, visible: visible)
                    .onDrop(of: [.plainText], delegate: OfflineReorderDrop(target: track.id, dragged: $dragged, move: { id, target in
                        guard canReorder else { return }
                        let moved = OfflineQueue.moving(visible.map(\.id), id: id, before: target)
                        withAnimation(reduced ? nil : .easeOut(duration: 0.18)) {
                            player.reorder(OfflineQueue.replacingVisible(player.queue.order, with: moved))
                        }
                    }))
            }
        }.padding(.horizontal, 16)
            .disabled(choosing && !songs.isCurrent(songQuery))
    }

    private func openPlaylist(_ id: UUID) {
        endSelection()
        sourceFilter = .all
        query = ""
        if skin.apple { pages.append(.playlist(id)) }
        else { tab = .playlists; playlist = id }
    }

    private var sourceTabs: some View {
        let options: [OfflineLibrarySource] = addOnly ? [.music, .online] : OfflineLibrarySource.allCases
        let wave = showingWave
        let plate = wave ? waveColors.plate : accent
        let plateInk = wave ? waveColors.plateInk : SpectrumStyle.ink(accent)
        let ink = wave ? waveColors.ink : Color.white.opacity(0.75)
        return GeometryReader { geo in
            // Same marker and layout identity in both styles. Its edges, not three
            // separate selected backgrounds, move with the normal Spectrum timing.
            let equal = 1 / CGFloat(options.count)
            let weights: [CGFloat] = wave ? [0.39, 0.27, 0.34] : Array(repeating: equal, count: options.count)
            let widths = weights.map { $0 * geo.size.width }
            let index = options.firstIndex(of: source) ?? 0
            let inset: CGFloat = wave ? 0 : 4
            ZStack(alignment: .leading) {
                SpectrumSlant(left: index == 0 ? 0 : 0.20, right: index == options.count - 1 ? 0 : 0.20)
                    .fill(plate)
                    .frame(width: max(1, widths[index] - 2 * inset), height: wave ? 46 : 32)
                    .offset(x: widths.prefix(index).reduce(0, +) + inset)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                HStack(spacing: 0) {
                    ForEach(Array(options.enumerated()), id: \.element) { index, item in
                        Button { selectSource(item) } label: {
                            HStack(spacing: 4) {
                                if item == .wave {
                                    SpectrumIcon(symbol: "waveform", size: 15)
                                }
                                Text(L10n.text(item.rawValue))
                                    .font(.system(size: 13, weight: source == item ? .heavy : .semibold))
                                    .lineLimit(1).minimumScaleFactor(0.65)
                            }
                            .frame(width: widths[index], height: wave ? 46 : 44)
                            .foregroundStyle(item == source ? plateInk : ink)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(MenuMotionButtonStyle())
                        .accessibilityAddTraits(item == source ? .isSelected : [])
                    }
                }
            }
        }
        .frame(height: wave ? 46 : 44)
        .background { if wave { waveColors.paper } else { panel } }
        .overlay(alignment: .top) { shellInk.opacity(wave ? 0.24 : 0).frame(height: 1).allowsHitTesting(false) }
        .overlay(alignment: .bottom) { shellInk.opacity(wave ? 0.24 : 0).frame(height: 1).allowsHitTesting(false) }
        .padding(.horizontal, wave ? 0 : 16)
    }

    private func selectSource(_ destination: OfflineLibrarySource) {
        guard destination != source, !addOnly || destination != .wave else { return }
        endSelection()
        if source == .online { catalog.stopAudio() }
        if source == .wave {
            stopWave()
            waveQueue = false
        }
        let duration = destination == .wave ? SpectrumStyle.open : SpectrumStyle.close
        let animation: Animation? = reduced ? nil : SpectrumStyle.motion(duration)
        // Keep transport/network ownership synchronous; only the view switch is animated.
        withAnimation(animation) { source = destination }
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
              ["wave-energy", "wave-dark", "wave-opening", "wave-loading", "wave-rail",
               "wave-empty", "wave-search", "wave-search-liquid", "wave-rail-empty"].contains(mode) else { return nil }
        return mode
    }

    private func loadWaveVisualFixture(_ mode: String) {
        let documents = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents", isDirectory: true)
        if ["wave-empty", "wave-search", "wave-search-liquid", "wave-rail-empty"].contains(mode) {
            waveSession.loadDiscoveryVisualFixture(showSearch: mode.hasPrefix("wave-search"))
            let marker = "mode=\(mode) mood=\(waveSession.mood.rawValue) ready=\(waveSession.upcoming.count) current=\(waveSession.current != nil) search=\(waveSession.searchProgress != nil)\n"
            try? marker.write(to: documents.appendingPathComponent("wave-visual-state.txt"),
                              atomically: true, encoding: .utf8)
            return
        }
        let cover = documents.appendingPathComponent("wave-reference-cover.jpg")
        let artwork = FileManager.default.fileExists(atPath: cover.path) ? cover : nil
        let recording = TelegramMusicTrack(chatID: 1, messageID: 1, fileID: 1,
                                           title: "Backspin", artist: "Noma", duration: 45, size: 1024)
        let track = WaveCandidate(id: "telegram:" + recording.id, title: recording.title, artist: recording.artist,
                                  mood: .energy, artwork: artwork, duration: 45,
                                  backend: .telegram(recording), canSave: false)
        waveSession.loadVisualFixture(track, mood: .energy, showLoading: mode == "wave-loading")
        let fraction = waveSession.preparation?.fraction ?? -1
        let marker = "mode=\(mode) mood=\(waveSession.mood.rawValue) darkness=\(displayedWaveDarkness) ready=\(waveSession.upcoming.count) fraction=\(fraction)\n"
        try? marker.write(to: documents.appendingPathComponent("wave-visual-state.txt"),
                          atomically: true, encoding: .utf8)
    }
#endif

    @ViewBuilder private var waveContent: some View {
        if waveQueue {
            waveQueueContent(waveColors)
                .transition(.opacity)
        } else {
            WaveScreen(model: waveSession, darkness: displayedWaveDarkness,
                       enableTelegram: waveConsentAction, openQueue: {
                withAnimation(reduced ? nil : SpectrumStyle.motion(0.22)) { waveQueue = true }
            })
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .transition(.opacity)
        }
    }

    private var waveConsentAction: (() -> Void)? {
#if SPECTRUM_VISUAL_CAPTURE
        if waveCaptureMode != nil { return nil }
#endif
        if allowsWaveTelegram { return nil }
        return { confirmWaveTelegram = true }
    }

    @ViewBuilder private var waveLearningOptions: some View {
        if let track = waveSession.current {
            Menu(L10n.text("Wave why")) {
                Text(L10n.text(waveSession.explanation))
                Button(L10n.text("Wave more artist")) { waveSession.guide(.artist) }
                Button(L10n.text("Wave more sound")) { waveSession.guide(.sound) }
                if track.genre != nil {
                    Button(L10n.text("Wave less genre")) { waveSession.guide(.lessGenre) }
                }
                Button(L10n.text("Wave not now")) { waveSession.guide(.later) }
                Button(L10n.text("Wave rest")) { waveSession.guide(.tired) }
                Button(L10n.text("Wave never"), role: .destructive) { waveSession.dislike() }
            }
        }
        Toggle(L10n.text("Wave gaming"), isOn: Binding(
            get: { waveSession.gameMix }, set: { waveSession.setGameMix($0) }
        ))
        if allowsWaveTelegram && waveMusicBrainzEnabled {
            Toggle(L10n.text("Wave radio"), isOn: Binding(
                get: { waveListenBrainz },
                set: { if $0 { confirmRadio = true } else { waveListenBrainz = false } }
            ))
        }
#if DEBUG
        Button("Wave Debug") { waveDebug = true }
#endif
    }

    private var waveTelegramMenu: some View {
        Menu {
            waveLearningOptions
            Button {
                waveSession.analyzeMusicTaste()
            } label: {
                Label(L10n.text(waveSession.isAnalyzingMusicTaste ? "Wave analyzing music taste" : "Wave analyze music taste"),
                      systemImage: "waveform")
            }
            .disabled(waveSession.isAnalyzingMusicTaste)
            .accessibilityIdentifier("wave.analyze-taste")
            if let count = waveSession.analyzedMusicTrackCount, !waveSession.isAnalyzingMusicTaste {
                Text(String(format: L10n.text("Wave music taste result"), count))
            }
            Divider()
            Toggle(L10n.text("Wave use Telegram"), isOn: Binding(
                get: { allowsWaveTelegram },
                set: { enabled in
                    if enabled { confirmWaveTelegram = true }
                    else {
                        waveTelegramAutomatic = false
                        waveTelegramEnabled = false
                    }
                }
            ))
            if allowsWaveTelegram {
                Toggle(L10n.text("Wave MusicBrainz metadata"), isOn: Binding(
                    get: { waveMusicBrainzEnabled },
                    set: { enabled in
                        if enabled { confirmWaveMusicBrainz = true }
                        else { waveMusicBrainzEnabled = false }
                    }
                ))
            }
            if let openTelegramSetup {
                Button(L10n.text("Wave Telegram setup"), action: openTelegramSetup)
            }
        } label: {
            OfflineGlyph("ellipsis", size: 20)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(L10n.text("Wave options"))
#if DEBUG
        .sheet(isPresented: $waveDebug) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(verbatim: debugReplay)
                        .task { debugReplay = await waveSession.replayReport() }
                    Stepper("Simulated skips \(debugSkips)", value: $debugSkips, in: 0...6)
                    Text(verbatim: waveSession.diagnostics(skips: debugSkips)).font(.system(.footnote, design: .monospaced))
                }.padding()
            }
        }
#endif
        .confirmationDialog(L10n.text("Wave radio"), isPresented: $confirmRadio, titleVisibility: .visible) {
            Button(L10n.text("Wave enable radio")) { waveListenBrainz = true }
            Button(L10n.text("Cancel"), role: .cancel) {}
        } message: { Text(L10n.text("Wave radio permission")) }
        .alert(L10n.text("Wave enable Telegram?"), isPresented: $confirmWaveTelegram) {
            Button(L10n.text("Wave enable Telegram")) {
                waveTelegramEnabled = true
                waveTelegramAutomatic = true
                waveMusicBrainzEnabled = true
            }
            Button(L10n.text("Cancel"), role: .cancel) {}
        } message: {
            Text(L10n.text("Wave Telegram confirmation"))
        }
        .confirmationDialog(L10n.text("Wave MusicBrainz metadata"), isPresented: $confirmWaveMusicBrainz, titleVisibility: .visible) {
            Button(L10n.text("Wave enable Telegram")) { waveMusicBrainzEnabled = true }
            Button(L10n.text("Cancel"), role: .cancel) {}
        } message: {
            Text(L10n.text("Wave MusicBrainz permission"))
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
                    Button {
                        waveSession.selectUpcoming(track.id)
                        withAnimation(reduced ? nil : SpectrumStyle.motion(0.22)) { waveQueue = false }
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(track.title).font(.subheadline.bold()).lineLimit(1)
                                Text(track.artist).font(.caption).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            SpectrumIcon(symbol: "play", size: 15)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                        .overlay(alignment: .bottom) {
                            colors.ink.opacity(0.20).frame(height: 1).allowsHitTesting(false)
                        }
                    }
                    .buttonStyle(MenuMotionButtonStyle())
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
                TelegramMusicView(game: game, player: player, imports: imports, accent: accent, onPlay: close,
                    embeddedQuery: $onlineQuery, openCollection: { id in
                        query = ""
                        sourceFilter = .all
                        if skin.apple {
                            pages.append(.playlist(id))
                        } else {
                            tab = .playlists
                            playlist = id
                            selectSource(.music)
                        }
                    })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 6) {
                    TextField(L10n.text("Search track, artist or album"), text: $onlineQuery)
                        .padding(12).musicPanel(skin)
                        .submitLabel(.search).onSubmit(performOnlineSearch)
                    Button(action: performOnlineSearch) {
                        TelegramVectorIcon(glyph: .search, size: 20).frame(width: 44, height: 44)
                            .foregroundStyle(SpectrumStyle.ink(accent)).background(accent)
                            .clipShape(RoundedRectangle(cornerRadius: skin.apple ? 22 : 0))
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
                .clipShape(RoundedRectangle(cornerRadius: skin.apple ? 16 : 0))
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
                            if item == .all && sourceFilter != .all { endSelection(); sourceFilter = .all }
                            guard item != tab || playlist != nil else { return }
                            endSelection()
                            playlist = nil
                            tab = item
                            withAnimation(reduced ? nil : .easeOut(duration: 0.22)) {
                                proxy.scrollTo(item, anchor: .center)
                            }
                        } label: {
                            Text(L10n.text(item.rawValue))
                                .font(.caption.bold()).lineLimit(1).fixedSize()
                                .padding(.horizontal, 12).frame(minWidth: 44, minHeight: 44)
                                .foregroundStyle(tab == item && playlist == nil ? SpectrumStyle.ink(accent) : .white)
                                .background(tab == item && playlist == nil ? accent : (vinylStyle ? OfflinePlayerPalette.surface : SpectrumStyle.surface))
                                .clipShape(RoundedRectangle(cornerRadius: skin.apple ? 22 : 0))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(OfflineArtworkPressStyle())
                        .accessibilityAddTraits(tab == item && playlist == nil ? .isSelected : [])
                        .id(item)
                    }
                    pinnedPlaylists
                }.padding(.horizontal, 16)
            }
        }
    }

    private func performOnlineSearch() {
        catalog.query = onlineQuery
        catalog.search()
    }
}

private extension OfflinePlayerLibrary {
    var pinnedPlaylists: some View {
        PinnedPlaylists(game: game, accent: accent, selection: playlist, choose: openPlaylist)
            .id(game.accountOwner)
    }

    var libraryMenu: some View {
        Menu {
            Button {
                if skin.apple && pages.isEmpty { pages.append(.songs) }
                if !skin.apple && tab == .playlists && playlist == nil { tab = .all }
                dragged = nil
                selected.removeAll()
                choosing = true
            } label: { Label(L10n.text("Library select"), systemImage: "checkmark.circle") }
            .disabled(game.library.isEmpty)
            .accessibilityIdentifier("music-library-select")
            Button { pickLocal = true } label: {
                Label(L10n.text("Import music"), systemImage: "square.and.arrow.down")
            }.disabled(game.loading || game.playing)
                .accessibilityIdentifier("music-library-import")
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3.bold()).foregroundStyle(skin.apple ? .white : accent)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(L10n.text("Library actions"))
        .accessibilityIdentifier("music-library-actions")
    }

    func endSelection() {
        choosing = false
        selected.removeAll()
        addSelection = false
        confirmSelectionDelete = false
    }

    func selectionBar(_ visible: [SavedTrack]) -> some View {
        let allSelected = !visible.isEmpty && visible.allSatisfy { selected.contains($0.id) }
        let pending = !songs.isCurrent(songQuery)
        return HStack(spacing: 4) {
            Button(action: endSelection) {
                Image(systemName: "xmark").frame(width: 44, height: 44)
            }.accessibilityLabel(L10n.text("Cancel"))
                .accessibilityIdentifier("music-library-cancel")
            Text(L10n.count("Library selected %lld", selected.count))
                .font(.subheadline.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            Button {
                if allSelected { selected.removeAll() }
                else { selected = Set(visible.map(\.id)) }
            } label: {
                Image(systemName: allSelected ? "minus.circle" : "checkmark.circle")
                    .frame(width: 44, height: 44)
            }.accessibilityLabel(L10n.text(allSelected ? "Library deselect all" : "Library select all"))
                .disabled(visible.isEmpty || pending)
                .accessibilityIdentifier("music-library-all")
            Button { addSelection = true } label: {
                Image(systemName: "text.badge.plus").frame(width: 44, height: 44)
            }.accessibilityLabel(L10n.text("Add to playlist")).disabled(selected.isEmpty || pending)
                .accessibilityIdentifier("music-library-add")
            Button(role: .destructive) { confirmSelectionDelete = true } label: {
                Image(systemName: "trash").foregroundStyle(.red).frame(width: 44, height: 44)
            }.accessibilityLabel(L10n.text("Delete")).disabled(selected.isEmpty || pending || game.loading || game.playing)
                .accessibilityIdentifier("music-library-delete")
        }
        .buttonStyle(.plain)
        .font(.title3.weight(.semibold))
        .padding(.horizontal, 12).frame(minHeight: 55)
        .musicPanel(skin, radius: skin.glass ? 28 : 0)
        .padding(.horizontal, skin.glass ? 12 : 0)
        .onChange(of: visible.map(\.id)) { selected.formIntersection($0) }
    }

    func selectionRow(_ track: SavedTrack, number: Int, current: Bool) -> some View {
        let marked = selected.contains(track.id)
        return Button {
            if marked { selected.remove(track.id) } else { selected.insert(track.id) }
        } label: {
            HStack(spacing: 10) {
                if skin.apple {
                    MusicRowLabel(track: track, current: current, wavePick: player.isWavePick(track.id))
                } else {
                    Text(String(format: "%02d", number)).font(.caption2.weight(.heavy)).italic()
                        .monospacedDigit().foregroundStyle(.secondary).frame(width: 22, alignment: .leading)
                    Group {
                        if vinylStyle {
                            OfflineVinylThumbnail(track: track, size: 43, accent: accent,
                                                  opened: vinyl && current && player.artworkPlaying, outlined: current)
                        } else { SongArtwork(track: track, size: 43, cornerRadius: 0, compactScrolling: true) }
                    }.padding(3)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.displayTitle).font(.system(size: 14, weight: .semibold))
                        Text(track.sourceLabel + L10n.artist(track) + " · " + track.timeLabel)
                            .font(.caption).foregroundStyle(.secondary)
                        if let bpm = track.bpm {
                            Text(L10n.format("%lld BPM", Int64(Int(bpm.rounded())))).font(.caption2).foregroundStyle(.secondary)
                        }
                    }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }
                Image(systemName: marked ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundStyle(marked ? accent : .white.opacity(0.45))
                    .frame(width: 44, height: 44).accessibilityHidden(true)
            }
            .padding(.horizontal, skin.apple ? 0 : 4)
            .frame(minHeight: skin.apple ? 60 : 68).contentShape(Rectangle())
            .background(accent.opacity(marked ? 0.13 : (skin.apple ? 0 : 0.035)))
            .overlay(alignment: .bottom) { Divider() }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("music-library-select-\(number)")
        .accessibilityAddTraits(marked ? .isSelected : [])
    }
}

/// The same multi-document picker as game mode, with the player's audio
/// importer. Do not select a chart, pause playback or replace an existing song.
@MainActor private struct LocalMusicImport: View {
    let game: Game
    let files: [URL]
    let accent: Color
    @Environment(\.dismiss) private var dismiss
    @Environment(\.musicAppearance) private var skin
    @State private var completed = 0
    @State private var failures: [String] = []
    @State private var added = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(L10n.text("Import music")).font(.headline)
                Spacer()
                Button(L10n.text(completed == files.count ? "Done" : "Cancel import")) { dismiss() }
            }
            ProgressView(value: Double(completed), total: Double(max(1, files.count)))
            Text("\(completed) / \(files.count)").font(.subheadline.monospacedDigit())
            if completed < files.count {
                Text(files[completed].lastPathComponent).lineLimit(2)
            } else {
                Text(L10n.count("Library added %lld", added))
                let existing = completed - added - failures.count
                if existing > 0 { Text(L10n.count("Library existing %lld", existing)).foregroundStyle(.secondary) }
            }
            if !failures.isEmpty {
                Text(L10n.text("Library import failed")).font(.subheadline.bold())
                ScrollView {
                    LazyVStack(alignment: .leading) {
                        ForEach(Array(failures.enumerated()), id: \.offset) { _, name in Text(name) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(22).tint(skin.apple ? MusicAppearance.tint : accent)
        .background((skin.apple ? Color.clear : SpectrumStyle.base).ignoresSafeArea())
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
        .task {
            var known = Set(game.library.map(\.id))
            for url in files {
                guard !Task.isCancelled else { return }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                do {
                    let id = try await game.importExternalAudio(url,
                        title: url.deletingPathExtension().lastPathComponent, artist: "")
                    if known.insert(id).inserted { added += 1 }
                } catch is CancellationError { return }
                catch { failures.append(url.lastPathComponent) }
                completed += 1
            }
        }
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
    @State private var fadeTrack: SavedTrack?
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Spacer(); Capsule().fill(.white.opacity(0.35)).frame(width: 34, height: 4); Spacer() }.padding(.top, 12)
            HStack {
                Text(L10n.text("Offline queue")).font(vinylStyle ? .system(size: 26, weight: .bold) : .system(size: 24, weight: .heavy).italic())
                Spacer()
                if let track = player.track, TrackCrossfadeAction.available(track, player: player) {
                    Menu {
                        TrackCrossfadeAction(player: player, track: track, selection: $fadeTrack)
                    } label: {
                        Image(systemName: "ellipsis").font(.title3.bold())
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(track.displayTitle)
                }
                Button(action: close) { OfflineGlyph("xmark", size: 20).frame(width: 44, height: 44) }.buttonStyle(.plain).accessibilityLabel(L10n.text("Close"))
            }
            if let track = player.track {
                Text(L10n.text("Playing now")).font(.caption2.bold()).foregroundStyle(.secondary)
                OfflinePanelMini(track: track, player: player, accent: accent, vinyl: vinyl,
                    vinylStyle: vinylStyle, artworkAction: close)
                    .contextMenu { TrackCrossfadeAction(player: player, track: track, selection: $fadeTrack) }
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
                                wavePick: player.isWavePick(id),
                                select: { player.select(id) }, trailing: { player.removeUpcoming(id) },
                                trailingIcon: "xmark", trailingLabel: "Remove", grip: {
                                    dragged = id
                                    return NSItemProvider(object: id.uuidString as NSString)
                                }, fadeAction: TrackCrossfadeAction(player: player, track: track, selection: $fadeTrack))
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
            .sheet(item: $fadeTrack) { TrackCrossfadeEditor(player: player, track: $0, accent: accent) }
    }
}

struct PlaylistSleeve: View {
    let list: SongPlaylist
    let tracks: [SavedTrack]
    let size: CGFloat
    @State private var image: (id: UUID, artwork: UIImage)?
    @State private var revision = 0

    var body: some View {
        if list.usesAlbumCover {
            albumArtwork
        } else {
            SpectrumPlaylistArtwork(tracks: tracks, size: size, palette: ThemeStyle.current)
        }
    }

    private var albumArtwork: some View {
        Group {
            if let image, image.id == list.id {
                Image(uiImage: image.artwork).resizable().scaledToFill()
            } else if let fallback = tracks.first {
                SongArtwork(track: fallback, size: size, cornerRadius: 0)
            } else {
                Rectangle().fill(SpectrumStyle.surface)
            }
        }
        .frame(width: size, height: size).clipped()
        .onReceive(NotificationCenter.default.publisher(for: CoverCache.changed)) { notice in
            if notice.object as? String == SongLibrary.playlistCoverURL(list.id)?.path { revision += 1 }
        }
        .task(id: "\(list.id):\(revision)") {
            guard let url = SongLibrary.playlistCoverURL(list.id) else { return }
            let cover = await Task.detached(priority: .utility) { CoverCache.shared.image(url) }.value
            if !Task.isCancelled { image = cover.map { (list.id, $0) } }
        }
    }
}

/// A short, clipping-only reveal: grows out of the selected center plate without
/// distorting the cover or translating the tab bar. No timers or screenshots.
private struct LibraryWaveReveal: AnimatableModifier {
    var fraction: CGFloat
    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    func body(content: Content) -> some View {
        content.clipShape(LibraryWaveAperture(fraction: fraction))
    }
}

private struct LibraryWaveAperture: Shape {
    let fraction: CGFloat
    func path(in bounds: CGRect) -> Path {
        let t = min(1, max(0, fraction))
        let left = bounds.minX + bounds.width * 0.39 * (1 - t)
        let right = bounds.minX + bounds.width * (0.66 + 0.34 * t)
        let edge = bounds.minY + bounds.height * t
        let slope = min(32, bounds.height * 0.12) * 4 * t * (1 - t)
        return Path { path in
            path.move(to: CGPoint(x: left, y: bounds.minY))
            path.addLine(to: CGPoint(x: right, y: bounds.minY))
            path.addLine(to: CGPoint(x: right, y: max(bounds.minY, edge - slope)))
            path.addLine(to: CGPoint(x: left, y: edge))
            path.closeSubpath()
        }
    }
}

/// The library, queue and lyrics share the same controls and real playback.
@MainActor struct OfflinePanelMini: View {
    @Environment(\.musicAppearance) private var skin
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
                    if skin.apple { SongArtwork(track: track, size: 40, cornerRadius: 7) }
                    else { OfflineVinylThumbnail(track: track, size: 37, accent: accent, opened: vinyl && player.artworkPlaying) }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.displayTitle).font(.system(size: 13, weight: .bold)).lineLimit(1)
                        HStack(spacing: 5) {
                            Text(L10n.artist(track)).font(.system(size: 11)).lineLimit(1).foregroundStyle(OfflinePlayerPalette.muted)
                            if player.isWavePick(track.id) { WavePickBadge() }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if skin.apple { MiniTransport(player: player) }
            else {
            Button { player.toggle() } label: {
                OfflinePlayMorph(playing: player.artworkPlaying, size: 23)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(L10n.text(player.artworkPlaying ? "Pause" : "Play"))
            Button { player.skip(1) } label: {
                OfflineGlyph("forward.end.fill", size: 23).frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(L10n.text("Next"))
            }
        }.padding(.horizontal, skin.apple ? 13 : 6).padding(.vertical, skin.apple ? 3 : 6).background(skin.apple ? Color.clear : vinylStyle ? OfflinePlayerPalette.surface : SpectrumStyle.surface)
         .modifier(MiniSurface(glass: skin.glass, flat: !skin.apple))
         .overlay(alignment: .top) {
            if !skin.apple { OfflineMiniProgress(clock: player.clock, duration: player.duration, accent: accent) }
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
    let wavePick: Bool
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
    var fadeAction: TrackCrossfadeAction? = nil
    var body: some View {
        HStack(spacing: 4) {
            Text(number, format: .number).font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(OfflinePlayerPalette.muted).frame(width: 22, alignment: .leading)
            Button(action: select) {
                HStack(spacing: 6) {
                    OfflineVinylThumbnail(track: track, size: 43, accent: accent, opened: vinylOpen).padding(3)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            Text(track.displayTitle).font(.system(size: 13, weight: .bold))
                                .foregroundStyle(current ? accent : OfflinePlayerPalette.text).lineLimit(1)
                            if wavePick { WavePickBadge() }
                        }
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
                if let fadeAction { fadeAction }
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

private enum MusicPage: Hashable {
    case songs, albums, artists, favorites, flac, playlists, wave, online, search
    case album(String), artist(String), playlist(UUID)
}

private extension OfflinePlayerLibrary {
    var appleBrowser: some View {
        NavigationStack(path: $pages) {
            ScrollView {
                VStack(spacing: 0) {
                    pinnedPlaylists
                    category(.playlists, "Playlists", "music.note.list")
                    category(.artists, "Artists", "music.mic")
                    category(.albums, "Albums", "square.stack")
                    category(.songs, "Songs", "music.note")
                    category(.favorites, "Favorites", "star")
                    category(.flac, "FLAC", "waveform")
                    if !addOnly { category(.wave, "Wave", "waveform.path.ecg") }
                    category(.online, "Online", "globe")
                    if !recentAlbums.isEmpty {
                        Text(L10n.text("Recently Added")).font(.title2.bold())
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 24).padding(.bottom, 14)
                        albumGrid(recentAlbums)
                    }
                }.padding(.horizontal, 20).padding(.bottom, 20 + dockInset)
            }
            .modifier(MusicScrollObserver(minimize: skin.glass ? minimizeDock : nil))
            .navigationTitle(L10n.text(addOnly ? "Offline add to queue" : "Music library"))
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                if addOnly {
                    ToolbarItem(placement: .cancellationAction) { Button(L10n.text("Cancel"), action: close) }
                } else {
                    ToolbarItem(placement: .primaryAction) { libraryMenu }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { pages.append(.search) } label: { Image(systemName: "magnifyingglass") }
                        .accessibilityLabel(L10n.text("Search"))
                }
            }
            .navigationDestination(for: MusicPage.self) { page in destination(page) }
        }.tint(.white)
            .task(id: game.songLibrary.revision) {
                let snapshot = game.library, lists = game.playlists
                let result = await Task.detached(priority: .userInitiated) {
                    SongLibrary.recentAlbums(snapshot, playlists: lists)
                }.value
                if !Task.isCancelled { recentAlbums = result }
            }
            .onChange(of: pages) { path in
                minimizeDock?(false)
                let page = path.last
                if page != .songs { endSelection() }
                if case .playlist = page { sourceFilter = .all }
                if page != .search { query = "" }
                if case .playlist(let id) = page { tab = .playlists; playlist = id }
                else { playlist = nil; tab = page == .favorites ? .favorites : page == .flac ? .flac : .all }
                selectSource(page == .wave ? .wave : page == .online ? .online : .music)
            }
            .onChange(of: inactive) { leaving in
                if leaving && pages.last == .wave { pages.removeLast() }
            }
    }

    func albumTitle(_ track: SavedTrack) -> String {
        if let title = track.metadata?.album, !title.isEmpty { return title }
        return track.displayTitle
    }
    func category(_ page: MusicPage, _ label: String, _ symbol: String) -> some View {
        NavigationLink(value: page) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 21)).frame(width: 28).foregroundStyle(accent)
                Text(L10n.text(label)).font(.title3).foregroundStyle(.white)
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(.tertiary)
            }.frame(minHeight: 49).contentShape(Rectangle())
        }.buttonStyle(.plain).overlay(alignment: .bottom) { Divider().padding(.leading, 42) }
    }

    func albumGrid(_ albums: [LibraryAlbumRow]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 135, maximum: 260), spacing: 16)], alignment: .leading, spacing: 20) {
            ForEach(albums) { row in
                let track = row.track
                let page = row.album.map { MusicPage.playlist($0.id) } ?? .album(LibraryAlbumRow.metadataKey(track))
                NavigationLink(value: page) {
                    VStack(alignment: .leading, spacing: 3) {
                        Color.clear.aspectRatio(1, contentMode: .fit)
                            .overlay { GeometryReader { geo in
                                if let list = row.album {
                                    PlaylistSleeve(list: list, tracks: [track], size: geo.size.width)
                                        .clipShape(RoundedRectangle(cornerRadius: skin.glass ? 13 : 7))
                                } else {
                                    SongArtwork(track: track, size: geo.size.width, cornerRadius: skin.glass ? 13 : 7, compactScrolling: true)
                                }
                            } }.padding(.bottom, 4)
                        Text(row.title).font(.subheadline)
                        Text(L10n.artist(track)).font(.subheadline).foregroundStyle(.secondary)
                    }.lineLimit(1).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    func scopedTracks(_ page: MusicPage?) -> [SavedTrack] {
        switch page {
        case .album(let key): return tracks.filter { LibraryAlbumRow.metadataKey($0) == key }
        case .artist(let name): return tracks.filter { $0.artist == name }
        default: return tracks
        }
    }

    @ViewBuilder func destination(_ page: MusicPage) -> some View {
        switch page {
        case .wave:
            waveContent.background(Color.black).foregroundStyle(.white).tint(.white)
                .safeAreaInset(edge: .bottom, spacing: 0) { dockSpacer }
                .navigationTitle(L10n.text("Wave")).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        waveTelegramMenu
                        Button { withAnimation(reduced ? nil : .easeInOut(duration: 0.25)) { waveQueue.toggle() } } label: { Image(systemName: waveQueue ? "xmark" : "list.bullet") }
                    }
                }
        case .online:
            // An inset still lets the scroll view paint through the floating mini player.
            onlineSourceContent.clipped().padding(.bottom, dockInset)
                .navigationTitle(L10n.text("Online")).navigationBarTitleDisplayMode(.inline)
        case .playlists:
            ScrollView {
                VStack(spacing: 0) {
                    pinnedPlaylists
                    PlaylistDirectory(game: game, accent: .white) { openPlaylist($0) }
                        .id(game.accountOwner)
                }.padding(.horizontal, 20).padding(.bottom, dockInset)
            }.navigationTitle(L10n.text("Playlists"))
        case .albums:
            ScrollView {
                albumGrid(recentAlbums.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending })
                    .padding(20).padding(.bottom, dockInset)
            }.navigationTitle(L10n.text("Albums"))
        case .artists:
            let artists = Dictionary(grouping: game.library, by: \.artist)
            let names = artists.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            List(names, id: \.self) { name in
                NavigationLink(value: MusicPage.artist(name)) {
                    HStack(spacing: 14) {
                        if let first = artists[name]?.first {
                            SongArtwork(track: first, size: 48, cornerRadius: 24, compactScrolling: true)
                        }
                        Text(name).font(.body).lineLimit(2)
                    }.frame(minHeight: 54)
                }
            }.listStyle(.plain).navigationTitle(L10n.text("Artists"))
                .safeAreaInset(edge: .bottom, spacing: 0) { dockSpacer }
        case .search:
            songList(tracks, title: L10n.text("Search"))
                .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                            prompt: L10n.text("Search track, artist or album"))
        case .album:
            let rows = scopedTracks(page)
            songList(rows, title: rows.first.map(albumTitle) ?? L10n.text("Albums"), collection: true)
        case .artist(let name):
            songList(scopedTracks(page), title: name)
        case .playlist(let id):
            let list = game.playlists.first { $0.id == id }
            songList(tracks, title: list?.name ?? L10n.text("Playlists"), collection: true, list: list)
        default:
            songList(tracks, title: L10n.text(page == .favorites ? "Favorites" : page == .flac ? "FLAC" : "Songs"))
        }
    }

    var dockSpacer: some View {
        Color.clear.frame(height: dockInset).allowsHitTesting(false).accessibilityHidden(true)
    }

    func songList(_ visible: [SavedTrack], title: String, collection: Bool = false,
                  list: SongPlaylist? = nil) -> some View {
        ScrollView {
            if collection && !addOnly && !choosing, let first = visible.first {
                VStack(spacing: 12) {
                    Group {
                        if let list, list.telegramCollectionKey != nil || list.usesAlbumCover {
                            PlaylistSleeve(list: list, tracks: list.memberTracks(in: game.library), size: 188)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        } else {
                            SongArtwork(track: first, size: 188, cornerRadius: 12, compactScrolling: true)
                        }
                    }.shadow(color: .black.opacity(0.25), radius: 16, y: 8)
                    Text(title).font(.title2.bold()).multilineTextAlignment(.center)
                    Button {
                        player.select(first.id, source: visible.map(\.id))
                    } label: {
                        Label(L10n.text("Play"), systemImage: "play.fill")
                            .font(.headline).frame(maxWidth: .infinity).frame(height: 44).musicPanel(skin, radius: 12)
                    }
                }.padding(20)
            }
            // This must travel with the scroll content. An inset outside the
            // NavigationStack is lost when a destination is pushed.
            trackRows(visible)
                .padding(.bottom, dockInset > 0 ? dockInset + 10 : 0)
        }.scrollDismissesKeyboard(.interactively)
            .modifier(MusicScrollObserver(minimize: skin.glass ? minimizeDock : nil))
            .navigationTitle(collection && !addOnly && !visible.isEmpty ? "" : title)
            .navigationBarTitleDisplayMode(collection ? .inline : .large)
            .safeAreaInset(edge: .top, spacing: 0) {
                if choosing { selectionBar(visible) }
            }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    if !choosing {
                        if !addOnly { libraryMenu }
                        sortOptions
                    }
                }
            }
    }
}
