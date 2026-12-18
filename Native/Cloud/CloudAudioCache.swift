import Foundation
import CryptoKit
import AVFoundation
import AudioToolbox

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
    static let qualityKey = "MT.cloud.offlineAAC"
    static let qualities = [64, 96, 128, 160, 192, 256, 320]
    private static let cloudOnlyKey = "MT.cloud.streamOnly.v1"
    private var streamOnly = Set(UserDefaults.standard.stringArray(forKey: CloudAudioCache.cloudOnlyKey) ?? [])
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
            try cleanModeFiles(key,removeOriginal:isCloudOnly(track))
            let names = try disk.contentsOfDirectory(atPath:dir.path)
            for name in names where name.hasSuffix(".assembling") {
                try? disk.removeItem(at:dir.appendingPathComponent(name))
            }
            received[key] = Set(names.filter { $0.hasSuffix(".part") }.compactMap { Int64($0.dropLast(5)) })
        }
        active[key,default:0] += 1
        if isCloudOnly(track) { pendingOriginalCleanup.insert(key) }
        return CloudLease(key,cache:self)
    }
    fileprivate func release(_ key: String) {
        let count = (active[key] ?? 1) - 1
        if count > 0 { active[key] = count; return }
        active[key] = nil
        received[key] = nil
        try? cleanModeFiles(key)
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
    func isCloudOnly(_ track: CloudTrack) -> Bool { streamOnly.contains(track.stableID.uuidString) }

    private func cloudOnly(_ track: CloudTrack, _ enabled: Bool) {
        if enabled { streamOnly.insert(track.stableID.uuidString) }
        else { streamOnly.remove(track.stableID.uuidString) }
        UserDefaults.standard.set(Array(streamOnly), forKey: Self.cloudOnlyKey)
    }

    private func compactName(_ key: String) -> String? {
        guard let name = try? String(contentsOf: marker(key), encoding: .utf8), name.safeLeaf,
              name.hasPrefix("compact-"), name.hasSuffix(".m4a") else { return nil }
        return name
    }

    func compactBytes(_ track: CloudTrack) -> Int64? {
        guard let name = compactName(track.key) else { return nil }
        let url = directory(track.key).appendingPathComponent(name)
        return (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init).flatMap { $0 > 0 ? $0 : nil }
    }

    func compactAudio(_ track: CloudTrack) throws -> CloudLocalAudio? {
        guard !isCloudOnly(track), let name = compactName(track.key), let bytes = compactBytes(track) else { return nil }
        let lease = try acquire(track)
        let url = directory(track.key).appendingPathComponent(name)
        // The derivative never carries the verified original's identity or checksum.
        return CloudLocalAudio(CachedAudio(url:url,digest:"",bytes:bytes),lease:lease)
    }

    func keepCloudOnly(_ track: CloudTrack) throws {
        try Task.checkCancellation()
        if pinned(track) { try disk.removeItem(at:marker(track.key)) }
        cloudOnly(track,true)
        try cleanModeFiles(track.key, removeOriginal: true)
    }

    private func cleanModeFiles(_ key: String, removeOriginal: Bool = false) throws {
        guard active[key] == nil else {
            if removeOriginal { pendingOriginalCleanup.insert(key) }
            return
        }
        let pending = pendingOriginalCleanup.remove(key) != nil
        let remove = removeOriginal || pending
        let folder = directory(key)
        guard disk.fileExists(atPath:folder.path) else { return }
        let kept = compactName(key)
        for file in try disk.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil) {
            let name = file.lastPathComponent
            let original = name.hasPrefix("cloud-" + key + ".") || name == "sha256" ||
                name.hasSuffix(".part") || name.hasSuffix(".assembling")
            if (name.hasPrefix("compact-") && name != kept) || ((remove || kept != nil) && original) {
                try disk.removeItem(at:file)
            }
        }
    }

    func installCompact(_ temp: URL, track: CloudTrack, smallerThan sourceBytes: Int64) throws -> Int64 {
        let size = Int64(try temp.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)
        guard size > 0, size < sourceBytes else { throw CloudOfflineAudio.NotSmaller() }
        try Task.checkCancellation()
        // Check the finalized container, duration and decodability before replacing
        // the marker for a usable original or an earlier compact copy.
        let original = directory(track.key).appendingPathComponent(track.filename)
        try CloudOfflineAudio.validate(temp, matching:original)
        try Task.checkCancellation()
        let name = "compact-" + UUID().uuidString + ".m4a"
        let target = directory(track.key).appendingPathComponent(name)
        try disk.moveItem(at:temp,to:target)
        do {
            try name.write(to:marker(track.key),atomically:true,encoding:.utf8)
        } catch {
            try? disk.removeItem(at:target)
            throw error
        }
        cloudOnly(track,false)
        try? cleanModeFiles(track.key, removeOriginal:true)
        return size
    }

    private var pendingOriginalCleanup = Set<String>()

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
        for key in releasable { try disk.removeItem(at:marker(key)); try cleanModeFiles(key) }
        if !releasable.isEmpty { try trim() }
        return releasable
    }
    func pinned(_ track: CloudTrack) -> Bool { disk.fileExists(atPath:marker(track.key).path) }
    func pin(_ track: CloudTrack, enabled: Bool) throws {
        if enabled {
            guard try verified(track) != nil else { throw CloudError.missing }
            try Data().write(to:marker(track.key),options:.atomic)
            cloudOnly(track,false)
            pendingOriginalCleanup.remove(track.key)
        } else if pinned(track) {
            try disk.removeItem(at:marker(track.key))
            try cleanModeFiles(track.key)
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

enum CloudOfflineAudio {
    struct NotSmaller: Error {}

    static func estimatedBytes(seconds: Double, kbps: Int) -> Int64? {
        guard seconds.isFinite, (0..<1_000_000).contains(seconds), seconds > 0,
              CloudAudioCache.qualities.contains(kbps) else { return nil }
        return Int64((seconds * Double(kbps) * 125 * 1.015).rounded()) + 8_192
    }

    // A materialization can briefly hold both downloaded parts and the original.
    // The encoder also writes a separate derivative before publishing it.
    static func sourceLimit() -> Int64 {
        let home = URL(fileURLWithPath:NSHomeDirectory(),isDirectory:true)
        let reported = try? home.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey])
        let filesystem = try? FileManager.default.attributesOfFileSystem(forPath:home.path)
        let free = reported?.volumeAvailableCapacityForImportantUsage ??
            (filesystem?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
        return min(512 << 20,max(0,free - (64 << 20)) / 3)
    }

    // One bounded PCM buffer at a time; the cloud original remains untouched.
    static func transcode(_ source: CloudLocalAudio, kbps: Int) async throws -> URL {
        guard CloudAudioCache.qualities.contains(kbps) else { throw CloudError.unsupported }
        let worker = Task.detached(priority:.utility) {
            let temp = source.audio.url.deletingLastPathComponent()
                .appendingPathComponent("compact-tmp-" + UUID().uuidString + ".m4a")
            do {
                try encode(source.audio.url, to:temp, kbps:kbps, byteCeiling:source.audio.bytes)
                return temp
            } catch {
                try? FileManager.default.removeItem(at:temp)
                throw error
            }
        }
        return try await withTaskCancellationHandler(operation: { try await worker.value },
                                                     onCancel: { worker.cancel() })
    }

    static func validate(_ url: URL, matching original: URL) throws {
        let input = try AVAudioFile(forReading:original)
        let copy = try AVAudioFile(forReading:url,commonFormat:.pcmFormatFloat32,interleaved:false)
        let format = copy.processingFormat
        let actual = Double(copy.length) / format.sampleRate
        let expected = Double(input.length) / input.processingFormat.sampleRate
        guard copy.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatMPEG4AAC,
              actual.isFinite, expected.isFinite, actual > 0, expected > 0,
              abs(actual - expected) <= max(0.25, 4096 / format.sampleRate),
              let probe = AVAudioPCMBuffer(pcmFormat:format, frameCapacity:4096) else { throw CloudError.corrupt }
        for position in [AVAudioFramePosition(0), max(0, copy.length - 4096)] {
            copy.framePosition = position
            try copy.read(into:probe,frameCount:4096)
            guard probe.frameLength > 0 else { throw CloudError.corrupt }
        }
    }

    private static func encode(_ source: URL, to destination: URL, kbps: Int, byteCeiling: Int64) throws {
        let input = try AVAudioFile(forReading:source,commonFormat:.pcmFormatFloat32,interleaved:false)
        let format = input.processingFormat
        guard (1...2).contains(format.channelCount),
              let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:8_192) else { throw CloudError.unsupported }
        let output = try AVAudioFile(forWriting:destination,settings:[
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVEncoderBitRateKey: kbps * 1_000
        ],commonFormat:.pcmFormatFloat32,interleaved:false)
        let sourceFrames = input.length
        guard sourceFrames > 0 else { throw CloudError.corrupt }
        var blocks = 0
        while input.framePosition < sourceFrames {
            try Task.checkCancellation()
            // Avoid requesting beyond the end or issuing a second read at EOF.
            let frames = AVAudioFrameCount(min(Int64(buffer.frameCapacity),sourceFrames - input.framePosition))
            try input.read(into:buffer,frameCount:frames)
            guard buffer.frameLength > 0 else { throw CloudError.corrupt }
            try output.write(from:buffer)
            blocks += 1
            if blocks % 8 == 0 {
                // A long low-bitrate source could otherwise grow many times its
                // original size before installCompact can reject the derivative.
                let attributes = try FileManager.default.attributesOfItem(atPath:destination.path)
                if let written = attributes[.size] as? NSNumber, written.int64Value >= byteCeiling {
                    throw NotSmaller()
                }
            }
        }
    }
}
