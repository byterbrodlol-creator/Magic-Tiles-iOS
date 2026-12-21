import Foundation

/// One entry in a library overview. Albums keep the ID of the playlist that
/// the importer updates, even when the most recently downloaded track changes.
struct LibraryAlbumRow: Identifiable {
    let track: SavedTrack
    let album: SongPlaylist?
    var id: UUID { album?.id ?? track.id }
    var title: String {
        if let album { return album.name }
        if let title = track.metadata?.album, !title.isEmpty { return title }
        return track.displayTitle
    }

    static func metadataKey(_ track: SavedTrack) -> String {
        if let name = track.metadata?.album?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return track.artist.lowercased() + "\u{1f}" + name.lowercased()
        }
        return track.id.uuidString
    }
}

extension SongPlaylist {
    func memberTracks(in library: [SavedTrack]) -> [SavedTrack] {
        let byKey = Dictionary(library.map { ($0.fingerprint, $0) }, uniquingKeysWith: { first, _ in first })
        return fingerprints.compactMap { byKey[$0] }
    }

    var usesAlbumCover: Bool {
        importedAlbumID != nil || telegramCollectionKey?.hasPrefix("spotify:album:") == true
            || telegramCollectionKey?.hasPrefix("telegram:album:") == true
    }
}

enum PlayerLyricsDownload {
    case timed(String)
    case plain(String)
}

/// Equality is local only. The network receives just recording metadata.
struct PlayerLyricsLookupKey: Hashable {
    let trackID: UUID
    let fingerprint: String
    let title: String
    let artist: String
    let album: String
    let duration: Double

    init?(_ track: SavedTrack) {
        let title = track.displayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let album = track.metadata?.album?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty, title.utf8.count <= 512,
              !artist.isEmpty, artist != "Unknown artist", artist.utf8.count <= 512,
              album.utf8.count <= 512, track.duration.isFinite, (1...3_600).contains(track.duration) else { return nil }
        trackID = track.id
        fingerprint = track.fingerprint
        self.title = title
        self.artist = artist
        self.album = album
        duration = track.duration
    }
}

/// Process-local, bounded negative cache. Cancellation does not consume an attempt.
struct PlayerLyricsLookupLedger {
    private var running = Set<PlayerLyricsLookupKey>()
    private var retry = [PlayerLyricsLookupKey: Date]()

    mutating func begin(_ key: PlayerLyricsLookupKey, now: Date = Date()) -> Bool {
        guard !running.contains(key), (retry[key] ?? .distantPast) <= now else { return false }
        retry.removeValue(forKey: key)
        running.insert(key)
        return true
    }

    mutating func finish(_ key: PlayerLyricsLookupKey, delay: TimeInterval?, now: Date = Date()) {
        running.remove(key)
        guard let delay else { return }
        retry = retry.filter { $0.value > now }
        if retry.count >= 128, let oldest = retry.min(by: { $0.value < $1.value })?.key {
            retry.removeValue(forKey: oldest)
        }
        retry[key] = now.addingTimeInterval(delay)
    }
}

/// Main-thread owner of the saved catalogue and playlists. Game remains the
/// selection/presentation coordinator and publishes changes to existing views.
final class SongLibrary {
    /// Project the caller's existing sort. Only explicit album downloads
    /// claim tracks. Favorites, user playlists and Spotify mixes never do.
    static func groupedRows(_ tracks: [SavedTrack], playlists: [SongPlaylist]) -> [LibraryAlbumRow] {
        let albums = playlists.filter(\.usesAlbumCover)
        guard !albums.isEmpty else { return tracks.map { LibraryAlbumRow(track: $0, album: nil) } }
        let byKey = Dictionary(tracks.map { ($0.fingerprint, $0) }, uniquingKeysWith: { first, _ in first })
        var index: [String: [LibraryAlbumRow]] = [:]
        for album in albums {
            guard let first = album.fingerprints.lazy.compactMap({ byKey[$0] }).first else { continue }
            let row = LibraryAlbumRow(track: first, album: album)
            for key in album.fingerprints where !key.isEmpty { index[key, default: []].append(row) }
        }
        var result: [LibraryAlbumRow] = []
        var seen = Set<UUID>()
        for track in tracks {
            if let rows = index[track.fingerprint] {
                for row in rows where seen.insert(row.id).inserted { result.append(row) }
            } else {
                result.append(LibraryAlbumRow(track: track, album: nil))
            }
        }
        return result
    }

