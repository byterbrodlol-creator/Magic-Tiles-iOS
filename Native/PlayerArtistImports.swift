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

    func enqueueAlbum(_ album: PlayerArtistCatalog.Release, game: Game, player: OfflinePlayback) {
        guard !running else { return }
        running = true
        progress = nil
        progressText = L10n.text("Artist looking for album")
        worker = Task {
            defer { running = false; worker = nil; progress = nil }
            var referenceID: Int64?
            var fingerprints: [Int: String] = [:]
            var total = 0
            var pendingCover: Data?
            @MainActor func persistAlbum() {
                guard let referenceID else { return }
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
                total = targets.count
                let local = game.library
                var claimed = Set<String>()
                for (index,target) in targets.enumerated() {
                    if let value = savedAlbumFingerprint(local, target:target, game:game), claimed.insert(value).inserted {
                        fingerprints[index] = value
                    }
                }
                let needed = Set(targets.indices.filter { fingerprints[$0] == nil })
                persistAlbum()
                if needed.isEmpty {
                    progressText = String(format:L10n.text("Artist album playlist saved"), fingerprints.count, total)
                    return
                }
                guard try await ready() else { progressText = L10n.text("Artist login"); return }
                progressText = L10n.text("Artist waiting for album")
                guard let resolved = try await session.requestArtistAlbum(link:reference.link, title:album.collectionName,
                        artist:album.artistName, total:total, expected:targets, needed:needed, onReceived: { [weak self] count in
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
                    guard revision == session.artistSearchRevision else { throw CancellationError() }
                    progressText = "\(offset + 1)/\(resolved.count) · \(targets[index].title)"
                    progress = 0.35 + 0.65 * Double(offset) / Double(needed.count)
                    do {
                        let id = try await importTrack(track, game:game, player:player, revision:revision)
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
                progressText = String(format:L10n.text("Artist album playlist saved"), fingerprints.count, total)
                if fingerprints.count < total { progressText += " · " + L10n.text("Artist unmatched") }
                if fingerprints.isEmpty { progressText = L10n.text("Artist album no audio") }
            } catch {
                persistAlbum()
                let result = total > 0 && !fingerprints.isEmpty
                    ? " · " + String(format:L10n.text("Artist album playlist saved"), fingerprints.count, total) : ""
                progressText = (Task.isCancelled || error is CancellationError ? L10n.text("Artist cancelled") : error.localizedDescription) + result
            }
        }
    }

    func enqueue(_ tracks: [Song], game: Game, player: OfflinePlayback) {
        var seen = Set<Int64>()
        let tracks = Array(tracks.filter { seen.insert($0.id).inserted }.prefix(Self.batchLimit))
        guard !running, !tracks.isEmpty else { return }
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
                    if alreadySaved(song, in: game) { skipped += 1; continue }
                    progress = Double(index) / Double(tracks.count)
                    progressText = "\(index + 1)/\(tracks.count) · \(song.trackName)"
                    guard !session.busy, session.access == .open, session.downloadProgress == nil else {
                        throw URLError(.resourceUnavailable)
                    }
                    do {
                        guard let track = try await resolve(song) else { continue }
                        try await importTrack(track, game:game, player:player, revision:session.artistSearchRevision)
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
    private func importTrack(_ track: TelegramMusicTrack, game: Game, player: OfflinePlayback, revision: UUID) async throws -> UUID {
        try Task.checkCancellation()
        guard revision == session.artistSearchRevision else { throw CancellationError() }
        let url = try await download(track)
        try Task.checkCancellation()
        guard revision == session.artistSearchRevision else { throw CancellationError() }
        let cover = await session.importArtwork(for: track)
        try Task.checkCancellation()
        guard revision == session.artistSearchRevision else { throw CancellationError() }
        let id = try await game.importExternalAudio(url, title:track.title, artist:track.artist,
                                                   fallbackCover:cover, sourceName:"Telegram")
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
    /// Keep transfer state on the player so Open library and tab changes
    /// don't interrupt the batch or require another bot request.
    func startCollection(_ offer: TelegramCollectionOffer, game: Game, player: OfflinePlayback,
                         retry: Bool = false, index: Int? = nil) {
        guard !running, !session.busy, session.collectionOffer == offer, session.access == .open else { return }
        let revision = session.artistSearchRevision
        if retry {
            guard collectionRevision == revision, collectionOwner == game.accountOwner else { return }
        } else {
            collectionRevision = revision
            collectionOwner = game.accountOwner
            collectionRows = []
            collectionAudio = []
        }
        let owner = game.accountOwner
        let image = offer.card.kind == .album ? session.collectionCover : nil
        guard let listID = game.upsertTelegramCollection(offer.key, name: offer.card.title,
            orderedFingerprints: collectionRows.compactMap(\.fingerprint), albumCover: image) else { return }
        collectionListID = listID
        running = true
        progress = nil
        progressText = L10n.text("Artist waiting for album")
        worker = Task {
            defer { running = false; worker = nil; progress = nil }
            @MainActor func check() throws {
                try Task.checkCancellation()
                guard session.artistSearchRevision == revision, session.access == .open,
                      game.accountOwner == owner, game.playlists.contains(where: { $0.id == listID })
                else { throw CancellationError() }
            }
            do {
                try check()
                // If Telegram didn't send all files, only an explicit batch
                // retry may press the free callback again. A row retry is local.
                if !retry || (index == nil && collectionAudio.count < offer.card.count) {
                    let old = collectionAudio
                    let oldRows = collectionRows
                    var saved: [Int32: TelegramCollectionRow] = [:]
                    for (track, row) in zip(old, oldRows) where row.state == .saved { saved[track.fileID] = row }
                    do {
                        collectionAudio = try await session.collectAudio(offer) { audio in
                            self.progressText = L10n.text("Artist waiting for album") + " \(audio.count)/\(offer.card.count)"
                            self.collectionRows = audio.enumerated().map { position, track in
                                var row = TelegramCollectionRow(id: position, title: track.title, artist: track.artist,
                                                                messageID: track.messageID)
                                if let existing = saved[track.fileID] {
                                    row.state = .saved
                                    row.cover = existing.cover
                                    row.fingerprint = existing.fingerprint
                                }
                                return row
                            }
                        }
                    } catch {
                        // Rows received before a cancelled request may not be
                        // downloaded. Restore only the last committed batch.
                        collectionAudio = old
                        collectionRows = oldRows
                        throw error
                    }
                }
                try check()
                for (i, track) in collectionAudio.enumerated() {
                    guard collectionRows.indices.contains(i), collectionRows[i].state != .saved,
                          index == nil || index == i else { continue }
                    try check()
                    progressText = L10n.text("Downloading audio") + " · \(track.title)"
                    collectionRows[i].state = .downloading(0)
                    do {
                        let url = try await download(track)
                        try check()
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
                    progress = Double(collectionRows.filter { $0.state == .saved }.count) / Double(offer.card.count)
                }
                let saved = collectionRows.filter { $0.state == .saved }.count
                progressText = saved == offer.card.count ? L10n.text("Saved to music library")
                    : L10n.text("Telegram partial collection")
            } catch {
                for i in collectionRows.indices where collectionRows[i].state != .saved {
                    collectionRows[i].state = .failed
                }
                progressText = Task.isCancelled || error is CancellationError ? L10n.text("Artist cancelled")
                    : L10n.notice((error as? TelegramMusicError)?.localizedDescription ?? "Audio import failed.")
            }
        }
    }

    var collectionDisplayRows: [TelegramCollectionRow] {
        var result = collectionRows
        if let progress = session.downloadProgress, let i = result.firstIndex(where: {
            if case .downloading = $0.state { return true }
            return false
        }) { result[i].state = .downloading(progress) }
        return result
    }
}
