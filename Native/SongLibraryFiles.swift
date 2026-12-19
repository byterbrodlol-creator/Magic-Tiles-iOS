import Foundation
import CryptoKit

extension SongLibrary {
    static func fingerprint(_ url: URL,token:PhononCancellation?=nil) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1024*1024), !chunk.isEmpty {
            try token?.check()
            hash.update(data: chunk)
        }
        try token?.check()
        return hash.finalize().map { String(format: "%02x", Int($0)) }.joined()
    }
    func updateSongInfo(_ id:UUID,title:String,artist:String,cover:Data?,restoreCover:Bool,lyrics:String?=nil)->String {
        guard let i=tracks.firstIndex(where:{$0.id==id}) else{return "Song not found."}
        let clean=title.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !clean.isEmpty else{return "Enter a title."}
        if let cover=cover {
            guard let url=Self.customCoverURL(tracks[i]) else{return "Cannot access artwork folder."}
            do{try cover.write(to:url,options:.atomic);CoverCache.shared.invalidate(url);tracks[i].customCover=true;tracks[i].customCoverVersion=UUID()}catch{return error.localizedDescription}
        }else if restoreCover {
            if let url=Self.customCoverURL(tracks[i]){try? FileManager.default.removeItem(at:url);CoverCache.shared.invalidate(url)}
            tracks[i].customCover=false;tracks[i].customCoverVersion=nil
        }
        tracks[i].userTitle=clean;tracks[i].userArtist=artist.trimmingCharacters(in:.whitespacesAndNewlines)
        if let lyrics=lyrics{
            tracks[i].downloadedTimedLyrics = nil
            tracks[i].downloadedPlainLyrics = nil
            let clean=lyrics.trimmingCharacters(in:.whitespacesAndNewlines)
            tracks[i].userLyrics=clean.isEmpty ? nil:String(clean.prefix(12000))
        }
        return ""
    }
    static func removeFiles(_ track:SavedTrack,audio:URL)throws{
        if FileManager.default.fileExists(atPath:audio.path){try FileManager.default.removeItem(at:audio)}
        for url in [Self.coverURL(track),Self.customCoverURL(track)].compactMap({$0}) {try? FileManager.default.removeItem(at:url);CoverCache.shared.invalidate(url)}
        let root=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        let caches=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask).first
        for base in [root,caches].compactMap({$0}) {
            let cache=base.appendingPathComponent("MusicAnalysis",isDirectory:true)
            if let files=try? FileManager.default.contentsOfDirectory(at:cache,includingPropertiesForKeys:nil){for url in files where url.lastPathComponent.hasSuffix("-"+track.fingerprint+".json"){try? FileManager.default.removeItem(at:url)}}
        }
    }
}
