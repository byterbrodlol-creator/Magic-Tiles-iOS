// Standalone fixture target only. The production catalogue uses the full
// SavedTrack/SongPlaylist models, not these minimal test stand-ins.
import Foundation

struct SavedTrack:Codable,Identifiable {
    let id:UUID
    let filename:String
    let fingerprint:String
    var customCover:Bool?
    var favorite:Bool?
    var userLyrics:String?
    var downloadedTimedLyrics:String?
    var vionLyricsEdited:Bool?
}
struct SongPlaylist:Codable,Identifiable {
    var id=UUID()
    var name:String
    var fingerprints:[String]=[]
}
enum LocalProgressStore {
    static func read<T:Decodable>(_ key:String,fallback:T)->T {fatalError("Fixture must inject persistence")}
    static func write<T:Encodable>(_ value:T,key:String){fatalError("Fixture must inject persistence")}
}
@main struct SongLibraryFixtureTests {
    static var checks=0
    static func check(_ value:@autoclosure ()->Bool,_ message:String){precondition(value(),message);checks+=1}
    static func main(){
        let a=SavedTrack(id:UUID(),filename:"a.wav",fingerprint:"a"), b=SavedTrack(id:UUID(),filename:"b.wav",fingerprint:"b")
        var withDownloadedLyrics=a
        withDownloadedLyrics.downloadedTimedLyrics="[00:02.30] Previously downloaded"
        var saved:[SavedTrack]=[], playlists:[SongPlaylist]=[]
        var trackWrites=0,playlistWrites=0
        let library=SongLibrary(tracks:[withDownloadedLyrics,b],playlists:[],saveTracks:{saved=$0;trackWrites+=1},savePlaylists:{playlists=$0;playlistWrites+=1})
        check(library.track(id:a.id)?.fingerprint=="a","lookup by ID")
        check(library.duplicate(fingerprint:"b")?.id==b.id,"duplicate fingerprint")
        check(library.duplicate(fingerprint:"absent")==nil,"absent duplicate")
        library.toggleFavorite(a.id);check(library.track(id:a.id)?.favorite==true && saved.first?.favorite==true,"favorite persisted")
        library.toggleFavorite(a.id);check(library.track(id:a.id)?.favorite==false && trackWrites==2,"favorite toggled back")
        library.toggleFavorite(UUID());check(trackWrites==2,"unknown track no write")
        check(library.track(id:a.id)?.downloadedTimedLyrics != nil,"downloaded lyrics start in library")
        library.setStudioLyrics(a.id,lyrics:"sample")
        check(library.track(id:a.id)?.downloadedTimedLyrics == nil,"manual timing replaces downloaded override")
        check(library.track(id:a.id)?.userLyrics=="sample" && library.track(id:a.id)?.vionLyricsEdited==true,"lyrics edit")
        library.persist();check(saved.first?.userLyrics=="sample" && saved.first?.downloadedTimedLyrics==nil && trackWrites==3,"lyrics persist on commit")
        let p=library.createPlaylist("Test")
        check(playlists.first?.id==p && playlistWrites==1,"playlist creation")
        library.togglePlaylistTrack(p,"a");library.togglePlaylistTrack(p,"b")
        check(playlists.first?.fingerprints==["a","b"],"playlist membership order")
        library.togglePlaylistTrack(p,"a");check(playlists.first?.fingerprints==["b"],"toggle removes existing member")
        library.togglePlaylistTrack(p,"a");library.removeFromPlaylists("a")
        check(playlists.first?.fingerprints==["b"],"deleted song removed from playlist")
        library.removePlaylist(p);check(playlists.isEmpty && library.playlists.isEmpty,"playlist removal persisted")
        check(library.tracks.count==2,"playlist edits do not mutate tracks")
        check(SongLibrary.coverURL(a)?.lastPathComponent==a.id.uuidString+".jpg","original cover path")
        check(SongLibrary.customCoverURL(a)?.lastPathComponent==a.id.uuidString+"-custom.jpg","custom cover path")
        let source=URL(fileURLWithPath:"/tmp/selected.MP3")
        let existing=AudioImportFiles.destination(existing:a,duplicate:b,source:source)
        check(existing.0==a.id && existing.1==a.filename,"existing track wins over duplicate")
        let duplicate=AudioImportFiles.destination(existing:nil,duplicate:b,source:source)
        check(duplicate.0==b.id && duplicate.1==b.filename,"duplicate keeps original file")
        let fresh=AudioImportFiles.destination(existing:nil,duplicate:nil,source:source)
        check(fresh.1==fresh.0.uuidString+".MP3","new import preserves extension")
        let noExtension=AudioImportFiles.destination(existing:nil,duplicate:nil,source:URL(fileURLWithPath:"/tmp/selected"))
        check(noExtension.1==noExtension.0.uuidString,"extensionless import has no trailing dot")
        let beforeFeedback = trackWrites
        library.setFavorite(a.id, value: true)
        library.setFavorite(a.id, value: true)
        check(library.track(id:a.id)?.favorite==true && saved.first?.favorite==true && trackWrites==beforeFeedback+1,"duplicate positive feedback writes once")
        library.setFavorite(a.id, value: false)
        library.setFavorite(a.id, value: false)
        library.setFavorite(UUID(), value: true)
        check(library.track(id:a.id)?.favorite==false && saved.first?.favorite==false && trackWrites==beforeFeedback+2,"negative feedback is idempotent; unknown songs ignored")
        print("SongLibrary fixture: \(checks) assertions passed")
    }
}
