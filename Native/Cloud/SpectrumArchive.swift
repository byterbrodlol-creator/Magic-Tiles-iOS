import Foundation
import CryptoKit
import ImageIO

struct SpectrumResource: Codable, Hashable {
    enum Kind: String, Codable { case cover, custom, audio }
    let track: UUID
    let kind: Kind
    let size: Int64
    let hash: String
    var stagingName: String { track.uuidString + "-" + kind.rawValue }
    func target(_ song: SavedTrack, in folder: URL) throws -> URL {
        let leaf: String
        switch kind {
        case .audio:
            guard song.cloud == nil, song.filename.safeLeaf, song.fingerprint == hash else { throw CloudError.corrupt }
            leaf = song.filename
        case .cover: leaf = song.id.uuidString + ".jpg"
        case .custom: leaf = song.id.uuidString + "-custom.jpg"
        }
        return folder.appendingPathComponent(leaf)
    }
}

struct SpectrumManifest: Codable {
    var version = 2
    var created = Date()
    var state: CloudSnapshot
    var resources: [SpectrumResource]
    var syncDevice: UUID?

    mutating func migrate() throws {
        switch version {
        case 1:
            // V1 has the same bounded container, before sync stamps and device history.
            state.hidden = state.hidden ?? []
            state.changes = [:]
            state.playback = state.playback ?? CloudPlaybackState()
            syncDevice = nil
            version = 2
        case 2: break
        default: throw CloudError.unsupported
        }
        try state.validate()
        state.accounts = state.accounts?.map { $0.portable() }
        var keys = Set<String>()
        let tracks = Dictionary(uniqueKeysWithValues:state.tracks.map { ($0.id,$0) })
        for item in resources {
            guard let track = tracks[item.track], keys.insert(item.stagingName).inserted,
                  item.hash.isSHA256, item.size > 0,
                  item.size <= (item.kind == .audio ? SpectrumArchive.maxAudio : SpectrumArchive.maxImage)
                  else { throw CloudError.corrupt }
            if item.kind == .audio && (track.cloud != nil || track.fingerprint != item.hash || syncDevice != nil) {
                throw CloudError.corrupt
            }
        }
    }
}

final class StagedSpectrum: @unchecked Sendable {
    let manifest: SpectrumManifest
    let directory: URL
    init(manifest: SpectrumManifest, directory: URL) {
        self.manifest = manifest
        self.directory = directory
    }
    func url(_ resource: SpectrumResource) -> URL { directory.appendingPathComponent(resource.stagingName) }
    func discard() { try? FileManager.default.removeItem(at:directory) }
}

/// Uncompressed container: fixed magic, UInt64 big-endian JSON length, header SHA-256,
/// versioned JSON, then ordered blobs. No filenames or extraction paths in the resource table.
enum SpectrumArchive {
    static let magic = Data("SPECTRUM".utf8)
    static let maxHeader = 96 << 20
    static let maxAudio: Int64 = 8 << 30
    static let maxImage: Int64 = 12 << 20
    static let maxSize: Int64 = 256 << 30
    static let block = 1 << 20

    private static func transfer(from input: FileHandle, to output: FileHandle, resource: SpectrumResource) throws {
        var remaining = resource.size
        var hash = SHA256()
        while remaining > 0 {
            try Task.checkCancellation()
            guard let data = try input.read(upToCount:min(block,Int(remaining))), !data.isEmpty else { throw CloudError.corrupt }
            try output.write(contentsOf:data)
            hash.update(data:data)
            remaining -= Int64(data.count)
        }
        guard CloudHash.hex(hash.finalize()) == resource.hash else { throw CloudError.corrupt }
    }

