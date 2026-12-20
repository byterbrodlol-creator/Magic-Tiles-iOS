import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct ArchiveRelease: Identifiable, Sendable {
    let id: String
    let title: String
    let artist: String
    var artwork: URL { InternetArchiveCatalog.base.appendingPathComponent("services/img").appendingPathComponent(id) }
    var page: URL { InternetArchiveCatalog.base.appendingPathComponent("details").appendingPathComponent(id) }
}

struct ArchiveRecording: Identifiable, Sendable {
    let release: ArchiveRelease
    let title: String
    let artist: String
    let album: String
    let filename: String
    let duration: Double?
    let size: Int64?
    let license: URL?
    let canStream: Bool
    let canImport: Bool
    let trackNumber: Int?
    var id: String { "archive:" + release.id + ":" + filename }
    var format: String { URL(fileURLWithPath: filename).pathExtension.lowercased() }
    var media: URL? { InternetArchiveCatalog.fileURL(release: release.id, name: filename) }
}

struct ArchiveSearchPage: Sendable {
    let releases: [ArchiveRelease]
    let next: Int?
}

enum ArchiveError: Error { case invalidResponse, unavailable, tooLarge, invalidMedia }

/// Metadata endpoints are public. An HTTP 200 on metadata does not grant audio or download access.
actor InternetArchiveCatalog {
    private struct Cache<T> { let value: T; let until: Date }
    static let shared = InternetArchiveCatalog()
    static let base = URL(string: "https://archive.org")!
    static let maxBytes: Int64 = 100 * 1024 * 1024
    static let nativeFormats = ["mp3", "flac", "m4a", "aac", "wav", "aiff", "aif", "caf", "mp4"]
    private static let pageSize = 12
    private var pages: [String: Cache<ArchiveSearchPage>] = [:]
    private var items: [String: Cache<[ArchiveRecording]>] = [:]
    private let session: URLSession

    init(session: URLSession = .shared) { self.session = session }

    func search(_ input: String, page: Int = 1) async throws -> ArchiveSearchPage {
        guard let url = Self.searchURL(input, page: page) else { return ArchiveSearchPage(releases: [], next: nil) }
        let key = url.absoluteString
        if let hit = pages[key], hit.until > Date() { return hit.value }
        let result = try Self.parseSearch(await data(url), page: page)
        if pages.count >= 24 { pages.removeAll(keepingCapacity: true) }
        pages[key] = Cache(value: result, until: Date().addingTimeInterval(300))
        return result
    }

    func recordings(in release: ArchiveRelease) async throws -> [ArchiveRecording] {
        guard Self.validID(release.id) else { throw ArchiveError.invalidResponse }
        if let hit = items[release.id], hit.until > Date() { return hit.value }
        let url = Self.base.appendingPathComponent("metadata").appendingPathComponent(release.id)
        let result = try Self.parseRecordings(await data(url), release: release)
        if items.count >= 36 { items.removeAll(keepingCapacity: true) }
        items[release.id] = Cache(value: result, until: Date().addingTimeInterval(600))
        return result
    }

    private func data(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 18)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("MagicTiles-iOS/Archive", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let domain = http.url?.host?.lowercased(), domain == "archive.org" || domain.hasSuffix(".archive.org"),
              http.url?.scheme == "https", data.count <= 8 * 1024 * 1024 else { throw ArchiveError.invalidResponse }
        return data
    }

    static func searchURL(_ raw: String, page: Int) -> URL? {
        guard (1...100).contains(page) else { return nil }
        let tokens = raw.prefix(160).split { !$0.isLetter && !$0.isNumber }.prefix(10)
        guard !tokens.isEmpty else { return nil }
        let fields = tokens.map { token in
            let clause = ["title", "creator", "album", "subject", "description"]
                .map { "\($0):(\"\(token)\")" }.joined(separator: " OR ")
            return "(\(clause))"
        }.joined(separator: " AND ")
        let scope = "(collection:netlabels OR collection:musopen OR collection:etree OR (collection:opensource_audio AND subject:music AND licenseurl:*))"
        let exclusions = "NOT (collection:audio_bookspoetry OR collection:radio OR subject:podcast OR subject:audiobook OR subject:spoken-word OR subject:news)"
        var query = URLComponents(url: base.appendingPathComponent("advancedsearch.php"), resolvingAgainstBaseURL: false)
        query?.queryItems = [
            .init(name: "q", value: "mediatype:audio AND \(scope) AND \(exclusions) AND (\(fields))"),
            .init(name: "fl[]", value: "identifier"), .init(name: "fl[]", value: "title"),
            .init(name: "fl[]", value: "creator"), .init(name: "output", value: "json"),
            .init(name: "rows", value: String(pageSize)), .init(name: "page", value: String(page)),
            .init(name: "sort[]", value: "downloads desc"), .init(name: "sort[]", value: "identifier asc")
        ]
        return query?.url
    }

    static func fileURL(release: String, name: String) -> URL? {
        guard validID(release), !name.isEmpty, name.utf8.count <= 1024 else { return nil }
        let components = name.split(separator: "/", omittingEmptySubsequences: false)
        guard components.allSatisfy({ part in
            !part.isEmpty && part != "." && part != ".." && !part.contains("\\") &&
                part.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
        }) else { return nil }
        return components.reduce(base.appendingPathComponent("download").appendingPathComponent(release)) {
            $0.appendingPathComponent(String($1), isDirectory: false)
        }
    }

    static func validID(_ value: String) -> Bool {
        guard let first = value.utf8.first, (48...57).contains(first) || (65...90).contains(first) || (97...122).contains(first),
              value.utf8.count <= 160 else { return false }
        return value.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0) }
    }

    static func parseSearch(_ data: Data, page: Int) throws -> ArchiveSearchPage {
        let response = try JSONDecoder().decode(SearchResponse.self, from: data).response
        var seen = Set<String>()
        let releases = response.docs.compactMap { doc -> ArchiveRelease? in
            guard validID(doc.identifier), seen.insert(doc.identifier).inserted else { return nil }
            return ArchiveRelease(id: doc.identifier, title: doc.title?.text ?? doc.identifier, artist: doc.creator?.text ?? "")
        }
        let next = page < 100 && !response.docs.isEmpty && page * pageSize < response.numFound ? page + 1 : nil
        return ArchiveSearchPage(releases: releases, next: next)
    }

    static func parseRecordings(_ data: Data, release: ArchiveRelease) throws -> [ArchiveRecording] {
        let payload = try JSONDecoder().decode(MetadataResponse.self, from: data)
        let meta = payload.metadata
        guard meta?.mediatype?.text?.lowercased() == "audio",
              meta?.accessRestricted?.flag != true, meta?.dark?.flag != true, payload.dark?.flag != true else { return [] }
        let subjects = (meta?.subject?.text ?? "").lowercased()
        guard !["audiobook","audio book","podcast","spoken word","spoken-word"].contains(where: subjects.contains) else { return [] }
        let media = (payload.files ?? []).filter { file in
            let ext = URL(fileURLWithPath: file.name).pathExtension.lowercased()
            return nativeFormats.contains(ext) && file.isPrivate?.flag != true &&
                fileURL(release: release.id, name: file.name) != nil
        }
        let byName = Dictionary(media.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let groups = Dictionary(grouping: media, by: { $0.original?.text ?? $0.name })
        return groups.compactMap { key, variants -> ArchiveRecording? in
            guard let selected = variants.sorted(by: filePreference).first else { return nil }
            let original = byName[key]
            let title = original?.title?.text ?? selected.title?.text ?? URL(fileURLWithPath: key).deletingPathExtension().lastPathComponent
            let artist = original?.artist?.text ?? selected.artist?.text ?? meta?.creator?.text ?? release.artist
            let album = original?.album?.text ?? selected.album?.text ?? meta?.album?.text ?? release.title
            let terms = rights(selected.license?.text ?? original?.license?.text ?? meta?.license?.text)
            let size = selected.size?.text.flatMap(Int64.init)
            return ArchiveRecording(release: release, title: title, artist: artist, album: album,
                filename: selected.name, duration: parseDuration(original?.length?.text ?? selected.length?.text),
                size: size, license: terms.url, canStream: terms.listening,
                canImport: terms.importing && (size.map { $0 > 0 && $0 <= maxBytes } ?? true),
                trackNumber: trackNumber(original?.track?.text ?? selected.track?.text))
        }.sorted { lhs, rhs in
            if lhs.trackNumber != rhs.trackNumber { return (lhs.trackNumber ?? Int.max) < (rhs.trackNumber ?? Int.max) }
            return lhs.filename.localizedStandardCompare(rhs.filename) == .orderedAscending
        }
    }

    private static func filePreference(_ a: File, _ b: File) -> Bool {
        func rank(_ f: File) -> Int {
            let ext = URL(fileURLWithPath: f.name).pathExtension.lowercased()
            // Prefer a supported original; derivatives of unsupported originals still form one recording.
            return (f.source?.text == "original" ? 0 : 10) + (nativeFormats.firstIndex(of: ext) ?? 9)
        }
        let lhs = rank(a), rhs = rank(b)
        return lhs == rhs ? a.name < b.name : lhs < rhs
    }

    private static func trackNumber(_ value: String?) -> Int? {
        guard let value, let part = value.split(separator: "/").first, let n = Int(part), n > 0 else { return nil }
        return n
    }

    static func parseDuration(_ value: String?) -> Double? {
        guard let value else { return nil }
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        let numbers = parts.compactMap { Double($0) }
        guard numbers.count == parts.count, numbers.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return nil }
        if numbers.count > 1, numbers.dropFirst().contains(where: { $0 >= 60 }) { return nil }
        let duration = numbers.reduce(0) { $0 * 60 + $1 }
        return duration > 0 && duration < 86_400 ? duration : nil
    }

    /// The release is public and the app can prepare gameplay from imported audio.
    /// Keep unknown and restrictive licenses out of that path. Never infer rights
    /// from a successful stream or a channel/collection label alone.
    static func rights(_ value: String?) -> (url: URL?, listening: Bool, importing: Bool) {
        guard let value, var parts = URLComponents(string: value),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              parts.user == nil, parts.password == nil, parts.port == nil,
              ["creativecommons.org","www.creativecommons.org"].contains(parts.host?.lowercased() ?? "") else { return (nil, false, false) }
        parts.scheme = "https"
        let path = parts.path.lowercased().split(separator: "/")
        if path.count >= 2, path[0] == "publicdomain", ["zero","mark"].contains(path[1]) { return (parts.url, true, true) }
        if path.count >= 3, path[0] == "licenses" {
            let kind = path[1]
            let codes = ["by","by-sa","by-nc","by-nc-sa","by-nd","by-nc-nd"]
            if codes.contains(String(kind)) { return (parts.url, true, kind == "by" || kind == "by-sa") }
        }
        return (nil, false, false)
    }

    private struct SearchResponse: Decodable {
        struct Page: Decodable { let docs: [Document]; let numFound: Int }
        struct Document: Decodable { let identifier: String; let title: Field?; let creator: Field? }
        let response: Page
    }

    private struct MetadataResponse: Decodable {
        struct Item: Decodable {
            let title: Field?; let creator: Field?; let album: Field?; let mediatype: Field?
            let subject: Field?; let license: Field?; let accessRestricted: Field?; let dark: Field?
            enum CodingKeys: String, CodingKey {
                case title, creator, album, mediatype, subject, dark
                case license = "licenseurl", accessRestricted = "access-restricted-item"
            }
        }
        let metadata: Item?
        let files: [File]?
        let dark: Field?
        enum CodingKeys: String, CodingKey { case metadata, files; case dark = "is_dark" }
    }

    private struct File: Decodable {
        let name: String
        let title: Field?; let artist: Field?; let album: Field?
        let source: Field?; let original: Field?; let size: Field?; let length: Field?
        let track: Field?; let isPrivate: Field?; let license: Field?
        enum CodingKeys: String, CodingKey {
            case name, title, artist, album, source, original, size, length, track
            case isPrivate = "private", license = "licenseurl"
        }
    }

    private struct Field: Decodable {
        let text: String?
        var flag: Bool { ["true","1","yes"].contains(text?.lowercased() ?? "") }
        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            let raw: String
            if let s = try? value.decode(String.self) { raw = s }
            else if let list = try? value.decode([String].self) { raw = list.prefix(12).joined(separator: ", ") }
            else if let n = try? value.decode(Int64.self) { raw = String(n) }
            else if let n = try? value.decode(Double.self) { raw = String(n) }
            else if let b = try? value.decode(Bool.self) { raw = String(b) }
            else { raw = "" }
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            text = clean.isEmpty ? nil : String(clean.prefix(1024))
        }
    }
}

