import Foundation

struct CloudIndexBatch {
    var updates: [SavedTrack]
    var found: Int
    var finishing: Bool
}

struct CloudCheckpoint: Codable {
    var folders: [CloudFolder]
    var token: String
}

/// Build deltas away from SwiftUI. A failed page never makes previously indexed songs disappear.
actor CloudLibraryIndex {
    static let shared = CloudLibraryIndex()
    private let batchSize = 400

    func scan(_ provider: any CloudMusicProvider, previous: [SavedTrack], excluded: Set<String>,
              checkpoint: CloudCheckpoint?, publish: @MainActor (CloudIndexBatch) -> Void) async throws -> CloudCheckpoint? {
        let account = provider.account
        var old = [String:SavedTrack]()
        for song in previous {
            if let ref = song.cloud, ref.account == account.id { old[ref.identity] = song }
        }
        let prior = checkpoint?.folders == account.folders ? checkpoint?.token : nil
        var next: CloudCheckpoint?
        if let rest = provider as? RESTDrive, let change = try? await rest.changeToken(prior) {
            next = CloudCheckpoint(folders:account.folders,token:change.token)
            if !change.changed {
                await publish(.init(updates:[],found:old.values.filter { $0.cloud?.missing == false }.count,finishing:true))
                return next
            }
        }
        var seen = Set<String>(), visited = Set<String>(), pending = [SavedTrack]()
        var failedRoots = Set<UUID>()
        var firstFailure: Error?
        for root in account.folders {
            var stack = [root.path]
            while let path = stack.popLast() {
                try Task.checkCancellation()
                guard visited.insert(path).inserted else { continue }
                var siblings = [String:CloudFile]()
                var audio = [CloudFile]()
                var cursor: String?
                var cursors = Set<String>()
                repeat {
                    try Task.checkCancellation()
                    let page: CloudPage
                    do { page = try await provider.page(path,cursor:cursor) }
                    catch {
                        try Task.checkCancellation()
                        failedRoots.insert(root.id)
                        firstFailure = firstFailure ?? error
                        break
                    }
                    for file in page.items {
                        if file.directory { stack.append(file.path); continue }
                        if ["jpg","jpeg","png","lrc"].contains(file.ext) { siblings[file.name.lowercased()] = file }
                        guard file.audio, file.bytes.map({ $0 > 0 }) ?? true else { continue }
                        audio.append(file)
                    }
                    cursor = page.cursor
                    if let cursor, !cursors.insert(cursor).inserted { throw CloudError.corrupt }
                    if cursor != nil { await publish(.init(updates:[],found:seen.count + audio.count,finishing:false)) }
                } while cursor != nil
                let common = ["cover.jpg","folder.jpg","cover.png","folder.png","cover.jpeg"].compactMap { siblings[$0] }.first
                for file in audio {
                    try Task.checkCancellation()
                    let stem = file.stem.lowercased()
                    var remote = CloudTrack(account:account.id,folder:root.id,file:file,
                                            lyrics:siblings[stem + ".lrc"],
                                            artwork:siblings[stem + ".jpg"] ?? siblings[stem + ".png"] ?? siblings[stem + ".jpeg"] ?? common)
                    let identity = remote.identity
                    guard !excluded.contains(CloudHash.hex(identity)), seen.insert(identity).inserted else { continue }
                    var track: SavedTrack
                    if let prior = old.removeValue(forKey:identity), let before = prior.cloud {
                        if before.key == remote.key || CloudTrackResolver.identical(before,remote) {
                            remote.digest = before.digest
                            remote.bitrate = before.bitrate
                        }
                        if before == remote { continue }
                        track = prior
                        if before.key != remote.key && remote.digest == nil {
                            track.duration = 0
                            track.metadata = nil
                            track.bpm = nil
                            track.fingerprint = remote.key
                        }
                        track.title = file.stem
                        track.filename = remote.filename
                    } else {
                        track = SavedTrack(id:remote.stableID,title:file.stem,filename:remote.filename,
                                           fingerprint:remote.key,duration:0)
                        track.addedAt = Date()
                    }
                    track.cloud = remote
                    pending.append(track)
                    if pending.count >= batchSize {
                        await publish(.init(updates:pending,found:seen.count,finishing:false))
                        pending.removeAll(keepingCapacity:true)
                    }
                }
            }
            if !pending.isEmpty {
                await publish(.init(updates:pending,found:seen.count,finishing:false))
                pending.removeAll(keepingCapacity:true)
            }
        }
        try Task.checkCancellation()
        for var stale in old.values where stale.cloud?.missing == false {
            guard let folder = stale.cloud?.folder, !failedRoots.contains(folder) else { continue }
            stale.cloud?.missing = true
            pending.append(stale)
            if pending.count >= batchSize {
                await publish(.init(updates:pending,found:seen.count,finishing:false))
                pending.removeAll(keepingCapacity:true)
            }
        }
        await publish(.init(updates:pending,found:seen.count,finishing:true))
        if let firstFailure { throw firstFailure }
        return next
    }
}

extension SongLibrary {
    /// Preserve concurrent favorites, custom metadata and scores. Build the lookup once per
    /// batch, not once per row. Indices can change during an import or a local deletion.
    func applyCloud(_ batch: [SavedTrack]) {
        let indices = Dictionary(uniqueKeysWithValues:tracks.indices.map { (tracks[$0].id,$0) })
        var remap: [String:String] = [:]
        for update in batch {
            guard let index = indices[update.id] else { tracks.append(update); continue }
            let previous = tracks[index]
            guard previous.cloud?.identity == update.cloud?.identity else { continue }
            var value = update
            if previous.filename == update.filename || previous.fingerprint == update.fingerprint {
                value = previous
                value.filename = update.filename
                value.title = update.title
                var remote = update.cloud
                remote?.digest = previous.cloud?.digest
                remote?.bitrate = previous.cloud?.bitrate
                value.cloud = remote
            } else {
                value = previous
                value.title = update.title
                value.filename = update.filename
                value.cloud = update.cloud
                value.fingerprint = update.fingerprint
                value.duration = 0
                value.metadata = nil
                value.bpm = nil
                value.resetStatistics()
                remap[previous.fingerprint] = update.fingerprint
            }
            tracks[index] = value
        }
        if !remap.isEmpty {
            for track in tracks { remap[track.fingerprint] = nil }
            remapCloudPlaylists(remap)
        }
    }

    func remapCloudPlaylists(_ map: [String:String]) {
        guard !map.isEmpty else { return }
        var changed = false
        for index in playlists.indices {
            let old = playlists[index].fingerprints
            var seen = Set<String>()
            let updated = old.map { map[$0] ?? $0 }.filter { seen.insert($0).inserted }
            if updated != old { playlists[index].fingerprints = updated; changed = true }
        }
        if changed { persistPlaylists() }
    }
}
