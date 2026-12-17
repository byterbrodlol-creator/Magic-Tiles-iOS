import Foundation
import CryptoKit

/// Per-record Lamport counters. Only an explicit edit that has seen a deletion
/// can restore that record. Older offline edits always lose, even with faster clocks.
struct CloudStamp: Codable, Equatable, Comparable {
    var counter: Int64
    var date: Date
    var device: UUID
    var digest: String?
    var acknowledgedDelete: Int64?
    var deleted: Bool { digest == nil }
    var epoch: Int64 { deleted ? counter : (acknowledgedDelete ?? 0) }
    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.epoch != rhs.epoch { return lhs.epoch < rhs.epoch }
        if lhs.counter != rhs.counter { return lhs.counter < rhs.counter }
        if lhs.deleted != rhs.deleted { return rhs.deleted }
        if lhs.date != rhs.date { return lhs.date < rhs.date }
        if lhs.device != rhs.device { return lhs.device.uuidString < rhs.device.uuidString }
        return (lhs.digest ?? "") < (rhs.digest ?? "")
    }
}

struct CloudSyncMerge {
    var state: CloudSnapshot
    var remoteSongs = Set<UUID>()
    var changed = false
}

extension SavedTrack {
    /// An edit on an unplayed device can win the metadata conflict. It must
    /// not downgrade a verified recording to its provisional catalogue key.
    @discardableResult
    mutating func inheritVerification(from other: SavedTrack) -> Bool {
        guard let current = cloud, current.digest == nil, let known = other.cloud,
              let digest = known.digest, digest == other.fingerprint,
              current.key == known.key || CloudTrackResolver.identical(current,known) else { return false }
        cloud?.digest = digest
        cloud?.bitrate = known.bitrate ?? current.bitrate
        fingerprint = digest
        if other.duration > 0 { duration = other.duration }
        metadata = metadata ?? other.metadata
        bpm = bpm ?? other.bpm
        return true
    }
}

extension SongPlaylist {
    /// A fingerprint may also identify a second, still available recording.
    /// Keep that reference, otherwise follow the surviving track's new key.
    mutating func relinkFingerprints(_ aliases: [String:String], live: Set<String>, prune: Bool = true) {
        var seen = Set<String>()
        fingerprints = fingerprints.compactMap { old in
            let key = live.contains(old) ? old : (aliases[old] ?? old)
            return (!prune || live.contains(key)) && seen.insert(key).inserted ? key : nil
        }
    }
}

enum CloudSyncManager {
    static let key = "MT.cloud.changes.v1"

    static func trackKey(_ id: UUID) -> String { "track/" + id.uuidString }
    static func playlistKey(_ id: UUID) -> String { "list/" + id.uuidString }

