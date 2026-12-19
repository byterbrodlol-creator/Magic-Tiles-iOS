import SwiftUI

/// Owned by the player, so dismissing the artist does not cancel the user's import.
/// TelegramMusicSession has one active search. Resolve album tracks in order.
@MainActor final class PlayerArtistImports: ObservableObject {
    typealias Song = PlayerArtistCatalog.Song
    @Published private(set) var progressText = ""
    @Published private(set) var running = false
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

    func enqueue(_ tracks: [Song], game: Game, player: OfflinePlayback) {
        guard !running, !tracks.isEmpty else { return }
        running = true
        progressText = L10n.text("Artist connecting")
        worker = Task {
            defer { running = false; worker = nil }
            do {
                session.restore()
                try await wait(20, for: { self.session.phase != .starting })
                guard session.phase == .ready else {
                    progressText = L10n.text("Artist login")
                    return
                }
                session.prepareAccess()
                try await wait(30, for: {
                    self.session.access != .probing && self.session.access != .verifying && !self.session.busy
                })
                guard session.access == .open else {
                    progressText = L10n.text("Artist login")
                    return
                }
                var saved = 0
                var skipped = 0
                for (index, song) in tracks.enumerated() {
                    try Task.checkCancellation()
                    if game.library.contains(where: {
                        $0.unavailable != true && PlayerArtistCatalog.same($0.artist, song.artistName)
                            && PlayerArtistCatalog.same($0.displayTitle, song.trackName)
                    }) { skipped += 1; continue }
                    progressText = "\(index + 1)/\(tracks.count) · \(song.trackName)"
                    guard !session.busy, session.access == .open, session.downloadProgress == nil else {
                        throw URLError(.resourceUnavailable)
                    }
                    guard let track = try await resolve(song) else { continue }
                    try Task.checkCancellation()
                    let url = try await download(track)
                    try Task.checkCancellation()
                    _ = try await game.importExternalAudio(url, title: track.title, artist: track.artist,
                        fallbackCover: session.inlineCover, sourceName: "Telegram")
                    player.reconcile()
                    saved += 1
                }
                progressText = L10n.text("Artist in library") + " \(saved + skipped)/\(tracks.count)"
                if saved + skipped < tracks.count { progressText += " · " + L10n.text("Artist unmatched") }
            } catch {
                progressText = Task.isCancelled ? L10n.text("Artist cancelled") : error.localizedDescription
            }
        }
    }

    private func download(_ track: TelegramMusicTrack) async throws -> URL {
        ownsDownload = true
        defer { ownsDownload = false }
        return try await session.download(track)
    }

    private func resolve(_ song: Song) async throws -> TelegramMusicTrack? {
        let term = "\(song.artistName) \(song.trackName)"
        guard term.utf8.count <= 400 else { return nil }
        session.searchInline(term)
        try await wait(30, for: { !self.session.busy })
        let matches = session.inlineItems.filter { item in
            let artist = TelegramMusicResults.metadataValue(item.detail, key: "Artist") ?? item.detail
            return PlayerArtistCatalog.same(item.title, song.trackName)
                && PlayerArtistCatalog.same(artist, song.artistName)
        }
        let albumMatches = matches.filter { item in
            guard let album = TelegramMusicResults.metadataValue(item.detail, key: "Album"),
                  let requested = song.collectionName else { return false }
            return PlayerArtistCatalog.same(album, requested)
        }
        let candidates = albumMatches.isEmpty ? matches : albumMatches
        guard candidates.count == 1, let item = candidates.first else { return nil }
        session.selectInline(item)
        try await wait(45, for: { !self.session.busy || !self.session.tracks.isEmpty })
        guard session.selectedInlineItem == item else { throw URLError(.cancelled) }
        return session.tracks.first { track in
            PlayerArtistCatalog.same(track.title, song.trackName)
                && PlayerArtistCatalog.same(track.artist, song.artistName)
                && abs(track.duration - (song.trackTimeMillis ?? track.duration * 1000) / 1000) <= 5
        }
    }
}