/// Keep editions distinct. Punctuation, accents, qualifiers and featured artists
/// are significant. The service receives artist and album only. Verify each
/// song title locally, including on an album cache hit.
struct MotionArtworkQuery: Equatable, Sendable {
    let artist: String
    let album: String
    let title: String

    static func normalized(_ text: String?) -> String {
        (text ?? "").precomposedStringWithCanonicalMapping
            .split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    init?(artist: String, album: String?, title: String) {
        self.artist = Self.normalized(artist)
        self.album = Self.normalized(album)
        self.title = Self.normalized(title)
        guard self.artist != "unknown artist", self.album != "unknown album",
              [self.artist, self.album, self.title].allSatisfy({
                  (1...180).contains($0.count) && $0.rangeOfCharacter(from: .controlCharacters) == nil
              }) else { return nil }
    }
}

struct MotionArtworkRelease: Codable, Sendable {
    let artist: String
    let album: String
    let titles: Set<String>
    let files: [URL]

    func matches(_ query: MotionArtworkQuery) -> Bool {
        artist == query.artist && album == query.album && titles.contains(query.title)
    }
}

extension InternetArchiveCatalog {
    func motionRelease(for query: MotionArtworkQuery) async throws -> MotionArtworkRelease? {
        let page = try await search(query.artist + " " + query.album)
        let matching = page.releases.filter {
            MotionArtworkQuery.normalized($0.artist) == query.artist &&
            MotionArtworkQuery.normalized($0.title) == query.album
        }
        guard matching.count == 1, let release = matching.first else { return nil }
        try Task.checkCancellation()
        let url = Self.base.appendingPathComponent("metadata").appendingPathComponent(release.id)
        return try Self.motionRelease(from: await data(url), release: release)
    }

