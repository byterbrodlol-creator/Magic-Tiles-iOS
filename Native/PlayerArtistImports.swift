import SwiftUI

/// Owned by the player, so dismissing the artist does not cancel the user's import.
/// TelegramMusicSession has one active search. Resolve album tracks in order.
@MainActor final class PlayerArtistImports: ObservableObject {
    typealias Song = PlayerArtistCatalog.Song
    static let batchLimit = 50
    @Published private(set) var progressText = ""
    @Published private(set) var running = false
    @Published private(set) var progress: Double?
    private var worker: Task<Void, Never>?
    private let session = TelegramMusicSession.shared
    private var ownsDownload = false
    @Published private(set) var collectionRows: [TelegramCollectionRow] = []
    private(set) var collectionRevision: UUID?
    private(set) var collectionListID: UUID?
    private(set) var collectionOwner: String?
    private var collectionAudio: [TelegramMusicTrack] = []
    private var collectionScope = TelegramCollectionScope.all
    @Published private(set) var choosingTracks = false

    func collectionTotal(_ count: Int) -> Int {
        choosingTracks ? count : collectionScope.total(available: count)
    }

    var canChooseMore: Bool {
        collectionScope != .all && collectionRows.contains { $0.state != .saved && !collectionScope.includes($0) }
    }

#if SPECTRUM_VISUAL_CAPTURE
    func loadCollectionFixture(_ rows: [TelegramCollectionRow], owner: String?, status: String, active: Bool) {
        collectionOwner = owner
        collectionRevision = session.artistSearchRevision
        collectionRows = rows
        progressText = status
        running = active
    }
#endif

    func cancel() {
        worker?.cancel()
        if ownsDownload { session.cancelDownload() }
    }

