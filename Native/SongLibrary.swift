import Foundation

/// Main-thread owner of the saved catalogue and playlists. Game remains the
/// selection/presentation coordinator and publishes changes to existing views.
final class SongLibrary {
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
        if track.customCover==true,let url=customCoverURL(track),FileManager.default.fileExists(atPath:url.path){return url}
        if let url=coverURL(track),FileManager.default.fileExists(atPath:url.path){return url}
        return nil
    }
    func createPlaylist(_ name:String)->UUID {
        let item=SongPlaylist(name:name);playlists.append(item);persistPlaylists();return item.id
    }
    func removePlaylist(_ id:UUID){playlists.removeAll{$0.id==id};persistPlaylists()}
    func togglePlaylistTrack(_ id:UUID,_ fingerprint:String){
        guard let i=playlists.firstIndex(where:{$0.id==id})else{return}
        if playlists[i].fingerprints.contains(fingerprint){playlists[i].fingerprints.removeAll{$0==fingerprint}}else{playlists[i].fingerprints.append(fingerprint)}
        persistPlaylists()
    }
    func removeFromPlaylists(_ fingerprint:String){
        for i in playlists.indices{playlists[i].fingerprints.removeAll{$0==fingerprint}}
        persistPlaylists()
    }
    func setStudioLyrics(_ id:UUID,lyrics:String){
        guard let i=tracks.firstIndex(where:{$0.id==id}) else{return}
        tracks[i].downloadedTimedLyrics = nil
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
