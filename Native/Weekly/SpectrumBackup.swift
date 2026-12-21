import Foundation
import CryptoKit
import zlib

/// Strict, interoperable ZIP32 "store" profile. Only two fixed regular entries,
/// in a fixed order. No user-controlled output paths, decompression or symlinks.
enum SpectrumBackup {
    private static let limit = 2 << 30
    private static let manifestName = "metadata.json"

    private struct Manifest: Codable {
        let version: Int
        let schema: Int
        let created: Date
        let database: String
        let size: Int
        let sha256: String
        let crc32: UInt32
    }

    private struct Entry {
        let name: String
        let size: Int
        let crc: UInt32

        var local: Data {
            var bytes = Data()
            bytes.u32(0x04034b50)
            bytes.u16(20) // 2.0
            bytes.u16(0)
            bytes.u16(0)
            bytes.u16(0)
            bytes.u16(0x21) // 1980-01-01. The precise creation time lives in the manifest.
            bytes.u32(crc)
            bytes.u32(UInt32(size))
            bytes.u32(UInt32(size))
            bytes.u16(UInt16(name.utf8.count))
            bytes.u16(0)
            bytes.append(contentsOf: name.utf8)
            return bytes
        }

        func central(offset: Int) -> Data {
            var bytes = Data()
            bytes.u32(0x02014b50)
            bytes.u16(20)
            bytes.append(local[4..<30])
            bytes.append(Data(repeating: 0, count: 10))
            bytes.u32(UInt32(offset))
            bytes.append(contentsOf: name.utf8)
            return bytes
        }
    }

    private struct Envelope {
        let prefix: Data
        let suffix: Data

        init(_ manifest: Manifest, json: Data) {
            let header = Entry(name: manifestName, size: json.count, crc: checksum(json))
            let db = Entry(name: manifest.database, size: manifest.size, crc: manifest.crc32)
            let first = header.local + json
            prefix = first + db.local
            let directory = header.central(offset: 0) + db.central(offset: first.count)
            var end = Data()
            end.u32(0x06054b50)
            end.u32(0)
            end.u16(2)
            end.u16(2)
            end.u32(UInt32(directory.count))
            end.u32(UInt32(prefix.count + db.size))
            end.u16(0)
            suffix = directory + end
        }
    }

    private static func hex(_ bytes: SHA256.Digest) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func digest(_ data: Data) -> String { hex(SHA256.hash(data: data)) }

    private static func checksum(_ data: Data, previous: UInt32 = 0) -> UInt32 {
        data.withUnsafeBytes { bytes in
            UInt32(zlib.crc32(uLong(previous), bytes.bindMemory(to: UInt8.self).baseAddress, uInt(data.count)))
        }
    }

    /// Streaming avoids loading years of history into RAM. Optionally materialize
    /// the exact bytes being checked, never a second read of mutable input.
    private static func transfer(_ input: FileHandle, size: Int, to output: FileHandle?) throws -> (String, UInt32) {
        var remaining = size
        var crc: UInt32 = 0
        var hash = SHA256()
        while remaining > 0 {
            try Task.checkCancellation()
            guard let bytes = try input.read(upToCount: min(1 << 20, remaining)), !bytes.isEmpty
            else { throw SpectrumHistoryError.invalidBackup }
            hash.update(data: bytes)
            crc = checksum(bytes, previous: crc)
            try output?.write(contentsOf: bytes)
            remaining -= bytes.count
        }
        return (hex(hash.finalize()), crc)
    }

    static func write(_ db: URL) throws -> URL {
        let url = db.deletingLastPathComponent().appendingPathComponent("SpectrumStatistics-Backup.zip")
        let input = try FileHandle(forReadingFrom: db)
        defer { try? input.close() }
        let length = try input.seekToEnd()
        guard length > 0, length <= UInt64(limit) else { throw SpectrumHistoryError.tooLarge }
        let size = Int(length)
        try input.seek(toOffset: 0)
        let (sha, crc) = try transfer(input, size: size, to: nil)
        let manifest = Manifest(version: 1, schema: SpectrumDB.version, created: Date(),
                                database: SpectrumStatistics.filename, size: size, sha256: sha, crc32: crc)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let envelope = Envelope(manifest, json: try encoder.encode(manifest))
        guard FileManager.default.createFile(atPath: url.path, contents: nil)
        else { throw SpectrumHistoryError.invalidBackup }
        let output = try FileHandle(forWritingTo: url)
        defer { try? output.close() }
        try output.write(contentsOf: envelope.prefix)
        try input.seek(toOffset: 0)
        guard try transfer(input, size: size, to: output) == (sha, crc) else { throw SpectrumHistoryError.invalidBackup }
        try output.write(contentsOf: envelope.suffix)
        try output.synchronize()
        return url
    }

    static func extract(_ url: URL, into directory: URL) throws -> URL {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let length = try input.seekToEnd()
        guard length <= UInt64(limit + 65536) else { throw SpectrumHistoryError.tooLarge }
        try input.seek(toOffset: 0)
        let headerSize = 30 + manifestName.utf8.count
        guard let header = try input.read(upToCount: headerSize), header.count == headerSize
        else { throw SpectrumHistoryError.invalidBackup }
        let count = header[18..<22].reversed().reduce(0) { ($0 << 8) | Int($1) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard (1...16384).contains(count), let json = try input.read(upToCount: count), json.count == count,
              let manifest = try? decoder.decode(Manifest.self, from: json),
              manifest.version == 1, (1...SpectrumDB.version).contains(manifest.schema),
              manifest.database == SpectrumStatistics.filename, (1...limit).contains(manifest.size)
        else { throw SpectrumHistoryError.invalidBackup }

        let envelope = Envelope(manifest, json: json)
        try input.seek(toOffset: 0)
        guard length == UInt64(envelope.prefix.count + manifest.size + envelope.suffix.count),
              try input.read(upToCount: envelope.prefix.count) == envelope.prefix
        else { throw SpectrumHistoryError.invalidBackup }
        let db = directory.appendingPathComponent(SpectrumStatistics.filename)
        guard FileManager.default.createFile(atPath: db.path, contents: nil)
        else { throw SpectrumHistoryError.invalidBackup }
        let output = try FileHandle(forWritingTo: db)
        defer { try? output.close() }
        guard try transfer(input, size: manifest.size, to: output) == (manifest.sha256, manifest.crc32),
              try input.read(upToCount: envelope.suffix.count) == envelope.suffix
        else { throw SpectrumHistoryError.invalidBackup }
        try output.synchronize()
        let database = try FileHandle(forReadingFrom: db)
        defer { try? database.close() }
        guard let bytes = try database.read(upToCount: 64), bytes.count == 64,
              bytes.prefix(16) == Data("SQLite format 3\0".utf8),
              bytes[60..<64].reduce(0, { ($0 << 8) | Int($1) }) == manifest.schema
        else { throw SpectrumHistoryError.invalidBackup }
        return db
    }
}

private extension Data {
    mutating func u16(_ n: UInt16) { Swift.withUnsafeBytes(of: n.littleEndian) { append(contentsOf: $0) } }
    mutating func u32(_ n: UInt32) { Swift.withUnsafeBytes(of: n.littleEndian) { append(contentsOf: $0) } }
}