    private func wait(_ seconds: Int, for condition: () -> Bool) async throws {
        for _ in 0..<(seconds * 5) {
            try Task.checkCancellation()
            if condition() { return }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        throw URLError(.timedOut)
    }

    private func ready() async throws -> Bool {
        session.restore()
        try await wait(20, for: { self.session.phase != .starting })
        guard session.phase == .ready else { return false }
        session.prepareAccess()
        try await wait(30, for: {
            self.session.access != .probing && self.session.access != .verifying && !self.session.busy
        })
        return session.access == .open
    }

    private func alreadySaved(_ song: Song, in game: Game) -> Bool {
        game.library.contains {
            $0.unavailable != true && PlayerArtistCatalog.same($0.artist, song.artistName)
                && PlayerArtistCatalog.same($0.displayTitle, song.trackName)
        }
    }

    private func savedAlbumFingerprint(_ tracks: [SavedTrack], target: TelegramMusicResults.AlbumTrack, game: Game) -> String? {
        let matches = tracks.filter {
            $0.cloud == nil && $0.unavailable != true
                && TelegramMusicResults.albumIdentity($0.displayTitle, $0.artist, $0.duration, target)
                && game.audioURL(for:$0.id) != nil
        }
        // Don't skip a download on ambiguous editions in the local library.
        let fingerprints = Set(matches.map(\.fingerprint))
        return fingerprints.count == 1 ? fingerprints.first : nil
    }

    func enqueueAlbum(_ album: PlayerArtistCatalog.Release, game: Game, player: OfflinePlayback,
                      selection: [Song]? = nil) {
        guard !running else { return }
        let owner = game.accountOwner
        running = true
        progress = nil
        progressText = L10n.text("Artist looking for album")
        worker = Task {
            defer { running = false; worker = nil; progress = nil }
            var referenceID: Int64?
            var fingerprints: [Int: String] = [:]
            var requested = Set<Int>()
            var total = 0
            var pendingCover: Data?
            func savedCount() -> Int {
                requested.intersection(fingerprints.keys).count
            }
            @MainActor func persistAlbum() {
                guard let referenceID, game.accountOwner == owner else { return }
                let local = Set(game.library.map(\.fingerprint))
                fingerprints = fingerprints.filter { local.contains($0.value) }
                let ordered = fingerprints.keys.sorted().compactMap { fingerprints[$0] }
                game.upsertAlbumPlaylist(referenceID, name:album.collectionName, orderedFingerprints:ordered)
                if let data = pendingCover, !ordered.isEmpty,
                   let list = game.playlists.first(where: { $0.importedAlbumID == referenceID }),
                   let url = SongLibrary.playlistCoverURL(list.id) {
                    pendingCover = nil
                    if (try? data.write(to: url, options: .atomic)) != nil {
                        CoverCache.shared.invalidate(url)
                    }
                }
            }
            do {
                // Canonical Deezer list, independent of the Apple rows in the UI.
                // We never request a paid ZIP or fan out bot song searches.
                guard let reference = try await PlayerArtistCatalog.telegramAlbumReference(album, maximumCount:Self.batchLimit) else {
                    progressText = L10n.text("Artist album metadata unavailable")
                    return
                }
                try Task.checkCancellation()
                referenceID = reference.id
                let targets = reference.tracks.map {
                    TelegramMusicResults.AlbumTrack(title:$0.title, artist:$0.artist.name, duration:$0.duration)
                }
                guard game.accountOwner == owner else { throw CancellationError() }
                if let selection {
                    // Storefront rows may be missing or ordered differently.
                    // Only unique title/artist/duration matches are eligible.
                    let chosen = selection.map {
                        TelegramMusicResults.AlbumTrack(title: $0.trackName, artist: $0.artistName,
                                                        duration: $0.trackTimeMillis.map { Double($0) / 1000 })
                    }
                    guard let indices = TelegramMusicResults.albumSelection(chosen, in: targets) else {
                        progressText = L10n.text("Artist album metadata unavailable")
                        return
                    }
                    requested = indices
                } else {
                    requested = Set(targets.indices)
                }
                total = requested.count
                let local = game.library
                // Include earlier batches from this exact album when ordering
                // the playlist, without importing unselected library matches.
                let prior = game.playlists.first { $0.importedAlbumID == reference.id }?.memberTracks(in: local) ?? []
                var claimed = Set<String>()
                for (index,target) in targets.enumerated() {
                    let candidates = requested.contains(index) ? local : prior
                    if let value = savedAlbumFingerprint(candidates, target:target, game:game), claimed.insert(value).inserted {
                        fingerprints[index] = value
                    }
                }
                let needed = requested.subtracting(fingerprints.keys)
                persistAlbum()
                if needed.isEmpty {
                    progressText = String(format:L10n.text("Artist album playlist saved"), savedCount(), total)
                    return
                }
                guard try await ready() else { progressText = L10n.text("Artist login"); return }
                guard game.accountOwner == owner else { throw CancellationError() }
                progressText = L10n.text("Artist waiting for album")
                guard let resolved = try await session.requestArtistAlbum(link:reference.link, title:album.collectionName,
                        artist:album.artistName, total:targets.count, expected:targets, needed:needed, onReceived: { [weak self] count in
                    self?.progress = 0.35 * Double(count) / Double(needed.count)
                    self?.progressText = L10n.text("Artist waiting for album") + " \(count)/\(needed.count)"
                }) else {
                    progressText = L10n.text("Artist album unavailable")
                    return
                }
                let revision = session.artistSearchRevision
                if let card = session.artistAlbumCover {
                    pendingCover = await Task.detached(priority: .utility) { CoverCache.jpeg(card) }.value
                    persistAlbum()
                }
                for (offset, pair) in resolved.enumerated() {
                    let (index, track) = pair
                    try Task.checkCancellation()
                    guard revision == session.artistSearchRevision, game.accountOwner == owner,
                          needed.contains(index) else { throw CancellationError() }
                    progressText = "\(offset + 1)/\(resolved.count) · \(targets[index].title)"
                    progress = 0.35 + 0.65 * Double(offset) / Double(needed.count)
                    do {
                        let id = try await importTrack(track, game:game, player:player, revision:revision, owner:owner)
                        if let imported = game.library.first(where: { $0.id == id }),
                           claimed.insert(imported.fingerprint).inserted {
                            fingerprints[index] = imported.fingerprint
                            persistAlbum()
                        }
                    } catch let error as TelegramMusicError {
                        try Task.checkCancellation()
                        switch error {
                        case .invalidReply, .protectedAudio, .tooLarge, .timeout: continue
                        default: throw error
                        }
                    } catch is ExternalAudioImportError {
                        try Task.checkCancellation()
                        continue
                    }
                }
                persistAlbum()
                progressText = String(format:L10n.text("Artist album playlist saved"), savedCount(), total)
                if savedCount() < total { progressText += " · " + L10n.text("Artist unmatched") }
                if savedCount() == 0 { progressText = L10n.text("Artist album no audio") }
            } catch {
                persistAlbum()
                let result = total > 0 && savedCount() > 0
                    ? " · " + String(format:L10n.text("Artist album playlist saved"), savedCount(), total) : ""
                progressText = (Task.isCancelled || error is CancellationError ? L10n.text("Artist cancelled") : error.localizedDescription) + result
            }
        }
    }

    func enqueue(_ tracks: [Song], game: Game, player: OfflinePlayback) {
        var seen = Set<Int64>()
        let tracks = Array(tracks.filter { seen.insert($0.id).inserted }.prefix(Self.batchLimit))
        guard !running, !tracks.isEmpty else { return }
        let owner = game.accountOwner
        running = true
        progressText = L10n.text("Artist connecting")
        worker = Task {
            defer { running = false; worker = nil; progress = nil }
            do {
                guard try await ready() else { progressText = L10n.text("Artist login"); return }
                var saved = 0
                var skipped = 0
                for (index, song) in tracks.enumerated() {
                    try Task.checkCancellation()
                    guard game.accountOwner == owner else { throw CancellationError() }
                    if alreadySaved(song, in: game) { skipped += 1; continue }
                    progress = Double(index) / Double(tracks.count)
                    progressText = "\(index + 1)/\(tracks.count) · \(song.trackName)"
                    guard !session.busy, session.access == .open, session.downloadProgress == nil else {
                        throw URLError(.resourceUnavailable)
                    }
                    do {
                        guard let track = try await resolve(song) else { continue }
                        try await importTrack(track, game:game, player:player, revision:session.artistSearchRevision, owner:owner)
                        saved += 1
                    } catch let error as TelegramMusicError {
                        try Task.checkCancellation()
                        switch error {
                        case .invalidReply, .protectedAudio, .tooLarge: continue
                        default: throw error
                        }
                    }
                }
                progressText = L10n.text("Artist in library") + " \(saved + skipped)/\(tracks.count)"
                if saved + skipped < tracks.count { progressText += " · " + L10n.text("Artist unmatched") }
            } catch {
                progressText = Task.isCancelled ? L10n.text("Artist cancelled") : error.localizedDescription
            }
        }
    }

    @discardableResult
    private func importTrack(_ track: TelegramMusicTrack, game: Game, player: OfflinePlayback,
                             revision: UUID, owner: String?) async throws -> UUID {
        @MainActor func check() throws {
            try Task.checkCancellation()
            guard revision == session.artistSearchRevision, game.accountOwner == owner else { throw CancellationError() }
        }
        try check()
        let url = try await download(track)
        try check()
        let cover = await session.importArtwork(for: track)
        try check()
        let id = try await game.importExternalAudio(url, title:track.title, artist:track.artist,
                                                   fallbackCover:cover, sourceName:"Telegram")
        try check()
        player.reconcile()
        return id
    }

    private func download(_ track: TelegramMusicTrack) async throws -> URL {
        ownsDownload = true
        defer { ownsDownload = false }
        return try await session.download(track)
    }

    private func resolve(_ song: Song) async throws -> TelegramMusicTrack? {
        let term = "\(song.trackName) \(song.artistName)"
        guard let query = TelegramMusicResults.waveQuery(term) else { return nil }
        let previous = session.artistSearchRevision
        session.searchInline(query)
        let search = session.artistSearchRevision
        guard search != previous else { throw TelegramMusicError.notReady }
        try await wait(30, for: { self.session.artistSearchRevision != search || !self.session.busy })
        guard session.artistSearchRevision == search else { throw CancellationError() }
        let title = TelegramMusicResults.normalized(song.trackName)
        let artist = TelegramMusicResults.normalized(song.artistName)
        let duration = song.trackTimeMillis.map { Double($0) / 1000 }
        let target = WaveTelegramSuggestion(artist: song.artistName, title: song.trackName, duration: duration)
        guard let item = TelegramMusicResults.bestArtistImportItem(session.inlineItems, target: target,
                                                                  album: song.collectionName) else { return nil }
        session.selectInline(item)
        guard session.selectedInlineItem == item else { throw TelegramMusicError.notReady }
        let selection = session.artistSearchRevision
        try await wait(45, for: {
            self.session.artistSearchRevision != selection || !self.session.busy || !self.session.tracks.isEmpty
        })
        guard session.artistSearchRevision == selection, session.selectedInlineItem == item else {
            throw CancellationError()
        }
        guard session.access == .open else { throw TelegramMusicError.channelVerification }
        return session.tracks.first { track in
            TelegramMusicResults.normalized(track.title) == title
                && TelegramMusicResults.normalized(track.artist) == artist
                && (duration.map { $0 <= 0 || track.duration == 0 || abs(Double(track.duration) - $0) <= 12 } ?? true)
        }
    }
}

extension PlayerArtistImports {
    enum CollectionAction {
        case all, choose, refresh, download(Set<Int64>), retry(Int?)
    }

