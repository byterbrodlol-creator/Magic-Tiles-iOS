import Foundation

// Only structured TDLib audio and explicit callback choices are accepted.
// Text from a bot is not interpreted as a file, URL, command, or executable code.
struct TelegramMusicTrack: Identifiable, Equatable {
    let chatID: Int64
    let messageID: Int64
    let fileID: Int32
    let title: String
    let artist: String
    let duration: Int
    let size: Int64
    var fileExtension: String? = nil
    var remoteUniqueID: String? = nil
    var coverFileID: Int32? = nil

    func isSameRecording(as fresh: Self) -> Bool {
        guard chatID == fresh.chatID, messageID == fresh.messageID else { return false }
        if let stable = remoteUniqueID, let other = fresh.remoteUniqueID {
            return stable == other
        }
        return fileID == fresh.fileID
    }
    var id: String { "\(chatID):\(messageID):\(fileID)" }
}

struct TelegramMusicChoice: Identifiable, Equatable {
    let chatID: Int64
    let messageID: Int64
    let label: String
    let data: String
    var id: String { "\(chatID):\(messageID):\(label):\(data)" }
}

/// Send only a validated collection identity to Telegram. Share links can
/// include tracking parameters or an unrelated fragment.
struct SpotifyCollectionLink: Equatable {
    enum Kind: String { case album, playlist }
    let kind: Kind
    let id: String
    let url: URL

    static func parse(_ raw: String) -> Self? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.utf8.count <= 4096, !value.contains(where: \.isWhitespace),
              let path = value.split(maxSplits: 1, omittingEmptySubsequences: false,
                                     whereSeparator: { $0 == "?" || $0 == "#" }).first else { return nil }
        let parts: [Substring]
        if path.lowercased().hasPrefix("spotify:") {
            parts = path.dropFirst("spotify:".count).split(separator: ":", omittingEmptySubsequences: false)
        } else {
            let host = "open.spotify.com/"
            let web = path.lowercased().hasPrefix("https://") ? path.dropFirst("https://".count) : path
            guard web.lowercased().hasPrefix(host) else { return nil }
            var route = web.dropFirst(host.count)
            if route.last == "/" { route = route.dropLast() }
            var components = route.split(separator: "/", omittingEmptySubsequences: false)
            if components.count == 3, components[0].range(of: #"^intl-[A-Za-z]{2}$"#, options: .regularExpression) != nil {
                components.removeFirst()
            }
            parts = components
        }
        guard parts.count == 2, let kind = Kind(rawValue: String(parts[0])),
              parts[1].utf8.count == 22,
              parts[1].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
              let url = URL(string: "https://open.spotify.com/\(kind.rawValue)/\(parts[1])") else { return nil }
        return Self(kind: kind, id: String(parts[1]), url: url)
    }
}

