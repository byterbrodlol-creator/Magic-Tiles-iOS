import Foundation
import AVFoundation

struct CloudRestorePlan {
    var state: CloudSnapshot
    var mapping: [UUID:UUID]
    var folders: Set<CloudCategory>
    var replace: Bool

    static func plan(_ backup: CloudSnapshot, local: CloudSnapshot, options: CloudRestoreOptions) -> Self {
        let categories = options.categories
        let replace = options.replace
        let rebuilding = replace && categories.contains(.library)
        var state = local
        var rows = rebuilding ? [] : local.tracks
        let byID = Dictionary(uniqueKeysWithValues:local.tracks.indices.map { (local.tracks[$0].id,$0) })
        var byIdentity = [String:Int](), cloudByHash = [String:Int](), localByHash = [String:Int]()
        for (index,song) in local.tracks.enumerated() {
            if let ref = song.cloud {
                byIdentity[ref.identity] = index
                if let digest = ref.digest ?? ref.file.sha256, !ref.missing { cloudByHash[digest] = index }
            } else if localByHash[song.fingerprint] == nil || song.unavailable != true {
                localByHash[song.fingerprint] = index
            }
        }
        // An imported ID has priority over reusing it for an equal recording.
        // Never collapse two distinct rows when rebuilding a complete library.
        var reserved = Set(backup.tracks.map(\.id))
        let restoredSlots = Set((backup.accounts ?? []).map(\.id))
        var ids = [UUID:UUID](), fingerprints = [String:String]()
        for source in backup.tracks {
            var match = byID[source.id]
            if match == nil, let ref = source.cloud {
                match = byIdentity[ref.identity]
                if match == nil, let hash = ref.digest ?? ref.file.sha256, let index = cloudByHash[hash],
                   let old = local.tracks[index].cloud, CloudTrackResolver.identical(old,ref) { match = index }
            }
            if match == nil, source.cloud == nil { match = localByHash[source.fingerprint] }
            var value: SavedTrack
            if !rebuilding, let index = match {
                value = rows[index]
                if categories.contains(.library) {
                    value.userTitle = source.userTitle ?? value.userTitle
                    value.userArtist = source.userArtist ?? value.userArtist
                    value.userLyrics = source.userLyrics ?? value.userLyrics
                    if source.downloadedTimedLyrics != nil || source.userLyrics != nil {
                        value.downloadedTimedLyrics = source.downloadedTimedLyrics
                        value.downloadedPlainLyrics = nil
                    } else if let plain = source.downloadedPlainLyrics, value.downloadedTimedLyrics == nil {
                        value.downloadedPlainLyrics = plain
                    }
                    value.metadata = source.metadata ?? value.metadata
                    value.inheritVerification(from:source)
                }
            } else {
                guard categories.contains(.library) else { continue }
                value = source
                if let match {
                    let existing = local.tracks[match]
                    // File names are UUID-based. A metadata-only replacement must not
                    // orphan a local import just because the other device chose a new UUID.
                    let sameLocalAudio = source.cloud == nil && existing.cloud == nil &&
                        existing.fingerprint == source.fingerprint && existing.unavailable != true
                    var useExisting = sameLocalAudio
                    if let before = existing.cloud, let after = source.cloud {
                        let sameBytes = before.key == after.key || CloudTrackResolver.identical(before,after)
                        let keepsSlot = !categories.contains(.accounts) || backup.accounts == nil ||
                            restoredSlots.contains(before.account)
                        useExisting = sameBytes && keepsSlot && !before.missing &&
                            (before.identity == after.identity || after.missing)
                        if before.identity == after.identity { value.cloud?.missing = before.missing }
                    }
                    if useExisting && (existing.id == source.id || reserved.insert(existing.id).inserted) {
                        value = existing.restoringDetails(from:source)
                        value.inheritVerification(from:source)
                    } else { value.inheritVerification(from:existing) }
                }
                value.favorite = match.flatMap { local.tracks[$0].favorite }
                value.customCover = match.flatMap { local.tracks[$0].customCover }
                value.customCoverVersion = match.flatMap { local.tracks[$0].customCoverVersion }
                value.resetStatistics()
                if let match { value.copyStatistics(local.tracks[match]) }
            }
            if categories.contains(.favorites) {
                value.favorite = replace ? source.favorite : (source.favorite == true || value.favorite == true)
            }
            if categories.contains(.art) {
                if replace || value.customCover != true { value.customCoverVersion = source.customCoverVersion }
                value.customCover = replace ? source.customCover : (source.customCover == true || value.customCover == true)
            }
            if categories.contains(.stats), backup.history != nil {
                if replace { value.copyStatistics(source) } else { value.mergeStatistics(source) }
            }
            ids[source.id] = value.id
            fingerprints[source.fingerprint] = value.fingerprint
            if let match { fingerprints[local.tracks[match].fingerprint] = value.fingerprint }
            if !rebuilding, let match { rows[match] = value }
            else { rows.append(value) }
        }
        state.tracks = rows
        let keep = Set(rows.map(\.fingerprint))
        if categories.contains(.library) && !(replace && categories.contains(.playlists)) {
            for index in state.playlists.indices {
                state.playlists[index].relinkFingerprints(fingerprints,live:keep,prune:false)
            }
        }
        if categories.contains(.playlists) {
            var lists = replace ? [] : state.playlists
            let lookup = Dictionary(uniqueKeysWithValues:lists.indices.map { (lists[$0].id,$0) })
            for var list in backup.playlists {
                list.relinkFingerprints(fingerprints,live:keep)
                if let index = lookup[list.id] {
                    var existing = Set(lists[index].fingerprints)
                    lists[index].fingerprints += list.fingerprints.filter { existing.insert($0).inserted }
                } else { lists.append(list) }
            }
            state.playlists = lists
        }
        if categories.contains(.playback), var playback = backup.playback {
            playback.queue.relink(ids,available:rows.map(\.id))
            playback.recent = OfflineQueue.unique(playback.recent.compactMap { ids[$0] })
            state.playback = playback
        }
        if categories.contains(.accounts) { state.accounts = backup.accounts }
        if categories.contains(.library) {
            state.hidden = replace ? (backup.hidden ?? []) : (local.hidden ?? []).union(backup.hidden ?? [])
            for item in rows { if let cloud = item.cloud { state.hidden?.remove(CloudHash.hex(cloud.identity)) } }
        }
        if categories.contains(.settings) {
            state.preferences = backup.preferences
            let added = backup.themes ?? []
            let ids = Set(added.map(\.id))
            state.themes = replace ? added : added + (local.themes ?? []).filter { !ids.contains($0.id) }
        }
        if categories.contains(.maps), let data = backup.maps {
            var maps = replace ? [:] : (local.maps ?? [:])
            for (key,value) in data where keep.contains(value.fingerprint) && (replace || maps[key] == nil) { maps[key] = value }
            state.maps = maps
        }
        if rebuilding { state.maps = state.maps?.filter { keep.contains($0.value.fingerprint) } }
        if categories.contains(.stats), let records = backup.history {
            var merged = ProgressBackup(history:replace ? [] : (local.history ?? []))
            merged.merge(.init(history:records))
            state.history = merged.history
        }
        return Self(state:state,mapping:ids,folders:categories,replace:replace)
    }
}