    // The mini player allows leaving the screen and deleting files during
    // a batch. Do not write a deleted fingerprint back on the next save.
    private func reconcileSavedTracks(in game: Game) {
        let local = Set(game.library.map(\.fingerprint))
        for i in collectionRows.indices {
            guard let fingerprint = collectionRows[i].fingerprint, !local.contains(fingerprint) else { continue }
            collectionRows[i].fingerprint = nil
            collectionRows[i].state = .failed
            collectionRows[i].cover = nil
        }
    }

    /// Keep transfer state on the player so Open library and tab changes
    /// don't interrupt the batch or require another bot request.
    func startCollection(_ offer: TelegramCollectionOffer, game: Game, player: OfflinePlayback,
                         action: CollectionAction) {
        guard !running, !session.busy, session.collectionOffer == offer, session.access == .open else { return }
        let revision = session.artistSearchRevision
        let owner = game.accountOwner
        let current = collectionRevision == revision && collectionOwner == owner
        if current { reconcileSavedTracks(in: game) }
        let requestMessages: Bool
        var retryIndex: Int?
        switch action {
        case .all, .choose:
            choosingTracks = false
            if case .choose = action {
                choosingTracks = true
                if current, !collectionRows.isEmpty {
                    progressText = collectionAudio.count < offer.card.count
                        ? L10n.text("Album list incomplete") : ""
                    return
                }
            }
            collectionRevision = revision
            collectionOwner = owner
            collectionScope = .all
            collectionListID = nil
            collectionRows = []
            collectionAudio = []
            requestMessages = true
        case .download(let ids):
            guard current, choosingTracks, !ids.isEmpty else { return }
            let scope = TelegramCollectionScope.selected(ids)
            guard scope.pending(collectionRows).count == ids.count else { return }
            collectionScope = scope
            choosingTracks = false
            requestMessages = false
        case .refresh:
            guard current else { return }
            choosingTracks = true
            requestMessages = true
        case .retry(let index):
            guard current, !choosingTracks else { return }
            retryIndex = index
            requestMessages = collectionScope == .all && index == nil && collectionAudio.count < offer.card.count
        }
        let selecting = choosingTracks
        let scope = collectionScope
        let image = offer.card.kind == .album ? session.collectionCover : nil
        // Loading titles alone must never create a playlist or import any file.
        if !selecting {
            guard let listID = game.upsertTelegramCollection(offer.key, name: offer.card.title,
                orderedFingerprints: collectionRows.compactMap(\.fingerprint), albumCover: image) else { return }
            collectionListID = listID
        }
        running = true
        progress = nil
        progressText = L10n.text("Artist waiting for album")
        worker = Task {
            defer { running = false; worker = nil; progress = nil }
            @MainActor func check() throws {
                try Task.checkCancellation()
                guard session.artistSearchRevision == revision, session.access == .open,
                      game.accountOwner == owner,
                      selecting || game.playlists.contains(where: { $0.id == collectionListID })
                else { throw CancellationError() }
            }
            do {
                try check()
                // If Telegram didn't send all files, only an explicit batch
                // retry may press the free callback again. A row retry is local.
                if requestMessages {
                    var saved: [Int32: TelegramCollectionRow] = [:]
                    for (track, row) in zip(collectionAudio, collectionRows) where row.state == .saved {
                        saved[track.fileID] = row
                    }
                    // Messages can arrive out of order. Publish their count as
                    // they arrive, and commit one ordered list after reconciliation.
                    let audio = try await session.collectAudio(offer) { audio in
                        self.progressText = L10n.text("Artist waiting for album") + " \(audio.count)/\(offer.card.count)"
                    }
                    try check()
                    collectionAudio = audio
                    collectionRows = audio.enumerated().map { position, track in
                        let existing = saved[track.fileID]
                        return TelegramCollectionRow(id: position, title: track.title, artist: track.artist,
                            cover: existing?.cover, state: existing?.state ?? .waiting,
                            fingerprint: existing?.fingerprint, messageID: track.messageID)
                    }
                }
                try check()
                if selecting {
                    progressText = collectionAudio.count < offer.card.count
                        ? L10n.text("Album list incomplete") : ""
                    return
                }
                let total = scope.total(available: offer.card.count)
                for i in scope.pending(collectionRows, retryIndex: retryIndex) {
                    try check()
                    let track = collectionAudio[i]
                    progressText = L10n.text("Downloading audio") + " · \(track.title)"
                    collectionRows[i].state = .downloading(0)
                    do {
                        let url = try await download(track)
                        try check()
                        // TDLib clears its byte counter on return. Hold the full
                        // row until the file and artwork are committed locally.
                        collectionRows[i].state = .downloading(1)
                        let fallback: Data?
                        if let image { fallback = image }
                        else { fallback = await session.importArtwork(for: track) }
                        try check()
                        let id = try await game.importExternalAudio(url, title: track.title, artist: track.artist,
                                                                   fallbackCover: fallback, sourceName: "Telegram")
                        try check()
                        guard let item = game.library.first(where: { $0.id == id }) else {
                            throw TelegramMusicError.invalidReply
                        }
                        collectionRows[i].fingerprint = item.fingerprint
                        collectionRows[i].state = .saved
                        reconcileSavedTracks(in: game)
                        game.upsertTelegramCollection(offer.key, name: offer.card.title,
                            orderedFingerprints: collectionRows.compactMap(\.fingerprint), albumCover: nil)
                        player.reconcile()
                        if let path = SongLibrary.displayCoverURL(item) {
                            collectionRows[i].cover = await Task.detached(priority: .utility) {
                                CoverCache.shared.image(path)?.jpegData(compressionQuality: 0.75)
                            }.value
                        }
                    } catch {
                        try check()
                        collectionRows[i].state = .failed
                    }
                    let saved = collectionRows.filter { scope.includes($0) && $0.state == .saved }.count
                    progress = Double(saved) / Double(total)
                }
                let saved = collectionRows.filter { scope.includes($0) && $0.state == .saved }.count
                progressText = saved == total ? L10n.text("Saved to music library")
                    : L10n.text("Telegram partial collection")
            } catch {
                if !selecting {
                    for i in scope.pending(collectionRows, retryIndex: retryIndex) {
                        collectionRows[i].state = .failed
                    }
                }
                progressText = Task.isCancelled || error is CancellationError ? L10n.text("Artist cancelled")
                    : L10n.notice((error as? TelegramMusicError)?.localizedDescription ?? "Audio import failed.")
            }
        }
    }

    var collectionDisplayRows: [TelegramCollectionRow] {
        guard !choosingTracks else { return collectionRows }
        var result = collectionScope == .all ? collectionRows : collectionRows.filter(collectionScope.includes)
        if ownsDownload, let i = result.firstIndex(where: {
            if case .downloading = $0.state { return true }
            return false
        }) { result[i].state = .downloading(session.downloadProgress ?? 1) }
        return result
    }
}