enum TelegramMusicResults {
    typealias JSON = [String: Any]
    static func int(_ value: Any?) -> Int64? {
        if let n = value as? NSNumber { return n.int64Value }
        if let s = value as? String { return Int64(s) }
        return nil
    }
    static func type(_ json: JSON?) -> String { json?["@type"] as? String ?? "" }
    static func accepts(_ message: JSON, chatID: Int64, senderID: Int64, after baseline: Int64) -> Bool {
        guard int(message["chat_id"]) == chatID,
              let id = int(message["id"]), id > baseline,
              message["is_outgoing"] as? Bool == false,
              let sender = message["sender_id"] as? JSON,
              type(sender) == "messageSenderUser",
              int(sender["user_id"]) == senderID else { return false }
        return true
    }
    static func track(_ message: JSON) -> TelegramMusicTrack? {
        guard let chat = int(message["chat_id"]), let id = int(message["id"]),
              let content = message["content"] as? JSON, type(content) == "messageAudio",
              let audio = content["audio"] as? JSON, let file = audio["audio"] as? JSON,
              let rawID = int(file["id"]), let fileID = Int32(exactly: rawID), fileID > 0 else { return nil }
        let name = (audio["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let filename = audio["file_name"] as? String ?? "Audio"
        return .init(chatID: chat, messageID: id, fileID: fileID,
                     title: String((name.isEmpty ? (filename as NSString).deletingPathExtension : name).prefix(250)),
                     artist: String((audio["performer"] as? String ?? "").prefix(250)),
                     duration: Int(max(0, min(86400, int(audio["duration"]) ?? 0))),
                     size: max(int(file["size"]) ?? 0, int(file["expected_size"]) ?? 0),
                     fileExtension: audioExtension(filename: filename, mime: audio["mime_type"] as? String),
                     remoteUniqueID: ((file["remote"] as? JSON)?["unique_id"] as? String)
                        .flatMap { !$0.isEmpty && $0.utf8.count <= 512 ? $0 : nil },
                     coverFileID: audioCover(message))
    }
    static func completeWaveSize(_ bytes: Int64, exact: Int64?, ceiling: Int64) -> Bool {
        guard bytes > 0, ceiling > 0, bytes <= ceiling else { return false }
        if let exact, exact > 0 { return bytes == exact }
        // Without exact metadata, a prefix precisely at the range boundary is
        // ambiguous. Don't import it as a complete recording.
        return bytes < ceiling
    }

    static func audioExtension(filename: String, mime: String? = nil) -> String? {
        let ext = (filename as NSString).pathExtension.lowercased()
        if ["mp3","m4a","flac","wav","aac","aiff","aif","caf","mp4","ogg","opus"].contains(ext) { return ext }
        switch mime?.lowercased().components(separatedBy: ";").first {
        case "audio/mpeg", "audio/mp3": return "mp3"
        case "audio/mp4", "audio/x-m4a": return "m4a"
        case "audio/flac", "audio/x-flac": return "flac"
        case "audio/wav", "audio/x-wav": return "wav"
        case "audio/aac": return "aac"
        case "audio/ogg": return "ogg"
        case "audio/opus": return "opus"
        default: return nil
        }
    }

    /// TDLib may return a short page even though older messages are available.
    /// Its 0 offset includes the boundary, so stop only if it cannot advance.
    static func nextHistoryCursor(_ page: [JSON], current: Int64, chat: Int64) -> Int64? {
        let oldest = page.compactMap { row -> Int64? in
            guard int(row["chat_id"]) == chat, let id = int(row["id"]), id > 0 else { return nil }
            return id
        }.min()
        guard let oldest, current == 0 || oldest < current else { return nil }
        return oldest
    }

    /// A taste seed prioritizes history; it is not a mandatory filter preventing
    /// discovery of different artists. The full taste ranker runs afterwards.
    static func waveHistoryOrder(_ tracks: [TelegramMusicTrack], terms: [String]) -> [TelegramMusicTrack] {
        let wanted = Set(terms)
        var seen = Set<String>()
        var scored: [(track: TelegramMusicTrack, index: Int, score: Int)] = []
        for (index, track) in tracks.enumerated() {
            guard seen.insert("\(track.chatID):\(track.messageID)").inserted else { continue }
            let name = normalized(track.title + " " + track.artist)
            let tokens = Set(name.split(separator: " ").map(String.init))
            scored.append((track, index, wanted.intersection(tokens).count))
        }
        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.index < rhs.index
        }
        return scored.map { $0.track }
    }

    static func choices(_ message: JSON) -> [TelegramMusicChoice] {
        let all = callbackChoices(message)
        // A long track list can put the free action below the display limit.
        if all.count > 60, let action = albumButton(in: all, getAll: true), !all.prefix(60).contains(action) {
            return Array(all.prefix(59)) + [action]
        }
        return Array(all.prefix(60))
    }

    private static func callbackChoices(_ message: JSON) -> [TelegramMusicChoice] {
        guard let chat = int(message["chat_id"]), let id = int(message["id"]),
              let markup = message["reply_markup"] as? JSON, type(markup) == "replyMarkupInlineKeyboard",
              let rows = markup["rows"] as? [[JSON]] else { return [] }
        var seen = Set<String>()
        return rows.flatMap { $0 }.compactMap { button -> TelegramMusicChoice? in
            guard let kind = button["type"] as? JSON, type(kind) == "inlineKeyboardButtonTypeCallback",
                  let data = kind["data"] as? String, !data.isEmpty, data.utf8.count <= 256,
                  Data(base64Encoded: data) != nil,
                  let label = button["text"] as? String, !label.isEmpty,
                  !normalized(label).split(separator: " ").contains("zip") else { return nil }
            let value = TelegramMusicChoice(chatID: chat, messageID: id, label: String(label.prefix(200)), data: data)
            return seen.insert(value.id).inserted ? value : nil
        }
    }
    static func text(_ message: JSON) -> String? {
        guard let content = message["content"] as? JSON, type(content) == "messageText",
              let formatted = content["text"] as? JSON, let text = formatted["text"] as? String else { return nil }
        return String(text.prefix(600))
    }
}

struct TelegramMusicGate: Equatable {
    let url: String
    let label: String
    let confirmation: TelegramMusicChoice?
}

enum TelegramChannelLink: Equatable {
    case publicName(String)
    case invite(String)
    static func parse(_ raw: String) -> Self? {
        guard let u = URLComponents(string: raw), u.scheme == "https",
              u.host?.lowercased() == "t.me", u.user == nil, u.password == nil,
              u.port == nil, u.query == nil, u.fragment == nil else { return nil }
        let parts = u.path.split(separator: "/").map(String.init)
        if parts.count == 1, let name = parts.first {
            if name.hasPrefix("+"), name.dropFirst().range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil {
                return .invite(raw)
            }
            if name.range(of: "^[A-Za-z0-9_]{5,32}$", options: .regularExpression) != nil {
                return .publicName(name)
            }
        }
        if parts.count == 2, parts[0] == "joinchat",
           parts[1].range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil { return .invite(raw) }
        return nil
    }
}

extension TelegramMusicResults {
    static func gate(_ message: JSON) -> TelegramMusicGate? {
        guard let markup = message["reply_markup"] as? JSON,
              type(markup) == "replyMarkupInlineKeyboard",
              let rows = markup["rows"] as? [[JSON]] else { return nil }
        for button in rows.flatMap({ $0 }) {
            guard let label = button["text"] as? String,
                  label.lowercased().contains("join updates channel"),
                  let kind = button["type"] as? JSON, type(kind) == "inlineKeyboardButtonTypeUrl",
                  let url = kind["url"] as? String, TelegramChannelLink.parse(url) != nil else { continue }
            let check = choices(message).first { $0.label.contains("✅") || $0.label.contains("✔") || $0.label.lowercased() == "check" }
            return TelegramMusicGate(url: url, label: label, confirmation: check)
        }
        return nil
    }
    static func requiresSubscription(_ message: JSON) -> Bool {
        let value = text(message)?.lowercased() ?? ""
        let denied = ["only channel subscribers", "only subscribers", "not subscribed", "subscribe first", "subscription required", "must subscribe", "must join", "join the channel to", "please subscribe", "please join", "subscribe to use", "join updates channel to"].contains { value.contains($0) }
        if denied { return true }
        // A welcome with an explicit search invitation can include an optional updates link.
        if searchInvitation(value) { return false }
        return gate(message) != nil || value.contains("join updates channel")
    }
    static func searchInvitation(_ value: String) -> Bool {
        ["send me a song", "send me a track", "send a song", "send a track", "send me an artist", "send me a title", "send a title", "search for a song", "search for music", "find a song", "find music"].contains { value.contains($0) }
    }
    static func mutedSettings(_ previous: JSON) -> JSON {
        var settings = previous
        settings["@type"] = "chatNotificationSettings"
        settings["use_default_mute_for"] = false
        settings["mute_for"] = Int32.max
        return settings
    }
    static func isMember(_ member: JSON) -> Bool {
        guard let status = member["status"] as? JSON else { return false }
        switch type(status) {
        case "chatMemberStatusMember", "chatMemberStatusAdministrator": return true
        case "chatMemberStatusCreator", "chatMemberStatusRestricted": return status["is_member"] as? Bool == true
        default: return false
        }
    }
}

enum TelegramConnectionProgress {
    static func login(codeRequested: Bool, codeCount: Int, codeLength: Int, passwordRequested: Bool,
                      passwordCount: Int, authorized: Bool) -> Double {
        if authorized { return 1 }
        if passwordRequested { return 0.72 + 0.22 * min(1, Double(max(0, passwordCount)) / 8) }
        if codeRequested { return 0.22 + 0.42 * min(1, Double(max(0, codeCount)) / Double(max(1, codeLength))) }
        return 0
    }
    static func overall(login: Double, joined: Bool, verified: Bool) -> Double {
        (min(1, max(0, login)) + (joined || verified ? 1 : 0) + (verified ? 1 : 0)) / 3
    }
}

extension TelegramMusicResults {
    static func providerReady(_ message:JSON) -> Bool {
        guard !requiresSubscription(message) else { return false }
        if track(message) != nil { return true }
        let value = text(message)?.lowercased() ?? ""
        if ["error","maintenance","unavailable","not subscribed","subscribe first","only subscribers","join the channel"].contains(where:{value.contains($0)}) { return false }
        return searchInvitation(value) || (!choices(message).isEmpty && gate(message) == nil)
    }
}

enum TelegramLoginInput {
    static func validCredentials(id: String, hash: String) -> Bool {
        guard let number = Int32(id), number > 0, number != 17349 else { return false }
        return hash.range(of: "^[0-9a-fA-F]{32}$", options: .regularExpression) != nil
    }
    static func phone(_ value: String) -> String? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("+") else { return nil }
        var digits = ""
        for character in text.dropFirst() {
            if character.isASCII, character.isNumber { digits.append(character) }
            else if !" ()-".contains(character) { return nil }
        }
        guard (7...15).contains(digits.count), digits.first != "0" else { return nil }
        return "+" + digits
    }
}

