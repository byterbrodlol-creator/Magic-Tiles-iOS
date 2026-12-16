import Foundation
import AVFoundation

enum CloudFileTransfer {
    /// Used for sidecars and restore. Keep large payloads on disk even for encrypted SDK sources.
    static func download(_ file: CloudFile, provider: any CloudMusicProvider, limit: Int64) async throws -> URL {
        let fetcher = AudioRangeFetcher(file:file,provider:provider,limit:limit)
        if provider.account.kind != .mega {
            guard case .whole(let temp) = try await fetcher.fetch(nil) else { throw CloudError.corrupt }
            return temp
        }
        guard let size = file.bytes, size > 0, size <= limit else { throw CloudError.tooLarge }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        guard FileManager.default.createFile(atPath:url.path,contents:nil) else { throw CloudError.missing }
        do {
            let out = try FileHandle(forWritingTo:url)
            defer { try? out.close() }
            var written: Int64 = 0
            while written < size {
                try Task.checkCancellation()
                let range = HTTPByteRange(start:written,end:min(written + CloudAudioCache.chunk,size) - 1)
                guard case .bytes(let data,_) = try await fetcher.fetch(range), !data.isEmpty else { throw CloudError.corrupt }
                try out.write(contentsOf:data)
                written += Int64(data.count)
            }
            return url
        } catch { try? FileManager.default.removeItem(at:url); throw error }
    }

    static func data(_ file: CloudFile, provider: any CloudMusicProvider, limit: Int64) async throws -> Data {
        let temp = try await download(file,provider:provider,limit:limit)
        defer { try? FileManager.default.removeItem(at:temp) }
        guard Int64(try temp.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0) <= limit else { throw CloudError.tooLarge }
        return try Data(contentsOf:temp)
    }
}

struct CloudMetadata {
    var metadata: TrackMetadata
    var duration: Double
    var bitrate: Int?
    var digest: String?
    var peaks: [CGFloat]?

    static func extract(_ asset: AVURLAsset, song: SavedTrack, account: CloudAccount?,
                        local: CloudLocalAudio?, waveform: Bool, sidecars: Bool) async throws -> CloudMetadata {
        guard let ref = song.cloud, let cover = SongLibrary.coverURL(song) else { throw CloudError.missing }
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0, duration < 1e10 else { throw CloudError.corrupt }
        var info = song.metadata ?? TrackMetadata()
        if let local {
            info = TrackMetadata.read(local.audio.url,cover:cover)
            if info.lyrics?.isEmpty != false || (ref.lyrics != nil && song.metadata?.lyrics?.isEmpty == false) {
                info.lyrics = song.metadata?.lyrics
            }
            if song.metadata?.artwork == true && FileManager.default.fileExists(atPath:cover.path) { info.artwork = true }
        } else {
            let rows = try await asset.load(.commonMetadata)
            func value(_ key: AVMetadataIdentifier) async -> String? {
                guard let row = rows.first(where:{ $0.identifier == key }) else { return nil }
                return try? await row.load(.stringValue)
            }
            info.title = await value(.commonIdentifierTitle) ?? info.title
            info.artist = await value(.commonIdentifierArtist) ?? info.artist
            info.album = await value(.commonIdentifierAlbumName) ?? info.album
            if let row = rows.first(where:{ $0.identifier == .commonIdentifierArtwork }),
               let bytes = try? await row.load(.dataValue),
               bytes.count <= 16 << 20, let jpg = CoverCache.jpeg(bytes) {
                try jpg.write(to:cover,options:.atomic)
                info.artwork = true
            }
            if let words = try? await asset.load(.lyrics), !words.isEmpty { info.lyrics = String(words.prefix(12000)) }
        }
        try Task.checkCancellation()
        if sidecars, let provider = try? account?.provider() {
            if let file = ref.lyrics,
               let data = try? await CloudFileTransfer.data(file,provider:provider,limit:1 << 20),
               let lrc = String(data:data,encoding:.utf8) ?? String(data:data,encoding:.utf16), !lrc.isEmpty {
                info.lyrics = String(lrc.prefix(12000))
            }
            if !info.artwork, let file = ref.artwork,
               let bytes = try? await CloudFileTransfer.data(file,provider:provider,limit:12 << 20),
               let jpg = CoverCache.jpeg(bytes) {
                try jpg.write(to:cover,options:.atomic)
                info.artwork = true
            }
        }
        if info.artwork { CoverCache.shared.invalidate(cover) }
        let size = local?.audio.bytes ?? ref.file.bytes
        let rate = size.map { Int(min(1e9,max(0,Double($0) * 8 / duration))) }
        var peaks: [CGFloat]?
        if waveform, let local {
            let file = local.audio.url.deletingLastPathComponent().appendingPathComponent("rms.json")
            if let bytes = try? Data(contentsOf:file), let values = try? JSONDecoder().decode([CGFloat].self,from:bytes),
               !values.isEmpty, values.count <= OfflineSeekGeometry.peakCount { peaks = values }
            else if let samples = try? AudioWaveform.samples(local.audio.url,key:local.audio.digest,envelope:.rms) {
                let values = OfflineSeekGeometry.downsample(samples)
                peaks = values
                try? JSONEncoder().encode(values).write(to:file,options:.atomic)
            }
        }
        try Task.checkCancellation()
        return .init(metadata:info,duration:duration,bitrate:rate,digest:local?.audio.digest,peaks:peaks)
    }
}

extension Game {
    @MainActor @discardableResult
    func updateCloudSong(_ song: SavedTrack, info: CloudMetadata) -> SavedTrack? {
        guard let index = songLibrary.tracks.firstIndex(where:{ $0.id == song.id && $0.filename == song.filename }) else { return nil }
        var updated = songLibrary.tracks[index]
        let previous = updated.fingerprint
        if let hash = info.digest {
            updated.cloud?.digest = hash
            updated.fingerprint = hash
        }
        updated.cloud?.bitrate = info.bitrate
        updated.duration = info.duration
        updated.metadata = info.metadata
        objectWillChange.send()
        songLibrary.tracks[index] = updated
        if updated.fingerprint != previous { songLibrary.remapCloudPlaylists([previous:updated.fingerprint]) }
        songLibrary.persist()
        return updated
    }
}
