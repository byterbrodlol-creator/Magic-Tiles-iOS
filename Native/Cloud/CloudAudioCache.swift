import Foundation
import CryptoKit

struct CachedAudio: Equatable {
    let url: URL
    let digest: String
    let bytes: Int64
}

final class CloudLease: @unchecked Sendable {
    private let cache: CloudAudioCache
    let key: String
    fileprivate init(_ key: String, cache: CloudAudioCache) {
        self.cache = cache
        self.key = key
    }
    deinit {
        let key = key, cache = cache
        Task { await cache.release(key) }
    }
}

actor CloudAudioCache {
    static let shared = CloudAudioCache()
    static let chunk: Int64 = 512 * 1024
    static let limitKey = "MT.cloud.cacheMB"
    static let cellularKey = "MT.cloud.cellularPrefetch"
    private let root: URL
    private let disk = FileManager.default
    private var active: [String:Int] = [:]
    private var received: [String:Set<Int64>] = [:]
    private var writesSinceTrim = 0

    init(root: URL? = nil) {
        let base = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first
        self.root = root ?? (base ?? FileManager.default.temporaryDirectory).appendingPathComponent("CloudAudio-v1",isDirectory:true)
    }

    private func directory(_ key: String) -> URL { root.appendingPathComponent(key,isDirectory:true) }
    private func marker(_ key: String) -> URL { directory(key).appendingPathComponent("offline") }
    private func part(_ key: String, _ index: Int64) -> URL { directory(key).appendingPathComponent("\(index).part") }
    nonisolated static func fullURL(_ track: CloudTrack) -> URL? {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first?
            .appendingPathComponent("CloudAudio-v1").appendingPathComponent(track.key).appendingPathComponent(track.filename)
    }
    func acquire(_ track: CloudTrack) throws -> CloudLease {
        guard track.file.audio, track.file.bytes.map({ $0 > 0 }) ?? true else { throw CloudError.corrupt }
        let key = track.key
        let dir = directory(key)
        try disk.createDirectory(at:dir,withIntermediateDirectories:true)
        var location = root
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try location.setResourceValues(flags)
        try disk.setAttributes([.modificationDate:Date()],ofItemAtPath:dir.path)
        if active[key] == nil {
            let names = try disk.contentsOfDirectory(atPath:dir.path)
            for name in names where name.hasSuffix(".assembling") {
                try? disk.removeItem(at:dir.appendingPathComponent(name))
            }
            received[key] = Set(names.filter { $0.hasSuffix(".part") }.compactMap { Int64($0.dropLast(5)) })
        }
        active[key,default:0] += 1
        return CloudLease(key,cache:self)
    }
    fileprivate func release(_ key: String) {
        let count = (active[key] ?? 1) - 1
        if count > 0 { active[key] = count; return }
        active[key] = nil
        received[key] = nil
        if writesSinceTrim > 0 { try? trim() }
    }

    func verified(_ track: CloudTrack) throws -> CachedAudio? {
        let dir = directory(track.key)
        let url = dir.appendingPathComponent(track.filename)
        guard disk.fileExists(atPath:url.path) else { return nil }
        let checksum = dir.appendingPathComponent("sha256")
        let digest = try CloudHash.digest(url)
        let bytes = Int64(try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)
        if bytes > 0, (track.file.bytes ?? bytes) == bytes, (track.file.sha256 ?? digest) == digest,
           (track.digest ?? digest) == digest, (try? String(contentsOf:checksum,encoding:.utf8)) == digest {
            return CachedAudio(url:url,digest:digest,bytes:bytes)
        }
        try disk.removeItem(at:url)
        try? disk.removeItem(at:checksum)
        return nil
    }
    func read(_ track: CloudTrack, index: Int64, total: Int64?) throws -> Data? {
        let key = track.key
        let full = directory(key).appendingPathComponent(track.filename)
        if disk.fileExists(atPath:full.path) {
            let file = try FileHandle(forReadingFrom:full)
            defer { try? file.close() }
            try file.seek(toOffset:UInt64(index * Self.chunk))
            return try file.read(upToCount:Int(Self.chunk))
        }
        guard received[key]?.contains(index) == true else { return nil }
        let url = part(key,index)
        let expected = total.map { min(Self.chunk,$0 - index * Self.chunk) } ?? Self.chunk
        if let stored = try? Data(contentsOf:url), stored.count == expected + 32 {
            let bytes = Data(stored.dropFirst(32))
            if stored.prefix(32).elementsEqual(SHA256.hash(data:bytes)) { return bytes }
        }
        received[key]?.remove(index)
        try? disk.removeItem(at:url)
        return nil
    }

    func store(_ data: Data, index: Int64, total: Int64, track: CloudTrack) throws -> Bool {
        guard index >= 0, total > 0, index <= (total - 1) / Self.chunk,
              data.count == min(Self.chunk,total - index * Self.chunk) else { throw CloudError.range }
        let key = track.key
        if disk.fileExists(atPath:directory(key).appendingPathComponent(track.filename).path) { return true }
        var encoded = Data(SHA256.hash(data:data))
        encoded.append(data)
        try encoded.write(to:part(key,index),options:.atomic)
        received[key,default:[]].insert(index)
        writesSinceTrim += encoded.count
        if writesSinceTrim > 32 << 20 { try trim() }
        return received[key]?.count == Int((total - 1) / Self.chunk + 1)
    }

    func assemble(_ track: CloudTrack, total: Int64) throws -> CachedAudio {
        if let hit = try verified(track) { return hit }
        let dir = directory(track.key)
        let temp = dir.appendingPathComponent(UUID().uuidString + ".assembling")
        guard disk.createFile(atPath:temp.path,contents:nil) else { throw CloudError.missing }
        defer { try? disk.removeItem(at:temp) }
        let output = try FileHandle(forWritingTo:temp)
        do {
            for index in 0...((total - 1) / Self.chunk) {
                try Task.checkCancellation()
                guard let block = try read(track,index:index,total:total) else { throw CloudError.corrupt }
                try output.write(contentsOf:block)
            }
            try output.close()
        } catch { try? output.close(); throw error }
        return try install(temp,track:track)
    }

    func install(_ temp: URL, track: CloudTrack) throws -> CachedAudio {
        defer { try? disk.removeItem(at:temp) }
        let key = track.key
        let dir = directory(key)
        let dest = dir.appendingPathComponent(track.filename)
        let bytes = Int64(try temp.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)
        guard bytes > 0, (track.file.bytes ?? bytes) == bytes else { throw CloudError.conflict }
        let digest = try CloudHash.digest(temp)
        try Task.checkCancellation()
        guard (track.file.sha256 ?? digest) == digest, (track.digest ?? digest) == digest else {
            removeParts(key)
            throw CloudError.corrupt
        }
        if disk.fileExists(atPath:dest.path) {
            guard try CloudHash.digest(dest) == digest else { throw CloudError.conflict }
        } else {
            try digest.write(to:dir.appendingPathComponent("sha256"),atomically:true,encoding:.utf8)
            try disk.moveItem(at:temp,to:dest)
            writesSinceTrim += Int(bytes)
        }
        removeParts(key)
        return CachedAudio(url:dest,digest:digest,bytes:bytes)
    }

    private func removeParts(_ key: String) {
        for index in received[key] ?? [] { try? disk.removeItem(at:part(key,index)) }
        received[key] = []
    }
    func pinnedKeys() -> Set<String> {
        let names = (try? disk.contentsOfDirectory(atPath:root.path)) ?? []
        return Set(names.filter { $0.isSHA256 && disk.fileExists(atPath:marker($0).path) })
    }

    // Work from the whole library, including missing songs and disconnected slots.
    // A pin becomes detached only after deletion or a change to the audio key.
    func detachedPins(in tracks: [SavedTrack]) -> Set<String> {
        var detached = pinnedKeys()
        for track in tracks {
            if detached.isEmpty { break }
            if let ref = track.cloud { detached.remove(ref.key) }
        }
        return detached
    }

    @discardableResult
    func unpinDetached(_ requested: Set<String>, in tracks: [SavedTrack]) throws -> Set<String> {
        // A rescan or restore may have relinked an item while the dialog was open.
        let releasable = requested.intersection(detachedPins(in:tracks))
        for key in releasable { try disk.removeItem(at:marker(key)) }
        if !releasable.isEmpty { try trim() }
        return releasable
    }
    func pinned(_ track: CloudTrack) -> Bool { disk.fileExists(atPath:marker(track.key).path) }
    func pin(_ track: CloudTrack, enabled: Bool) throws {
        if enabled {
            guard try verified(track) != nil else { throw CloudError.missing }
            try Data().write(to:marker(track.key),options:.atomic)
        } else if pinned(track) {
            try disk.removeItem(at:marker(track.key))
            try trim()
        }
    }

    struct Usage: Equatable {
        var temporary: Int64 = 0
        var pinned: Int64 = 0
    }
    private struct Entry {
        let url: URL
        let bytes: Int64
        let date: Date
        let pinned: Bool
    }
    private func entries() throws -> [Entry] {
        guard disk.fileExists(atPath:root.path) else { return [] }
        let folders = try disk.contentsOfDirectory(at:root,includingPropertiesForKeys:[.contentModificationDateKey,.isDirectoryKey])
        return try folders.compactMap { folder -> Entry? in
            let flags = try folder.resourceValues(forKeys:[.contentModificationDateKey,.isDirectoryKey])
            guard flags.isDirectory == true else { return nil }
            let files = try disk.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.fileSizeKey])
            let bytes = try files.reduce(Int64(0)) { sum,url in
                sum + Int64(try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)
            }
            return Entry(url:folder,bytes:bytes,date:flags.contentModificationDate ?? .distantPast,
                         pinned:disk.fileExists(atPath:folder.appendingPathComponent("offline").path))
        }
    }
    func usage() throws -> Usage {
        try entries().reduce(into:Usage()) { sizes,entry in
            if entry.pinned { sizes.pinned += entry.bytes } else { sizes.temporary += entry.bytes }
        }
    }
    func trim(limit: Int64? = nil) throws {
        writesSinceTrim = 0
        let mb = UserDefaults.standard.integer(forKey:Self.limitKey)
        let budget = limit ?? Int64(mb > 0 ? min(mb,1_000_000) : 1024) * 1024 * 1024
        let items = try entries().filter { !$0.pinned }
        var bytes = items.reduce(Int64(0)) { $0 + $1.bytes }
        for item in items.sorted(by:{ $0.date < $1.date }) where bytes > budget || budget == 0 {
            guard active[item.url.lastPathComponent] == nil else { writesSinceTrim = 1; continue }
            try disk.removeItem(at:item.url)
            bytes -= item.bytes
        }
    }
}