extension SavedTrack {
    /// Keep the local identity, locator and verified media. Restore the portable
    /// presentation fields. Favorites, cover choice and scores are separate options.
    fileprivate func restoringDetails(from source: SavedTrack) -> SavedTrack {
        var value = self
        value.title = source.title
        value.sourceName = source.sourceName
        value.metadata = source.metadata ?? metadata
        value.bpm = source.bpm ?? bpm
        value.addedAt = source.addedAt
        value.userTitle = source.userTitle
        value.userArtist = source.userArtist
        value.userLyrics = source.userLyrics
        value.downloadedTimedLyrics = source.downloadedTimedLyrics
        value.downloadedPlainLyrics = source.downloadedPlainLyrics
        value.archiveCredit = source.archiveCredit
        value.vionLyricsEdited = source.vionLyricsEdited
        value.vionImported = source.vionImported
        value.vionSignerFingerprint = source.vionSignerFingerprint
        value.vionTheme = source.vionTheme
        return value
    }

    private var progressEntry: ProgressEntry {
        SessionProgress.entry(best:best,completions:completions,modeBests:modeBests,modeCompletions:modeCompletions,
                              lastPlayed:lastPlayed,deviceClears:deviceClears)
    }
    mutating func mergeStatistics(_ source: SavedTrack) {
        var entry = progressEntry
        entry.merge(source.progressEntry)
        best = entry.best
        completions = entry.completions
        modeBests = entry.records
        modeCompletions = entry.clears
        lastPlayed = entry.lastPlayed
        deviceClears = entry.deviceClears
    }
}

