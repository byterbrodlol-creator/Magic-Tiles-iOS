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