    static func motionRelease(from data: Data, release: ArchiveRelease) throws -> MotionArtworkRelease? {
        let payload = try JSONDecoder().decode(MetadataResponse.self, from: data)
        let normalize = MotionArtworkQuery.normalized
        guard let meta = payload.metadata, meta.mediatype?.text == "audio",
              meta.accessRestricted?.flag != true, meta.dark?.flag != true, payload.dark?.flag != true,
              let files = payload.files, validID(release.id) else { return nil }
        let artist = normalize(meta.creator?.text ?? release.artist)
        let album = normalize(meta.album?.text ?? meta.title?.text ?? release.title)
        guard !artist.isEmpty, !album.isEmpty, artist == normalize(release.artist),
              album == normalize(release.title) else { return nil }
        let originals = files.filter { $0.source?.text == "original" && $0.isPrivate?.flag != true &&
            normalize($0.artist?.text ?? artist) == artist && normalize($0.album?.text ?? album) == album }
        let titles = Set(originals.compactMap { file -> String? in
            let ext = URL(fileURLWithPath: file.name).pathExtension.lowercased()
            guard nativeFormats.contains(ext), ext != "mp4", fileURL(release: release.id, name: file.name) != nil,
                  let title = file.title?.text else { return nil }
            return normalize(title)
        })
        guard !titles.isEmpty else { return nil }
        // A public URL, an audio import license or a music video alone does
        // not identify a reusable animated cover. Require an explicit cover
        // filename and a public-domain dedication for the artwork.
        let covers = originals.compactMap { file -> URL? in
            let path = URL(fileURLWithPath: file.name)
            let stem = path.deletingPathExtension().lastPathComponent.lowercased()
                .filter { $0.isLetter || $0.isNumber }
            let names = ["cover", "front", "artwork", "albumart", "animatedcover", "animatedartwork", "motioncover"]
            guard ["mp4", "mov", "m4v"].contains(path.pathExtension.lowercased()),
                  names.contains(where: { stem == $0 || stem == $0 + "1x1" || stem == $0 + "3x4" }),
                  let size = file.size?.text.flatMap(Int64.init), size > 0, size <= 24 * 1024 * 1024,
                  let license = rights(file.license?.text ?? meta.license?.text).url,
                  ["publicdomain/zero/1.0", "publicdomain/mark/1.0"].contains(
                    license.path.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))),
                  license.query == nil, license.fragment == nil else { return nil }
            return fileURL(release: release.id, name: file.name)
        }
        guard (1...2).contains(covers.count) else { return nil }
        return MotionArtworkRelease(artist: artist, album: album, titles: titles, files: covers)
    }
}