    static func recentAlbums(_ tracks: [SavedTrack], playlists: [SongPlaylist]) -> [LibraryAlbumRow] {
        let sorted = tracks.sorted { ($0.addedAt ?? .distantPast) > ($1.addedAt ?? .distantPast) }
        var seen = Set<String>()
        return groupedRows(sorted, playlists: playlists).filter {
            $0.album != nil || seen.insert(LibraryAlbumRow.metadataKey($0.track)).inserted
        }
    }

    private static let libraryKey="MagicTiles.SavedTracks.v1"
    private static let playlistKey="MT.playlists"
    private(set) var revision: UInt64 = 0
    var tracks:[SavedTrack] { didSet { revision &+= 1 } }
    var playlists:[SongPlaylist] { didSet { revision &+= 1 } }

    private let saveTracks:([SavedTrack])->Void
    private let savePlaylists:([SongPlaylist])->Void
    init(tracks:[SavedTrack],playlists:[SongPlaylist],
         saveTracks:@escaping ([SavedTrack])->Void,savePlaylists:@escaping ([SongPlaylist])->Void) {
        self.tracks=tracks;self.playlists=playlists
        self.saveTracks=saveTracks;self.savePlaylists=savePlaylists
    }
    private static let writer = DispatchQueue(label:"library.persist",qos:.utility)
    private static let lock = NSLock()
    private static var pending = [String:() -> Void]()
    private static func drain(_ key:String) {
        while true {
            lock.lock()
            let next = pending.removeValue(forKey:key)
            lock.unlock()
            guard let next else { return }
            next()
        }
    }
    static let changed = Notification.Name("MagicTiles.libraryChanged")
    private static func write<T:Encodable>(_ value:T, key:String) {
        lock.lock()
        let enqueue = pending[key] == nil
        pending[key] = { LocalProgressStore.write(value,key:key) }
        lock.unlock()
        if enqueue { writer.async { drain(key) } }
        if Thread.isMainThread { NotificationCenter.default.post(name:changed,object:nil) }
        else { DispatchQueue.main.async { NotificationCenter.default.post(name:changed,object:nil) } }
    }
    convenience init(){
        self.init(tracks:LocalProgressStore.read(Self.libraryKey,fallback:[]),
                  playlists:LocalProgressStore.read(Self.playlistKey,fallback:[]),
                  saveTracks:{Self.write($0,key:Self.libraryKey)},
                  savePlaylists:{Self.write($0,key:Self.playlistKey)})
    }
    func persist(){saveTracks(tracks)}
    func persistPlaylists(){savePlaylists(playlists)}
    func track(id:UUID)->SavedTrack?{tracks.first(where:{$0.id==id})}
    func duplicate(fingerprint:String)->SavedTrack?{tracks.first(where:{$0.fingerprint==fingerprint})}
    func audioURL(for id:UUID)->URL? {
        guard let item=track(id:id),let folder=try? Self.trackFolder() else{return nil}
        let url=folder.appendingPathComponent(item.filename)
        return FileManager.default.fileExists(atPath:url.path) ? url:nil
    }
    static func trackFolder() throws -> URL {
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let dir = root.appendingPathComponent("Tracks", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    static func coverURL(_ track:SavedTrack)->URL?{(try? trackFolder())?.appendingPathComponent(track.id.uuidString+".jpg")}
    static func customCoverURL(_ track:SavedTrack)->URL?{(try? trackFolder())?.appendingPathComponent(track.id.uuidString+"-custom.jpg")}
    static func displayCoverURL(_ track:SavedTrack)->URL? {
        if let url = track.smartWaveCover { return url }
        if track.customCover==true,let url=customCoverURL(track),FileManager.default.fileExists(atPath:url.path){return url}
        if let url=coverURL(track),FileManager.default.fileExists(atPath:url.path){return url}
        return nil
    }
    func createPlaylist(_ name:String)->UUID {
        let item=SongPlaylist(name:name);playlists.append(item);persistPlaylists();return item.id
    }
    /// Re-running an album fills its existing playlist without toggling any
    /// membership off or merging a manually named playlist with the same title.
    func upsertAlbumPlaylist(_ albumID: Int64, name: String, orderedFingerprints: [String]) {
        guard albumID > 0, orderedFingerprints.contains(where: { !$0.isEmpty }) else { return }
        _ = mergeCollection(SongPlaylist(name: name, importedAlbumID: albumID), orderedFingerprints)
    }

    /// Create the destination when Get all starts, even before the first track arrives.
    func upsertTelegramCollection(_ sourceKey: String, name: String, orderedFingerprints: [String]) -> SongPlaylist? {
        let source = SongPlaylist(name: name, telegramCollectionKey: sourceKey)
        guard source.usesAlbumCover || sourceKey.hasPrefix("spotify:playlist:"),
              sourceKey.split(separator: ":", maxSplits: 2).count == 3 else { return nil }
        return mergeCollection(source, orderedFingerprints)
    }

    private func mergeCollection(_ source: SongPlaylist, _ orderedFingerprints: [String]) -> SongPlaylist {
        var seen = Set<String>()
        let members = orderedFingerprints.filter { !$0.isEmpty && seen.insert($0).inserted }
        if let index = playlists.firstIndex(where: {
            $0.importedAlbumID == source.importedAlbumID && $0.telegramCollectionKey == source.telegramCollectionKey
        }) {
            let existing = playlists[index].fingerprints
            let combined = members + existing.filter { seen.insert($0).inserted }
            if combined != existing {
                playlists[index].fingerprints = combined
                persistPlaylists()
            }
            return playlists[index]
        }
        var newList = source
        newList.fingerprints = members
        playlists.append(newList)
        persistPlaylists()
        return newList
    }
    static func playlistCoverURL(_ id: UUID) -> URL? {
        (try? trackFolder())?.appendingPathComponent("playlist-" + id.uuidString + ".jpg")
    }
    func removePlaylist(_ id: UUID) {
        if let url = Self.playlistCoverURL(id) { try? FileManager.default.removeItem(at: url) }
        playlists.removeAll { $0.id == id }
        persistPlaylists()
    }
    func togglePlaylistTrack(_ id:UUID,_ fingerprint:String){
        guard let i=playlists.firstIndex(where:{$0.id==id})else{return}
        if playlists[i].fingerprints.contains(fingerprint){playlists[i].fingerprints.removeAll{$0==fingerprint}}else{playlists[i].fingerprints.append(fingerprint)}
        persistPlaylists()
    }
    /// Keep the order of the selection. Adding an existing member must never
    /// remove it, including when a local and cloud copy share a fingerprint.
    func addTracks(_ fingerprints: [String], to id: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        var known = Set(playlists[i].fingerprints)
        let valid = Set(tracks.map(\.fingerprint))
        let additions = fingerprints.filter { !$0.isEmpty && valid.contains($0) && known.insert($0).inserted }
        guard !additions.isEmpty else { return }
        playlists[i].fingerprints.append(contentsOf: additions)
        persistPlaylists()
    }

    /// Commit only the files which were actually removed. Playlists, maps
    /// and cached analysis belong to the recording, not its individual copies.
    func forgetTracks(_ ids: Set<UUID>) -> Set<String> {
        let removed = Set(tracks.lazy.filter { ids.contains($0.id) }.map(\.fingerprint))
        guard !removed.isEmpty else { return [] }
        tracks.removeAll { ids.contains($0.id) }
        let orphaned = removed.subtracting(tracks.map(\.fingerprint))
        var changed = false
        for i in playlists.indices where !orphaned.isDisjoint(with: playlists[i].fingerprints) {
            playlists[i].fingerprints.removeAll { orphaned.contains($0) }
            changed = true
        }
        if changed { persistPlaylists() }
        persist()
        return orphaned
    }
    /// Avoid overwriting imported lyrics, or an edit/replacement that happened during lookup.
    /// The caller validates timing and publishes the committed catalogue change.
    func applyPlayerLyrics(_ result: PlayerLyricsDownload, to key: PlayerLyricsLookupKey, expected: String,
                           willMutate: () -> Void = {}) -> Bool {
        guard let index = tracks.firstIndex(where: { $0.id == key.trackID }),
              PlayerLyricsLookupKey(tracks[index]) == key,
              tracks[index].userLyrics == nil, tracks[index].vionLyricsEdited != true,
              tracks[index].displayLyrics == expected else { return false }
        switch result {
        case .timed(let text):
            willMutate()
            tracks[index].downloadedTimedLyrics = text
            tracks[index].downloadedPlainLyrics = nil
        case .plain(let text):
            guard expected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            willMutate()
            tracks[index].downloadedPlainLyrics = text
        }
        return true
    }

    func setStudioLyrics(_ id:UUID,lyrics:String){
        guard let i=tracks.firstIndex(where:{$0.id==id}) else{return}
        tracks[i].downloadedTimedLyrics = nil
        tracks[i].downloadedPlainLyrics = nil
        tracks[i].userLyrics=lyrics;tracks[i].vionLyricsEdited=true
    }
    func toggleFavorite(_ id:UUID){
        guard let item=track(id:id) else{return}
        setFavorite(id, value: !(item.favorite ?? false))
    }
    func setFavorite(_ id: UUID, value: Bool) {
        guard let i=tracks.firstIndex(where:{$0.id==id}), (tracks[i].favorite ?? false) != value else{return}
        tracks[i].favorite = value
        persist()
    }
}
