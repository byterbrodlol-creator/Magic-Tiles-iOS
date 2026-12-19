import SwiftUI

/// Owned by the player, so dismissing the artist does not cancel the user's import.
/// TelegramMusicSession has one active search. Resolve album tracks in order.
@MainActor final class PlayerArtistImports: ObservableObject {
    typealias Song = PlayerArtistCatalog.Song
    static let batchLimit = 50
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
        var seen = Set<Int64>()
        let tracks = Array(tracks.filter { seen.insert($0.id).inserted }.prefix(Self.batchLimit))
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
                    do {
                        guard let track = try await resolve(song) else { continue }
                        try Task.checkCancellation()
                        let cover = session.inlineCover
                        let url = try await download(track)
                        try Task.checkCancellation()
                        _ = try await game.importExternalAudio(url, title: track.title, artist: track.artist,
                            fallbackCover: cover ?? session.inlineCover, sourceName: "Telegram")
                        player.reconcile()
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