extension TelegramLoginInput {
    static func errorIdentifier(_ value: String?) -> String? {
        guard let value else { return nil }
        let allowed: Set<String> = ["API_ID_INVALID", "API_ID_PUBLISHED_FLOOD", "PHONE_NUMBER_INVALID", "PHONE_NUMBER_BANNED", "PHONE_NUMBER_FLOOD", "PHONE_CODE_INVALID", "PHONE_CODE_EXPIRED", "PASSWORD_HASH_INVALID", "UPDATE_APP_TO_LOGIN", "AUTH_RESTART", "SEND_CODE_UNAVAILABLE"]
        return allowed.contains(value) ? value : nil
    }
}

struct TelegramInlineMusicItem: Identifiable, Equatable {
    let queryID: Int64
    let resultID: String
    let title: String
    let detail: String
    var audioPerformer: String? = nil
    var audioDuration: Double? = nil
    var coverFileID: Int32? = nil
    var id: String { "\(queryID):\(resultID)" }
}

extension TelegramMusicResults {
    struct AlbumSelection: Equatable {
        let title: String
        let artist: String
        let count: Int?
        let date: String?
    }

    private static func countField(_ text: String) -> String? {
        ["Total tracks", "Tracks amount", "Tracks", "Track count"]
            .compactMap { metadataValue(text, key: $0) }.first
    }