    static func digest<T:Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys,.withoutEscapingSlashes]
        return CloudHash.hex(SHA256.hash(data:try encoder.encode(value)))
    }

    static func stamp(_ snapshot: CloudSnapshot, previous: [String:CloudStamp], device: UUID,
                      now: Date = Date()) throws -> [String:CloudStamp] {
        let copy = snapshot.portable(statistics:false)
        var live = [String:String]()
        for var track in copy.tracks {
            try Task.checkCancellation()
            // Folder permissions and file availability belong to this device.
            track.cloud?.missing = false
            live[trackKey(track.id)] = try digest(track)
        }
        for identity in copy.hidden ?? [] { live["hidden/" + identity] = identity }
        for playlist in copy.playlists { live[playlistKey(playlist.id)] = try digest(playlist) }
        for (key,map) in copy.maps ?? [:] { live["map/" + key] = try digest(map) }
        if let playback = copy.playback, playback.modified != .distantPast { live["playback"] = try digest(playback) }
        if let settings = copy.preferences { live["settings"] = try digest(settings) }
        if let themes = copy.themes { live["themes"] = try digest(themes) }
        var result = previous
        for key in Set(live.keys).union(previous.keys) where previous[key]?.digest != live[key] {
            let count = previous[key]?.counter ?? 0
            guard count >= 0, count < Int64.max - 1 else { throw CloudError.corrupt }
            result[key] = CloudStamp(counter:count + 1,date:now,device:device,digest:live[key],
                                     acknowledgedDelete:previous[key]?.epoch)
        }
        return result
    }

    static func merge(local: CloudSnapshot, remote: CloudSnapshot) throws -> CloudSyncMerge {
        var result = CloudSyncMerge(state:local)
        let left = local.changes ?? [:]
        guard let right = remote.changes else { throw CloudError.corrupt }
        // The container checksums protect bytes. Also verify the ledger agrees
        // with the actual entities, including deletes with no remaining payload.
        guard try stamp(remote,previous:right,device:UUID()) == right else { throw CloudError.corrupt }
        var stamps = left
        var incoming = Set<String>()
        for (key,stamp) in right {
            guard stamp.counter > 0, stamp.counter < 1_000_000_000_000, stamp.digest?.isSHA256 != false,
                  (stamp.acknowledgedDelete ?? 0) >= 0, (stamp.acknowledgedDelete ?? 0) < stamp.counter else { throw CloudError.corrupt }
            if let current = left[key], current >= stamp { continue }
            incoming.insert(key)
            stamps[key] = stamp
        }
        result.changed = !incoming.isEmpty
        result.state.changes = stamps
        var hidden = local.hidden ?? []
        for key in incoming where key.hasPrefix("hidden/") {
            let hash = String(key.dropFirst(7))
            guard hash.isSHA256 else { throw CloudError.corrupt }
            if right[key]?.deleted == true { hidden.remove(hash) }
            else { hidden.insert(hash) }
        }
        let localByID = Dictionary(uniqueKeysWithValues:local.tracks.map { ($0.id,$0) })
        let remoteByID = Dictionary(uniqueKeysWithValues:remote.tracks.map { ($0.id,$0) })
        var tracks = [SavedTrack]()
        tracks.reserveCapacity(local.tracks.count)
        for var item in local.tracks {
            let key = trackKey(item.id)
            if let here = item.cloud, let there = remoteByID[item.id]?.cloud,
               let a = here.digest, let b = there.digest, a != b, here.key == there.key {
                throw CloudError.conflict
            }
            if incoming.contains(key), right[key]?.deleted == true, let cloud = item.cloud {
                hidden.insert(CloudHash.hex(cloud.identity))
            }
            if incoming.contains(key) { continue }
            if let cloud = item.cloud, hidden.contains(CloudHash.hex(cloud.identity)) { continue }
            if let other = remoteByID[item.id], item.inheritVerification(from:other) { result.changed = true }
            tracks.append(item)
        }
        guard result.changed else { return result }
        for var song in remote.tracks where incoming.contains(trackKey(song.id)) {
            let key = trackKey(song.id)
            guard right[key]?.deleted == false else { continue }
            song.resetStatistics()
            if let old = localByID[song.id] {
                if let before = old.cloud, let after = song.cloud, before.identity == after.identity {
                    song.cloud?.missing = before.missing
                    song.inheritVerification(from:old)
                    if before.key == after.key || CloudTrackResolver.identical(before,after) {
                        song.copyStatistics(old)
                    }
                } else {
                    guard old.cloud == nil, song.cloud == nil, old.fingerprint == song.fingerprint else {
                        throw CloudError.conflict
                    }
                    song.filename = old.filename
                    song.copyStatistics(old)
                }
                song.unavailable = old.unavailable
            } else if song.cloud == nil { song.unavailable = true }
            if let cloud = song.cloud, hidden.contains(CloudHash.hex(cloud.identity)) { continue }
            tracks.append(song)
            result.remoteSongs.insert(song.id)
        }
        result.state.tracks = tracks
        result.state.hidden = hidden
        let liveHashes = Set(tracks.map(\.fingerprint))
        var aliases = [String:String]()
        for track in tracks {
            for prior in [localByID[track.id], remoteByID[track.id]] {
                guard let hash = prior?.fingerprint, !liveHashes.contains(hash) else { continue }
                aliases[hash] = min(aliases[hash] ?? track.fingerprint,track.fingerprint)
            }
        }
        var playlists = local.playlists.filter { !incoming.contains(playlistKey($0.id)) }
        playlists += remote.playlists.filter { incoming.contains(playlistKey($0.id)) && right[playlistKey($0.id)]?.deleted == false }
        for i in playlists.indices {
            playlists[i].relinkFingerprints(aliases,live:liveHashes)
        }
        result.state.playlists = playlists
        var maps = local.maps ?? [:]
        for key in incoming where key.hasPrefix("map/") {
            let id = String(key.dropFirst(4))
            maps[id] = right[key]?.deleted == true ? nil : remote.maps?[id]
        }
        result.state.maps = maps.filter { liveHashes.contains($0.value.fingerprint) }
        if incoming.contains("playback") { result.state.playback = remote.playback }
        if var playback = result.state.playback {
            let ids = tracks.map(\.id)
            let live = Set(ids)
            playback.queue.reconcile(ids)
            playback.recent.removeAll { !live.contains($0) }
            result.state.playback = playback
        }
        if incoming.contains("settings") { result.state.preferences = remote.preferences }
        if incoming.contains("themes") { result.state.themes = remote.themes }
        // Never activate a new account, grant write access or overwrite local credentials via sync.
        let ids = Set((local.accounts ?? []).map(\.id))
        result.state.accounts = (local.accounts ?? []) + (remote.accounts ?? []).filter { !ids.contains($0.id) }.map { $0.portable() }
        try result.state.validate()
        return result
    }
}
