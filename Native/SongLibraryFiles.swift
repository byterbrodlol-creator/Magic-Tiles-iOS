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
    private static func motionURL(for id: UUID, version: UUID) throws -> URL {
        try trackFolder().appendingPathComponent("\(id.uuidString)-custom-\(version.uuidString).mov")
    }

    static func customMotionCoverURL(_ track: SavedTrack) -> URL? {
        guard track.customCover == true, let version = track.customCoverVersion,
              let url = try? motionURL(for: track.id, version: version),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    func updateSongInfo(_ id:UUID,title:String,artist:String,cover:Data?,restoreCover:Bool,lyrics:String?=nil,motion:URL?=nil)->String {
        guard let i=tracks.firstIndex(where:{$0.id==id}) else{return "Song not found."}
        let clean=title.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !clean.isEmpty else{return "Enter a title."}
        let previousMovie = cover != nil || restoreCover ? Self.customMotionCoverURL(tracks[i]) : nil
        if let cover=cover {
            guard let url=Self.customCoverURL(tracks[i]) else{return "Cannot access artwork folder."}
            let version = UUID()
            var staged: URL?
            do {
                if let motion {
                    // Both files live on the app's volume. Link the prepared clip
                    // without copying video bytes on the UI thread. The editor
                    // retains its temporary file for a retry if the JPEG fails.
                    let destination = try Self.motionURL(for: id, version: version)
                    try FileManager.default.linkItem(at: motion, to: destination)
                    staged = destination
                }
                try cover.write(to: url, options: .atomic)
                tracks[i].customCover = true
                tracks[i].customCoverVersion = version
                CoverCache.shared.invalidate(url)
            } catch {
                if let staged { try? FileManager.default.removeItem(at: staged) }
                return error.localizedDescription
            }
        }else if restoreCover {
            if let url=Self.customCoverURL(tracks[i]){try? FileManager.default.removeItem(at:url);CoverCache.shared.invalidate(url)}
            tracks[i].customCover=false;tracks[i].customCoverVersion=nil
        }
        if let previousMovie { try? FileManager.default.removeItem(at: previousMovie) }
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
        if let movie = Self.customMotionCoverURL(track) { try? FileManager.default.removeItem(at: movie) }
        for url in [Self.coverURL(track),Self.customCoverURL(track)].compactMap({$0}) {try? FileManager.default.removeItem(at:url);CoverCache.shared.invalidate(url)}
        let root=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        let caches=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask).first
        for base in [root,caches].compactMap({$0}) {
            let cache=base.appendingPathComponent("MusicAnalysis",isDirectory:true)
            if let files=try? FileManager.default.contentsOfDirectory(at:cache,includingPropertiesForKeys:nil){for url in files where url.lastPathComponent.hasSuffix("-"+track.fingerprint+".json"){try? FileManager.default.removeItem(at:url)}}
        }
    }
}