/// Move validated resources into place in one pass. Keep the displaced files until
/// the main-thread revision check and library commit have both succeeded.
final class CloudRestoreTransaction {
    private let disk = FileManager.default
    private var changes: [(target:URL,previous:URL?)] = []
    private var seen = Set<URL>()
    private let rollbackDirectory: URL
    init() throws {
        rollbackDirectory = disk.temporaryDirectory.appendingPathComponent("prior-" + UUID().uuidString)
        try disk.createDirectory(at:rollbackDirectory,withIntermediateDirectories:false)
    }
    func install(_ stage: StagedSpectrum, plan: inout CloudRestorePlan, folder: URL, checkLocalAudio: Bool = true) throws {
        let indices = Dictionary(uniqueKeysWithValues:plan.state.tracks.indices.map { (plan.state.tracks[$0].id,$0) })
        for item in stage.manifest.resources {
            try Task.checkCancellation()
            guard let id = plan.mapping[item.track], let index = indices[id],
                  plan.folders.contains(item.kind == .audio ? .audio : .art) else { continue }
            let song = plan.state.tracks[index]
            let target = try item.target(song,in:folder)
            guard seen.insert(target).inserted else { continue }
            let source = stage.url(item)
            if item.kind == .audio {
                let audio = try AVAudioPlayer(contentsOf:source)
                guard audio.duration.isFinite, audio.duration > 0, abs(audio.duration - song.duration) < 1 else { throw CloudError.corrupt }
                plan.state.tracks[index].unavailable = false
            }
            let original = disk.fileExists(atPath:target.path)
            if original && !plan.replace {
                if item.kind != .audio || (try? CloudHash.digest(target)) == song.fingerprint { continue }
                throw CloudError.conflict
            }
            let old = original ? rollbackDirectory.appendingPathComponent(UUID().uuidString) : nil
            if let old { try disk.moveItem(at:target,to:old) }
            changes.append((target,old))
            try disk.moveItem(at:source,to:target)
            if item.kind != .audio { CoverCache.shared.invalidate(target) }
        }
        guard checkLocalAudio else { return }
        for index in plan.state.tracks.indices {
            let item = plan.state.tracks[index]
            guard item.cloud == nil else { continue }
            let url = folder.appendingPathComponent(item.filename)
            let exists = disk.fileExists(atPath:url.path)
            plan.state.tracks[index].unavailable = !exists
            if exists && plan.replace && !seen.contains(url) {
                guard try CloudHash.digest(url) == item.fingerprint else { throw CloudError.conflict }
            }
        }
    }

    func rollback() throws {
        for change in changes.reversed() {
            if disk.fileExists(atPath:change.target.path) { try disk.removeItem(at:change.target) }
            if let old = change.previous { try disk.moveItem(at:old,to:change.target) }
            CoverCache.shared.invalidate(change.target)
        }
        finish()
    }
    func finish() {
        changes.removeAll()
        try? disk.removeItem(at:rollbackDirectory)
    }
}
