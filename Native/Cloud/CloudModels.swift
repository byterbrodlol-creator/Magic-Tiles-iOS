import Foundation
import CryptoKit

enum CloudKind: String, Codable, CaseIterable, Identifiable {
    case google = "Google Drive", yandex = "Yandex Disk", dropbox = "Dropbox"
    case iCloud = "iCloud Drive", mega = "MEGA", nextcloud = "Nextcloud", dav = "WebDAV / NAS"
    case s3 = "S3 / R2", files = "Files"
    // Decode old slots without exposing the discontinued connector in settings.
    case retiredOneDrive = "OneDrive"
    static let allCases: [Self] = [.google,.yandex,.dropbox,.iCloud,.mega,.nextcloud,.dav,.s3,.files]
    var id: String { rawValue }
    var system: Bool { self == .iCloud || self == .files }
    var oauth: Bool { [.google,.yandex,.dropbox].contains(self) }
    var server: Bool { [.nextcloud,.dav,.s3].contains(self) }
}

struct CloudAccount: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: CloudKind
    var name: String
    var address = ""
    var region = "auto"
    var folders: [CloudFolder] = []
    var enabled = true
    var automatic = true
    var backup = false
    var sync = false
    var root: String {
        switch kind {
        case .google: return "root"
        case .yandex: return "disk:/"
        default: return ""
        }
    }
    func endpoint() throws -> URL {
        guard kind.server, let url = URL(string: address), url.scheme == "https",
              url.host != nil, url.user == nil, url.password == nil, url.query == nil,
              url.fragment == nil, !url.pathComponents.contains("..") else { throw CloudError.address }
        return url
    }
    var hasSafeAddress: Bool {
        if kind.system { return true }
        if kind.server { return (try? endpoint()) != nil }
        if address.isEmpty { return kind.oauth || kind == .retiredOneDrive }
        let components = address.split(separator:"@",omittingEmptySubsequences:false)
        return components.count == 2 && !components.contains(where:\.isEmpty) && address.utf8.count <= 320 &&
            address.rangeOfCharacter(from:.whitespacesAndNewlines.union(.init(charactersIn:"/?#:&=%\\"))) == nil
    }
    func portable() -> Self {
        var copy = self
        if !hasSafeAddress { copy.address = "" }
        copy.enabled = false
        copy.automatic = false
        copy.backup = false
        copy.sync = false
        return copy
    }
}

struct CloudFolder: Identifiable, Codable, Equatable {
    var id = UUID()
    var path: String
    var title: String
}

struct CloudFile: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var revision: String
    var bytes: Int64?
    var sha256: String?
    var directory = false
    var locator: String?
    var path: String { locator ?? id }
    var ext: String { (name as NSString).pathExtension.lowercased() }
    var audio: Bool { !directory && ["mp3","mp4","m4a","aac","flac","alac","wav","aiff","aif","caf","m4b"].contains(ext) }
    var stem: String { (name as NSString).deletingPathExtension }
}

struct CloudTrack: Codable, Equatable {
    var account: UUID
    var folder: UUID
    var file: CloudFile
    var lyrics: CloudFile?
    var artwork: CloudFile?
    var missing = false
    var digest: String?
    var bitrate: Int?
    var identity: String { account.uuidString + "|" + file.id }
    var stableID: UUID {
        let bytes = Array(SHA256.hash(data:Data(identity.utf8)))
        return UUID(uuid:(bytes[0],bytes[1],bytes[2],bytes[3],bytes[4],bytes[5],(bytes[6] & 15) | 128,
                         bytes[7],(bytes[8] & 63) | 128,bytes[9],bytes[10],bytes[11],bytes[12],bytes[13],bytes[14],bytes[15]))
    }
    // A rename can increment the provider's metadata revision without changing any bytes.
    // Use a provider checksum when available, otherwise invalidate on version changes.
    var key: String {
        let version = file.sha256.map { "sha256:" + $0 } ?? "revision:" + file.revision
        return CloudHash.hex(identity + "|" + version + "|" + String(file.bytes ?? -1))
    }
    var filename: String { "cloud-" + key + "." + file.ext }
}

enum CloudTrackResolver {
    // Never use display names, duration or a multipart ETag as audio identity.
    static func identical(_ a: CloudTrack, _ b: CloudTrack) -> Bool {
        guard let hash = a.digest ?? a.file.sha256, hash.count == 64,
              let size = a.file.bytes, size > 0 else { return false }
        return size == b.file.bytes && hash == (b.digest ?? b.file.sha256)
    }
}

enum CloudHash {
    static func hex<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
        let digits = Array("0123456789abcdef".utf8)
        var encoded = [UInt8]()
        encoded.reserveCapacity(bytes.underestimatedCount * 2)
        for byte in bytes {
            encoded.append(digits[Int(byte >> 4)])
            encoded.append(digits[Int(byte & 15)])
        }
        return String(decoding:encoded,as:UTF8.self)
    }
    static func hex(_ text: String) -> String { hex(SHA256.hash(data: Data(text.utf8))) }
    static func digest(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1 << 20), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data: data)
        }
        return hex(hash.finalize())
    }
}

enum CloudError: Error, Equatable {
    case address, configuration, login, permission, missing, corrupt, unsupported, tooLarge, range, http(Int), conflict
    var key: String {
        switch self {
        case .address: return "Cloud URL invalid"
        case .configuration: return "Cloud setup required"
        case .login: return "Cloud sign in"
        case .permission: return "Cloud write required"
        case .missing: return "Cloud unavailable"
        case .corrupt: return "Cloud invalid data"
        case .tooLarge: return "Cloud size limit"
        case .conflict: return "Cloud changed"
        case .http(let code): return code == 401 || code == 403 ? "Cloud sign in" : "Cloud request failed"
        default: return "Cloud request failed"
        }
    }
}

struct CloudPage {
    var items: [CloudFile]
    var cursor: String?
}

enum CloudSource {
    case http(URLRequest)
    // Native File Provider access stays inside NSFileCoordinator.
    case scoped(CloudFolder, String)
    case sdk(@Sendable (Int64, Int) async throws -> Data)
}

protocol CloudMusicProvider: Sendable {
    var account: CloudAccount { get }
    func page(_ path: String, cursor: String?) async throws -> CloudPage
    func source(_ file: CloudFile, refresh: Bool) async throws -> CloudSource
    func upload(_ url: URL, name: String) async throws
}

extension String {
    var cloudEncoded: String {
        addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? ""
    }
    var safeLeaf: Bool {
        !isEmpty && self != "." && self != ".." && !contains("/") && !contains("\\") && !contains("\0")
    }
}