    static func create(state: CloudSnapshot, folder: URL, destination: URL,
                       audio: Bool, statistics: Bool, syncDevice: UUID? = nil) throws {
        let disk = FileManager.default
        var manifest = SpectrumManifest(state:state.portable(statistics:statistics),resources:[],syncDevice:syncDevice)
        var locations = [URL]()
        try manifest.state.validate()
        var bytes: Int64 = 0
        for song in manifest.state.tracks {
            try Task.checkCancellation()
            let kinds: [SpectrumResource.Kind] = audio && song.cloud == nil ? [.cover,.custom,.audio] : [.cover,.custom]
            for kind in kinds {
                if kind == .custom && song.customCover != true { continue }
                let item = SpectrumResource(track:song.id,kind:kind,size:0,hash:song.fingerprint)
                let file = try item.target(song,in:folder)
                guard disk.fileExists(atPath:file.path) else { continue }
                let values = try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true,
                      let size = values.fileSize, size > 0,
                      Int64(size) <= (kind == .audio ? maxAudio : maxImage) else { throw CloudError.tooLarge }
                let sha = kind == .audio ? song.fingerprint : try CloudHash.digest(file)
                manifest.resources.append(.init(track:song.id,kind:kind,size:Int64(size),hash:sha))
                locations.append(file)
                bytes += Int64(size)
                guard bytes <= maxSize else { throw CloudError.tooLarge }
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys,.withoutEscapingSlashes]
        let header = try encoder.encode(manifest)
        guard header.count <= maxHeader, bytes + Int64(header.count) + 48 <= maxSize else { throw CloudError.tooLarge }
        let temp = destination.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString)
        guard disk.createFile(atPath:temp.path,contents:nil) else { throw CloudError.missing }
        defer { try? disk.removeItem(at:temp) }
        let output = try FileHandle(forWritingTo:temp)
        do {
            try output.write(contentsOf:magic)
            try output.write(contentsOf:withUnsafeBytes(of:UInt64(header.count).bigEndian) { Data($0) })
            try output.write(contentsOf:Data(SHA256.hash(data:header)))
            try output.write(contentsOf:header)
            for (resource,file) in zip(manifest.resources,locations) {
                let input = try FileHandle(forReadingFrom:file)
                defer { try? input.close() }
                try transfer(from:input,to:output,resource:resource)
            }
            try output.synchronize()
            try output.close()
            try Task.checkCancellation()
            try disk.moveItem(at:temp,to:destination)
        } catch { try? output.close(); throw error }
    }

    static func readManifest(_ file: FileHandle) throws -> SpectrumManifest {
        let length = try file.seekToEnd()
        guard length >= 48, length <= UInt64(maxSize) else { throw CloudError.tooLarge }
        try file.seek(toOffset:0)
        guard try file.read(upToCount:8) == magic, let bytes = try file.read(upToCount:8), bytes.count == 8 else { throw CloudError.corrupt }
        let count = bytes.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        guard count > 0, count <= maxHeader, count <= length - 48,
              let checksum = try file.read(upToCount:32), let header = try file.read(upToCount:Int(count)),
              header.count == count, checksum.elementsEqual(SHA256.hash(data:header)) else { throw CloudError.corrupt }
        var manifest = try JSONDecoder().decode(SpectrumManifest.self,from:header)
        try manifest.migrate()
        var remaining = length - 48 - count
        for item in manifest.resources {
            guard UInt64(item.size) <= remaining else { throw CloudError.corrupt }
            remaining -= UInt64(item.size)
        }
        guard remaining == 0 else { throw CloudError.corrupt }
        return manifest
    }

    static func stage(_ url: URL) throws -> StagedSpectrum {
        let file = try FileHandle(forReadingFrom:url)
        defer { try? file.close() }
        let manifest = try readManifest(file)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("restore-" + UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false)
        let staged = StagedSpectrum(manifest:manifest,directory:directory)
        do {
            for item in manifest.resources {
                try Task.checkCancellation()
                let path = staged.url(item)
                guard FileManager.default.createFile(atPath:path.path,contents:nil) else { throw CloudError.missing }
                let out = try FileHandle(forWritingTo:path)
                do {
                    try transfer(from:file,to:out,resource:item)
                    try out.close()
                } catch { try? out.close(); throw error }
                if item.kind != .audio {
                    guard let image = CGImageSourceCreateWithURL(path as CFURL,nil),
                          let properties = CGImageSourceCopyPropertiesAtIndex(image,0,nil) as? [CFString:Any],
                          let width = properties[kCGImagePropertyPixelWidth] as? Int,
                          let height = properties[kCGImagePropertyPixelHeight] as? Int,
                          (1...8192).contains(width), (1...8192).contains(height),
                          width * height <= 32_000_000 else { throw CloudError.corrupt }
                }
            }
            return staged
        } catch { staged.discard(); throw error }
    }
}
