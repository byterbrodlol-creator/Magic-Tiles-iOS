// Standalone fixture target only. The production catalogue uses the full
// SavedTrack/SongPlaylist models, not these minimal test stand-ins.
import Foundation

struct SavedTrack:Codable,Identifiable {
    let id:UUID
    let filename:String
    let fingerprint:String
    var customCover:Bool?
    var smartWaveCover:URL?
    var addedAt:Date?
    var favorite:Bool?
    var userLyrics:String?
    var downloadedTimedLyrics:String?
    var downloadedPlainLyrics:String?
    var vionLyricsEdited:Bool?
    var metadata: FixtureTrackMetadata?
    var duration = 180.0
    var artist = "Fixture artist"
    var displayTitle: String { filename }
    var displayLyrics: String { downloadedTimedLyrics ?? userLyrics ?? metadata?.lyrics ?? downloadedPlainLyrics ?? "" }
}
struct FixtureTrackMetadata: Codable {
    var album: String?
    var lyrics: String?
}
struct SongPlaylist:Codable,Identifiable {
    var id=UUID()
    var name:String
    var fingerprints:[String]=[]
    var importedAlbumID: Int64? = nil
    var telegramCollectionKey: String? = nil
}
enum LocalProgressStore {
    static func read<T:Decodable>(_ key:String,fallback:T)->T {fatalError("Fixture must inject persistence")}
    static func write<T:Encodable>(_ value:T,key:String){fatalError("Fixture must inject persistence")}
}
@main struct SongLibraryFixtureTests {
    static var checks=0
    static func check(_ value:@autoclosure ()->Bool,_ message:String){
        guard value() else { fatalError(message) }
        checks+=1
    }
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
        let beforeSelection = playlistWrites
        library.addTracks(["b","a","a","missing",""], to: p)
        library.addTracks(["a","b"], to: p)
        check(playlists.first?.fingerprints == ["b","a"] && playlistWrites == beforeSelection + 1,
              "batch add skips missing songs and duplicates without removing current members")
        let otherA = SavedTrack(id: UUID(), filename: "other.aac", fingerprint: "a")
        var savedGroups = 0, savedCatalogue = 0
        let deletion = SongLibrary(tracks: [a, b, otherA], playlists: playlists,
                                   saveTracks: { _ in savedCatalogue += 1 }, savePlaylists: { _ in savedGroups += 1 })
        check(deletion.forgetTracks([a.id]).isEmpty && deletion.playlists[0].fingerprints == ["b", "a"],
              "deleting one copy preserves playlists and shared maps")
        check(deletion.forgetTracks([b.id, otherA.id]) == ["a","b"] && deletion.playlists[0].fingerprints.isEmpty,
              "removing the final copies cleans membership and reports both orphaned fingerprints")
        check(deletion.forgetTracks([b.id]).isEmpty && savedGroups == 1 && savedCatalogue == 2,
              "one write per changed catalogue, no writes for stale IDs")
        library.removePlaylist(p);check(playlists.isEmpty && library.playlists.isEmpty,"playlist removal persisted")
        let legacy = Data(#"{"id":"10000000-0000-0000-0000-000000000001","name":"Legacy","fingerprints":["a"]}"#.utf8)
        check((try? JSONDecoder().decode(SongPlaylist.self,from:legacy))?.importedAlbumID == nil,"legacy playlists decode without album identity")
        let manual = library.createPlaylist("Album")
        let beforeAlbum = playlistWrites
        library.upsertAlbumPlaylist(428168987,name:"Album",orderedFingerprints:[])
        check(playlistWrites==beforeAlbum,"an empty album does not create a playlist")
        library.upsertAlbumPlaylist(428168987,name:"Album",orderedFingerprints:["b","b"])
        let album = library.playlists.first(where: { $0.importedAlbumID == 428168987 })!
        check(album.id != manual && album.fingerprints==["b"],"partial album is separate from same-named manual playlist")
        library.togglePlaylistTrack(album.id,"extra")
        library.upsertAlbumPlaylist(428168987,name:"Album",orderedFingerprints:["a","b"])
        check(library.playlists.count==2 && playlists.last?.id==album.id && playlists.last?.fingerprints==["a","b","extra"],
              "retry fills canonical order without duplicate membership or dropping custom additions")
        let beforeRepeat = playlistWrites
        library.upsertAlbumPlaylist(428168987,name:"Album",orderedFingerprints:["a","b"])
        check(playlistWrites==beforeRepeat,"repeated album with same tracks is an idempotent no-op")
        let decoded = try! JSONDecoder().decode(SongPlaylist.self, from: legacy)
        check(decoded.telegramCollectionKey == nil && !decoded.usesAlbumCover, "existing playlists keep their cover behavior")
        let spotify = "spotify:playlist:0aBcDeXe1234567890abCD"
        let emptyList = library.upsertTelegramCollection(spotify, name: "Album", orderedFingerprints: [])!
        check(emptyList.fingerprints.isEmpty && playlists.last?.id == emptyList.id, "Get all creates a destination immediately")
        check(!emptyList.usesAlbumCover && emptyList.id != manual && emptyList.id != album.id, "playlist uses member artwork and a distinct identity")
        let partial = library.upsertTelegramCollection(spotify, name: "Album", orderedFingerprints: ["b", "b", ""])!
        check(partial.id == emptyList.id && partial.fingerprints == ["b"], "partial import uses one copy of each recording")
        library.togglePlaylistTrack(partial.id, "extra")
        let complete = library.upsertTelegramCollection(spotify, name: "Album", orderedFingerprints: ["a", "b"])!
        check(complete.fingerprints == ["a", "b", "extra"], "retry restores playlist order and preserves manual additions")
        check(complete.memberTracks(in: [b, a]).map(\.fingerprint) == ["a", "b"], "cover uses all available members in playlist order")
        let beforeRetry = playlistWrites
        let repeated = library.upsertTelegramCollection(spotify, name: "New title", orderedFingerprints: ["a", "b"])!
        check(playlistWrites == beforeRetry && repeated.id == complete.id, "repeat imports use source identity, not display name")
        let spotifyAlbum = library.upsertTelegramCollection("spotify:album:0aBcDeXe1234567890abCD",
                                                            name: "Album", orderedFingerprints: ["a", "b"])!
        let inlineAlbum = library.upsertTelegramCollection("telegram:album:noize mc:album:2015:2",
                                                           name: "Album", orderedFingerprints: ["a", "b"])!
        check(spotifyAlbum.usesAlbumCover && inlineAlbum.usesAlbumCover && album.usesAlbumCover, "album sources retain a dedicated cover")
        check(Set([spotifyAlbum.id, inlineAlbum.id, complete.id, album.id, manual]).count == 5, "distinct sources never merge by title or bare ID")
        let restored = try! JSONDecoder().decode([SongPlaylist].self, from: JSONEncoder().encode(playlists))
        check(restored.first { $0.id == complete.id }?.telegramCollectionKey == spotify, "collection identity survives relaunch")
        var first = a, last = b
        first.addedAt = Date(timeIntervalSince1970: 1)
        last.addedAt = Date(timeIntervalSince1970: 3)
        last.artist = "Guest"
        last.metadata = .init(album: "Alternate tag")
        var single = SavedTrack(id: UUID(), filename: "solo.flac", fingerprint: "solo")
        single.addedAt = Date(timeIntervalSince1970: 2)
        // The value captured before retry contains only b. Look up the
        // completed album from persisted state, just as a relaunch does.
        let completedAlbum = restored.first { $0.id == album.id }!
        check(album.fingerprints == ["b"] && completedAlbum.fingerprints == ["a", "b", "extra"],
              "the original partial snapshot and completed album share one identity")
        for record in [completedAlbum, spotifyAlbum, inlineAlbum] {
            let lists = [complete, record]
            let rows = SongLibrary.recentAlbums([first, single, last], playlists: lists)
            check(rows.map(\.id) == [record.id, single.id], "sort albums at their newest member without per-track duplicates")
            check(rows.first?.title == record.name && rows.first?.track.id == first.id, "stable title and first sleeve with mixed artists and tags")
            check(rows.first?.album?.memberTracks(in: [last, single, first]).map(\.id) == [first.id, last.id], "open album in download order")
            check(SongLibrary.groupedRows([last, single], playlists: lists).map(\.id) == [record.id, single.id], "partial download retains album identity")
        }
        check(SongLibrary.groupedRows([first, last], playlists: [complete]).map(\.id) == [first.id, last.id], "normal playlist membership does not hide songs")
        check(SongLibrary.recentAlbums([single], playlists: [album]).first?.album == nil, "no phantom item for an empty album")
        last.artist = first.artist
        first.metadata = last.metadata
        check(SongLibrary.recentAlbums([first, last], playlists: []).count == 1, "other albums still group by metadata")
        check(library.upsertTelegramCollection("spotify:playlist:", name: "Invalid", orderedFingerprints: []) == nil, "empty source rejected")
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
        let migrated = try! JSONDecoder().decode(SavedTrack.self, from: JSONEncoder().encode(a))
        check(migrated.downloadedPlainLyrics == nil,"legacy saved tracks need no plaintext migration")
        let empty = SavedTrack(id: UUID(), filename: "New song", fingerprint: "a1")
        var imported = SavedTrack(id: UUID(), filename: "Telegram song", fingerprint: "b2")
        imported.metadata = .init(album: "Album", lyrics: "Original Telegram text")
        let request = PlayerLyricsLookupKey(imported)!
        let emptyRequest = PlayerLyricsLookupKey(empty)!
        var latest: [SavedTrack] = []
        let lookupLibrary = SongLibrary(tracks: [empty, imported], playlists: [], saveTracks: { latest = $0 }, savePlaylists: { _ in })
        var changeEvents = 0
        check(!lookupLibrary.applyPlayerLyrics(.plain("Wrong fallback"), to: request, expected: "Original Telegram text",
              willMutate: { changeEvents += 1 }),"plain fallback overwrote Telegram import")
        check(changeEvents == 0,"rejected result published a change")
        check(lookupLibrary.applyPlayerLyrics(.plain("Verified source text"), to: emptyRequest, expected: "",
              willMutate: { changeEvents += 1 }),"plain fallback not applied to empty track")
        check(lookupLibrary.track(id: empty.id)?.displayLyrics == "Verified source text" && changeEvents == 1,"plain fallback not displayed")
        check(lookupLibrary.applyPlayerLyrics(.timed("[00:05:12] Text"), to: emptyRequest, expected: "Verified source text"),"timed text could not upgrade fallback")
        check(lookupLibrary.track(id: empty.id)?.downloadedPlainLyrics == nil,"obsolete plain fallback retained")
        check(lookupLibrary.applyPlayerLyrics(.timed("[00:05:12] Matching"), to: request, expected: "Original Telegram text"),"timed Telegram upgrade rejected")
        lookupLibrary.persist()
        check(latest.last?.metadata?.lyrics == "Original Telegram text","import was overwritten on disk")
        check(latest.last?.displayLyrics == "[00:05:12] Matching","timed Telegram upgrade was not persisted")
        lookupLibrary.setStudioLyrics(imported.id, lyrics: "Manual edit")
        check(!lookupLibrary.applyPlayerLyrics(.timed("[00:05:12] Stale"), to: request, expected: "Original Telegram text"),"stale request replaced manual edit")
        check(lookupLibrary.track(id: imported.id)?.displayLyrics == "Manual edit","manual lyrics lost priority")
        var ledger = PlayerLyricsLookupLedger()
        let now = Date(timeIntervalSince1970: 100)
        check(ledger.begin(request, now: now) && !ledger.begin(request, now: now),"duplicate in-flight lookup")
        ledger.finish(request, delay: nil, now: now)
        check(ledger.begin(request, now: now),"cancelled lookup consumed retry")
        ledger.finish(request, delay: 120, now: now)
        check(!ledger.begin(request, now: now.addingTimeInterval(119)) && ledger.begin(request, now: now.addingTimeInterval(120)),
              "lookup ignored retry backoff")
        print("SongLibrary fixture: \(checks) assertions passed")
    }
}