    static func inlineAlbum(_ item: TelegramInlineMusicItem) -> AlbumSelection? {
        guard item.audioDuration == nil, item.audioPerformer == nil else { return nil }
        let detail = item.detail.trimmingCharacters(in: .whitespacesAndNewlines)
        let count = countField(detail).flatMap { Int($0.prefix(while: { $0.isNumber })) }
        // DeezLoad's compact article is "Title (Album)" with only the artist
        // in the description, unlike the metadata block on a song.
        let name = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = name.range(of: #"(?i)\s+\((album|альбом)\)$"#, options: .regularExpression)
        let compact = suffix != nil && metadataValue(detail, key: "Album") == nil
        let plainArtist = compact && !detail.contains(":") && !detail.contains(where: \.isNewline) ? detail : nil
        // A song's "Album: ..." credit alone is not an album result.
        let labels = detail.components(separatedBy: .newlines).map(normalized)
        let marked = labels.contains("album") || labels.contains("type album")
            || labels.contains("альбом") || labels.contains("тип альбом")
            || item.title.lowercased().hasPrefix("[album]")
            || item.title.lowercased().hasPrefix("album:")
            || item.title.hasPrefix("💿") || item.title.hasPrefix("📀")

        guard count != nil || marked || compact, metadataValue(detail, key: "Track") == nil,
              let artist = metadataValue(detail, key: "Artist") ?? metadataValue(detail, key: "Artists") ?? plainArtist,
              !normalized(artist).isEmpty else { return nil }
        let rawTitle = suffix.map { String(name[..<$0.lowerBound]) } ?? name
        let title = metadataValue(detail, key: "Album") ?? metadataValue(rawTitle, key: "Album")
            ?? rawTitle.replacingOccurrences(of: #"(?i)^\[album\]\s*"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "💿📀 ").union(.whitespacesAndNewlines))
        guard !normalized(title).isEmpty else { return nil }
        return AlbumSelection(title: title, artist: artist, count: count, date: metadataValue(detail, key: "Date"))
    }

    static func inlineItems(_ response: JSON) -> [TelegramInlineMusicItem] {
        guard type(response) == "inlineQueryResults",
              let queryID = int(response["inline_query_id"]), queryID != 0,
              let results = response["results"] as? [JSON] else { return [] }
        var seen = Set<String>()
        return results.prefix(100).compactMap { item in
            guard let id = item["id"] as? String, !id.isEmpty,
                  id.utf8.count <= 512, seen.insert(id).inserted else { return nil }
            let title: String
            let detail: String
            var performer: String?
            var duration: Double?
            var cover: Int32?
            switch type(item) {
            case "inlineQueryResultArticle":
                title = item["title"] as? String ?? ""
                detail = item["description"] as? String ?? ""
                cover = thumbnailFile(item["thumbnail"] as? JSON, permitsUnknownSize:true)
            case "inlineQueryResultAudio":
                guard let audio = item["audio"] as? JSON else { return nil }
                title = audio["title"] as? String ?? ""
                detail = audio["performer"] as? String ?? ""
                performer = detail
                cover = thumbnailFile(audio["album_cover_thumbnail"] as? JSON, permitsUnknownSize:true)
                if let seconds = int(audio["duration"]), seconds > 0 { duration = Double(seconds) }
            default: return nil
            }
            guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return TelegramInlineMusicItem(queryID:queryID,resultID:id,title:String(title.prefix(250)),detail:String(detail.prefix(600)),
                                           audioPerformer: performer, audioDuration: duration, coverFileID: cover)
        }
    }
}

extension TelegramMusicResults {
    static func normalized(_ value: String) -> String {
        value.folding(options:[.caseInsensitive,.diacriticInsensitive],locale:Locale(identifier:"en_US_POSIX"))
            .components(separatedBy:CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator:" ")
    }
    static func metadataValue(_ text: String, key: String) -> String? {
        for line in text.split(whereSeparator:\.isNewline) {
            guard let colon = line.firstIndex(of:":") else { continue }
            if normalized(String(line[..<colon])) == normalized(key) {
                let value = line[line.index(after:colon)...].trimmingCharacters(in:.whitespacesAndNewlines)
                if !value.isEmpty { return value }
            }
        }
        return nil
    }
    static func matches(_ track: TelegramMusicTrack, selection: TelegramInlineMusicItem) -> Bool {
        guard normalized(track.title) == normalized(selection.title) else { return false }
        let artist = metadataValue(selection.detail,key:"Artist")
        guard let artist, !track.artist.isEmpty else { return true }
        return normalized(artist) == normalized(track.artist)
    }
    static func photoCover(_ message: JSON, selection: TelegramInlineMusicItem) -> Int32? {
        guard let content = message["content"] as? JSON, type(content) == "messagePhoto",
              let caption = (content["caption"] as? JSON)?["text"] as? String,
              let title = metadataValue(caption,key:"Track"),
              normalized(title) == normalized(selection.title),
              let photo = content["photo"] as? JSON, let sizes = photo["sizes"] as? [JSON] else { return nil }
        if let artist = metadataValue(selection.detail,key:"Artist") {
            guard let actual = metadataValue(caption,key:"Artist"), normalized(actual) == normalized(artist) else { return nil }
        }
        return sizes.reversed().compactMap { size -> Int32? in
            guard let file = size["photo"] as? JSON, let raw = int(file["id"]),
                  let id = Int32(exactly:raw), id > 0 else { return nil }
            let bytes = max(int(file["size"]) ?? 0,int(file["expected_size"]) ?? 0)
            return bytes > 0 && bytes <= 4 * 1024 * 1024 ? id : nil
        }.first
    }
    static func wavePhotoCover(_ message: JSON, track: TelegramMusicTrack, botID: Int64) -> Int32? {
        guard accepts(message, chatID: track.chatID, senderID: botID, after: track.messageID),
              let reply = message["reply_to"] as? JSON,
              type(reply) == "messageReplyToMessage",
              int(reply["message_id"]) == track.messageID,
              !(reply["origin"] is JSON),
              [0, track.chatID].contains(int(reply["chat_id"]) ?? 0),
              !normalized(track.artist).isEmpty,
              let content = message["content"] as? JSON,
              let caption = (content["caption"] as? JSON)?["text"] as? String,
              let artist = metadataValue(caption, key: "Artist"),
              normalized(artist) == normalized(track.artist) else { return nil }
        // The caption must match both artist and title; a nearby bot image
        // or album search result isn't necessarily this track's cover.
        let selection = TelegramInlineMusicItem(queryID: 0, resultID: "", title: track.title, detail: "")
        return photoCover(message, selection: selection)
    }

    static func audioCover(_ message: JSON) -> Int32? {
        guard let content = message["content"] as? JSON, type(content) == "messageAudio",
              let audio = content["audio"] as? JSON else { return nil }
        return thumbnailFile(audio["album_cover_thumbnail"] as? JSON)
    }

    static func thumbnailFile(_ thumbnail: JSON?, permitsUnknownSize: Bool = false) -> Int32? {
        guard let file = thumbnail?["file"] as? JSON, let raw = int(file["id"]),
              let id = Int32(exactly:raw), id > 0 else { return nil }
        let bytes = max(int(file["size"]) ?? 0,int(file["expected_size"]) ?? 0)
        return (bytes > 0 || permitsUnknownSize && bytes == 0) && bytes < 4 * 1024 * 1024 ? id : nil
    }
}

extension TelegramMusicResults {
    // An edited outgoing inline result is identified by its exact sent message ID,
    // not by its title, sender name, or position in the chat.
    static func selectedOutgoingTrack(_ message: JSON, chatID: Int64, messageID: Int64) -> TelegramMusicTrack? {
        guard int(message["chat_id"]) == chatID, int(message["id"]) == messageID,
              message["is_outgoing"] as? Bool == true,
              !(message["sending_state"] is JSON) else { return nil }
        return track(message)
    }
}

struct WaveTelegramSuggestion: Sendable, Equatable {
    let artist: String
    let title: String
    let duration: Double?
}

extension TelegramMusicResults {
    static func waveSuggestion(_ item: TelegramInlineMusicItem) -> WaveTelegramSuggestion? {
        // Articles may be menus, prompts or recommendations for albums.
        // Require an explicit artist unless TDLib returned typed audio metadata.
        guard inlineAlbum(item) == nil, let artist = metadataValue(item.detail, key: "Artist") ?? item.audioPerformer,
              !normalized(artist).isEmpty, !normalized(item.title).isEmpty else { return nil }
        return .init(artist: String(artist.prefix(120)), title: String(item.title.prefix(160)),
                     duration: item.audioDuration)
    }

    static func waveQuery(_ value: String) -> String? {
        let safe = value.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        let query = String(String.UnicodeScalarView(safe)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized(query).isEmpty, query.utf8.count <= 400 else { return nil }
        return query
    }

    /// Rank exact replies before sending anything. Keep server order for equal evidence.
    static func bestWaveItem(_ rows: [TelegramInlineMusicItem], target: WaveTelegramSuggestion) -> TelegramInlineMusicItem? {
        let artist = normalized(target.artist), title = normalized(target.title)
        guard !artist.isEmpty, !title.isEmpty else { return nil }
        var best: TelegramInlineMusicItem?
        var distance = Double.infinity
        for row in rows {
            guard let candidate = waveSuggestion(row), normalized(candidate.artist) == artist,
                  normalized(candidate.title) == title else { continue }
            let delta: Double
            if let seconds = candidate.duration {
                guard (30...480).contains(seconds) else { continue }
                delta = target.duration.map { abs(seconds - $0) } ?? 0
                guard delta <= 12 else { continue }
            } else {
                delta = 13
            }
            if delta < distance { distance = delta; best = row }
        }
        return best
    }

    /// One explicitly selected album track may have several exact audio
    /// representations. Prefer matching release and the closest known duration.
    static func bestArtistImportItem(_ rows: [TelegramInlineMusicItem], target: WaveTelegramSuggestion,
                                     album: String?) -> TelegramInlineMusicItem? {
        let title = normalized(target.title), artist = normalized(target.artist)
        let album = album.map(normalized).flatMap { $0.isEmpty ? nil : $0 }
        guard !title.isEmpty, !artist.isEmpty else { return nil }
        var best: TelegramInlineMusicItem?
        var bestScore = -Double.infinity
        for row in rows {
            guard let metadata = waveSuggestion(row), normalized(metadata.title) == title,
                  normalized(metadata.artist) == artist else { continue }
            let distance: Double
            if let expected = target.duration, expected.isFinite, expected > 0,
               let actual = metadata.duration, actual.isFinite, actual > 0 {
                distance = abs(actual - expected)
                if distance > 12 { continue }
            } else { distance = 13 }
            let sharedAlbum = album != nil && album == metadataValue(row.detail, key: "Album").map(normalized)
            let score = (sharedAlbum ? 26.0 : 0) - distance
            if score > bestScore { best = row; bestScore = score }
        }
        return best
    }

    static func matchesWave(_ track: TelegramMusicTrack, _ target: WaveTelegramSuggestion) -> Bool {
        guard normalized(track.title) == normalized(target.title),
              normalized(track.artist) == normalized(target.artist), !normalized(track.title).isEmpty,
              !normalized(track.artist).isEmpty,
              track.duration == 0 || (30...600).contains(track.duration) else { return false }
        if let duration = target.duration, duration > 0, track.duration > 0 {
            return abs(Double(track.duration) - duration) <= 12
        }
        return true
    }

    static func waveReply(_ message: JSON, chatID: Int64, botID: Int64, sentID: Int64,
                          permitUnthreaded: Bool, target: WaveTelegramSuggestion) -> TelegramMusicTrack? {
        if let track = selectedOutgoingTrack(message, chatID: chatID, messageID: sentID),
           int(message["via_bot_user_id"]) == botID, matchesWave(track, target) { return track }
        guard accepts(message, chatID: chatID, senderID: botID, after: sentID) else { return nil }
        if let reply = message["reply_to"] as? JSON {
            // TDLib can provide an unknown reply chat (0). In that case
            // require the exact sent ID and no indication of external origin.
            let replyChat = int(reply["chat_id"]) ?? 0
            guard type(reply) == "messageReplyToMessage", int(reply["message_id"]) == sentID,
                  replyChat == chatID || (replyChat == 0 && !(reply["origin"] is JSON)) else { return nil }
        } else if !permitUnthreaded { return nil }
        guard let audio = track(message), matchesWave(audio, target) else { return nil }
        return audio
    }
}

extension TelegramMusicResults {
    struct AlbumTrack {
        let title: String
        let artist: String
        let duration: Double?
    }

    struct CollectionCard: Equatable {
        let kind: SpotifyCollectionLink.Kind
        let title: String
        let artist: String?
        let count: Int
        let coverFileID: Int32?
    }

    private static func collectionCard(_ message: JSON, kind: SpotifyCollectionLink.Kind,
                                       link: SpotifyCollectionLink? = nil) -> CollectionCard? {
        guard let content = message["content"] as? JSON,
              ["messagePhoto", "messageText"].contains(type(content)),
              let formatted = (content["caption"] ?? content["text"]) as? JSON,
              let body = formatted["text"] as? String, body.utf8.count <= 12_000,
              let field = countField(body), let count = Int(field), count > 0,
              let value = metadataValue(body, key: kind.rawValue),
              metadataValue(body, key: kind == .album ? "Playlist" : "Album") == nil,
              metadataValue(body, key: "Track") == nil else { return nil }
        let artist = metadataValue(body, key: "Artist") ?? metadataValue(body, key: "Artists")
        guard let link else {
            return .init(kind:kind, title:value, artist:artist, count:count, coverFileID:artistAlbumCover(message))
        }
        // A URL in the card or preview must agree with the requested collection.
        let preview = content["link_preview"] as? JSON
        if let url = preview?["url"] as? String, !url.isEmpty,
           SpotifyCollectionLink.parse(url) != link { return nil }
        for entity in formatted["entities"] as? [JSON] ?? [] {
            if let url = (entity["type"] as? JSON)?["url"] as? String,
               let target = SpotifyCollectionLink.parse(url), target != link { return nil }
        }
        let title: String
        if value.contains("://") || value.lowercased().hasPrefix("spotify:") || value.lowercased().hasPrefix("open.spotify.com/") {
            guard SpotifyCollectionLink.parse(value) == link else { return nil }
            // A playlist response often echoes the URL and puts the actual
            // playlist name in Telegram's Spotify preview.
            let name = (preview?["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            title = name.isEmpty ? "Spotify · \(link.id.suffix(6))" : name
        } else {
            title = value
        }
        let media = preview?["type"] as? JSON
        let image = (media?["photo"] ?? media?["thumbnail"]) as? JSON
        let cover = artistAlbumCover(message) ?? collectionPhoto(image)
        return .init(kind: link.kind, title: String(title.prefix(250)), artist: artist,
                     count: count, coverFileID: cover)
    }

    static func collectionCard(_ message: JSON, link: SpotifyCollectionLink) -> CollectionCard? {
        collectionCard(message, kind:link.kind, link:link)
    }

    static func collectionCard(_ message: JSON, album: AlbumSelection) -> CollectionCard? {
        guard let card = collectionCard(message, kind:.album), let artist = card.artist,
              !normalized(artist).isEmpty, !normalized(card.title).isEmpty,
              normalized(card.title) == normalized(album.title), normalized(artist) == normalized(album.artist),
              album.count == nil || album.count == card.count else { return nil }
        return card
    }

    static func exactAlbumCard(_ message: JSON, title: String, artist: String, total: Int) -> Bool {
        collectionCard(message, album:.init(title:title, artist:artist, count:total, date:nil)) != nil
    }

    static func artistAlbumCover(_ message: JSON) -> Int32? {
        guard let content = message["content"] as? JSON, type(content) == "messagePhoto" else { return nil }
        return collectionPhoto(content["photo"] as? JSON)
    }

    private static func collectionPhoto(_ photo: JSON?) -> Int32? {
        guard let sizes = photo?["sizes"] as? [JSON] else { return nil }
        return sizes.reversed().compactMap { size in
            thumbnailFile(["file": size["photo"] as Any], permitsUnknownSize:true)
        }.first
    }

    static func albumButton(_ message: JSON, getAll: Bool) -> TelegramMusicChoice? {
        albumButton(in: callbackChoices(message), getAll: getAll)
    }

    private static func albumButton(in buttons: [TelegramMusicChoice], getAll: Bool) -> TelegramMusicChoice? {
        let navigation: Set<String> = ["tracks", "track list", "tracklist", "list tracks", "show tracks", "show track list", "list of tracks", "show tracklist"]
        let matching = buttons.filter {
            let undecorated = $0.label.replacingOccurrences(of: #"[\uFE0E\uFE0F]"#, with: "", options: .regularExpression)
            if getAll {
                // Generic normalization also discards paid markers such as 💎.
                return undecorated.range(of: #"(?i)^\s*[⬇↓📥]?\s*get\s+all\s*[⬇↓📥]?\s*$"#, options: .regularExpression) != nil
            }
            return navigation.contains(normalized(undecorated))
        }
        return matching.count == 1 ? matching.first : nil
    }

    static func albumLineage(_ message: JSON, chat: Int64, allowedParents: Set<Int64>) -> Bool {
        guard let reply = message["reply_to"] as? JSON else { return false }
        guard type(reply) == "messageReplyToMessage", !(reply["origin"] is JSON),
              [0, chat].contains(int(reply["chat_id"]) ?? 0),
              let parent = int(reply["message_id"]) else { return false }
        return allowedParents.contains(parent)
    }

    static func albumReplyHasConflictingParent(_ message: JSON, chat: Int64, allowedParents: Set<Int64>) -> Bool {
        return message["reply_to"] is JSON && !albumLineage(message, chat: chat, allowedParents: allowedParents)
    }

    static func albumIdentity(_ title: String, _ artist: String, _ duration: Double, _ expected: AlbumTrack) -> Bool {
        let performer = normalized(artist)
        let track = normalized(title)
        guard !performer.isEmpty, !track.isEmpty,
              performer == normalized(expected.artist),
              expected.duration.map({ $0 <= 0 || duration <= 0 || abs($0 - duration) <= 12 }) != false else { return false }
        if track == normalized(expected.title) { return true }
        // Metadata providers disagree about whether a guest is listed in the
        // title. Don't drop version information such as Live, Remix, or Demo.
        func omitGuest(_ value: String) -> String {
            normalized(value.replacingOccurrences(
                of: #"(?i)\s*[\(\[](?:feat\.?|featuring|ft\.?)\s+[^)\]]+[\)\]]\s*$"#,
                with: "", options:.regularExpression))
        }
        let plain = omitGuest(title)
        guard !plain.isEmpty else { return false }
        // Only one listing may omit the guest; don't merge different guests.
        return (plain == track || omitGuest(expected.title) == normalized(expected.title))
            && plain == omitGuest(expected.title)
    }

    static func albumTrackIndex(_ track: TelegramMusicTrack, _ expected: [AlbumTrack]) -> Int? {
        let matches = expected.indices.filter {
            albumIdentity(track.title, track.artist, Double(track.duration), expected[$0])
        }
        return matches.count == 1 ? matches.first : nil
    }

    static func recognizableAlbumList(_ message: JSON, expected: [AlbumTrack]) -> Bool {
        guard let content = message["content"] as? JSON else { return false }
        let body = ((content["caption"] ?? content["text"]) as? JSON)?["text"] as? String ?? ""
        guard body.utf8.count <= 16_000 else { return false }
        // DeezLoad may put every duration/title on an inline button below the photo.
        let lines = body.components(separatedBy: .newlines) + choices(message).map(\.label)
        let matches = Set(lines.compactMap { line -> Int? in
            let parts = line.split(separator:"|", maxSplits:1)
            guard parts.count == 2 else { return nil }
            let clock = parts[0].trimmingCharacters(in:.whitespaces)
                .split(separator:":").compactMap { Int($0) }
            guard (2...3).contains(clock.count), clock.allSatisfy({ (0..<60).contains($0) }) else { return nil }
            let seconds = clock.reduce(0) { $0 * 60 + $1 }
            let label = normalized(String(parts[1]))
            let matches = expected.indices.filter {
                normalized(expected[$0].artist + " " + expected[$0].title) == label
                    && (expected[$0].duration.map({ abs($0 - Double(seconds)) <= 12 }) ?? true)
            }
            return matches.count == 1 ? matches[0] : nil
        })
        return !matches.isEmpty && matches.count >= min(expected.count, 3)
    }

    static func exactAlbumKeyboard(_ message: JSON, chat: Int64, bot: Int64, request: Int64, card: Int64,
                                   title: String, artist: String, total: Int, expected: [AlbumTrack]) -> TelegramMusicChoice? {
        guard accepts(message, chatID:chat, senderID:bot, after:request),
              let id = int(message["id"]), id >= card,
              !albumReplyHasConflictingParent(message, chat:chat, allowedParents:[request, card]),
              exactAlbumCard(message, title:title, artist:artist, total:total)
                  || albumLineage(message, chat:chat, allowedParents:[card])
                  || recognizableAlbumList(message, expected:expected) else { return nil }
        return albumButton(message, getAll:true)
    }

}
