import Foundation
import Combine
import Security
import UIKit
#if canImport(TDLibFramework)
import TDLibFramework
#endif

enum TelegramMusicError: LocalizedError {
    case unavailable, invalidCredentials, notReady, waveRequestDeferred, invalidBot, invalidReply, timeout, protectedAudio, tooLarge, invalidPhone, channelVerification, server(Int, String?)
    var errorDescription: String? {
        switch self {
        case .unavailable: return "Telegram is not included in this build."
        case .invalidCredentials: return "Enter a valid Telegram API ID and hash."
        case .notReady: return "Connect Telegram first."
        case .waveRequestDeferred: return "Automatic requests are temporarily limited."
        case .invalidBot: return "The selected account is not a public Telegram bot."
        case .invalidReply: return "Telegram did not return a usable audio file."
        case .timeout: return "Telegram did not respond in time."
        case .protectedAudio: return "Telegram does not allow saving this message."
        case .tooLarge: return "Audio exceeds the 100 MB download limit."
        case .invalidPhone: return "Telegram invalid international number."
        case .channelVerification: return "Telegram channel verification failed."
        case .server(let code, let identifier): return identifier.map { "Telegram error (\(code)): \($0)" } ?? "Telegram error (\(code))."
        }
    }
}

private struct TelegramCredentials: Codable {
    let apiID: Int32
    let apiHash: String
    let encryptionKey: Data
}

// An independent keychain item; nothing is sent to our game server or written
// to UserDefaults. The database is encrypted by TDLib with a random local key.
private enum TelegramCredentialStore {
    static let service = "com.byterbrod.magictiles.telegram.music"
    static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: "local-session"]
    }
    static func load() -> TelegramCredentials? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(TelegramCredentials.self, from: data)
    }
    static func save(_ value: TelegramCredentials) throws {
        let data = try JSONEncoder().encode(value)
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        var q = query
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let result = SecItemAdd(q as CFDictionary, nil)
        guard result == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(result)) }
    }
    static func remove() { SecItemDelete(query as CFDictionary) }
}

@MainActor final class TelegramMusicSession: ObservableObject {
    static let shared = TelegramMusicSession()
    enum Phase: Equatable { case setup, starting, phone, code, password, ready, unsupported, closing, unavailable }
    #if canImport(TDLibFramework)
    @Published private(set) var phase: Phase = .setup
    #else
    @Published private(set) var phase: Phase = .unavailable
    #endif
    @Published private(set) var tracks: [TelegramMusicTrack] = []
    @Published private(set) var choices: [TelegramMusicChoice] = []
    @Published private(set) var inlineItems: [TelegramInlineMusicItem] = []
    @Published private(set) var selectedInlineItem: TelegramInlineMusicItem?
    @Published private(set) var inlineCover: Data?
    @Published private(set) var note = ""
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    @Published private(set) var downloadProgress: Double?
    @Published private(set) var activeBot = ""
    enum Access: Equatable { case idle, probing, required, joined, verifying, open, failed }
    @Published private(set) var access: Access = .idle
    @Published private(set) var accessGate: TelegramMusicGate?
    @Published private(set) var chatSettingsNotice: String?
    @Published private(set) var channelTitle = ""
    @Published private(set) var channelJoined = false
    @Published private(set) var codeLength = 5
    @Published private(set) var loginPhone = ""
    private var joinedChatID: Int64?
    private var accessProbe = false
    private var gateURL: String?
    static let provider = "DeezLoadApp"
    private typealias JSON = [String: Any]
    private var credentials: TelegramCredentials?
    private var client: Int32?
    private var reader: Task<Void, Never>?
    private var pending: [String: CheckedContinuation<JSON, Error>] = [:]
    private var chatID: Int64?
    private var senderID: Int64?
    private var baseline: Int64 = 0
    private var seen = Set<Int64>()
    private var generation = UUID()
    private var inlineMode = false
    private var awaitingInlineReply = false
    private var pendingInlineMessageID: Int64?
    private var selectedSentMessageID: Int64?
    private var earlyInlineSendUpdates: [Int64: JSON] = [:]
    private var inlineHistory: Task<Void, Never>?
    private var inlineCoverTask: Task<Void, Never>?
    private var coverFileID: Int32?
    @Published private(set) var collectionSource: TelegramCollectionSource?
    @Published private(set) var collectionOffer: TelegramCollectionOffer?
    @Published private(set) var collectionCover: Data?
    private var collectionPreview: Task<Void, Never>?
    private var collectionSends: [Int64: Int64] = [:]
    private var albumMessageLimit: Int {
        150 + min(collectionOffer?.card.count ?? 0, 10_000)
    }
    private var artistAlbumChatID: Int64?
    private(set) var artistAlbumCover: Data?
    private var artistAlbumMessages: [Int64: JSON] = [:]
    private var inlineArtworkRequests = 0
    private var inlineInternetRequests = 0
    private let inlineArtworkCache: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.totalCostLimit = 12 * 1024 * 1024
        cache.countLimit = 40
        return cache
    }()
    private var inlineInternetCache: [String: URL] = [:]
    private var inlineInternetTried = Set<String>()
    private var waiting: Task<Void, Never>?
    private var downloading: Int32?
    private var waveOperation: UUID?
    private var waveInlineChat: Int64?
    private var waveInlineSent: [Int64: JSON] = [:]
    private var waveInlineFailed: Set<Int64> = []
    private var waveLastTitleRequests: [String: ContinuousClock.Instant] = [:]
    private var waveNextQuery: ContinuousClock.Instant?
    private var waveFloodUntil: ContinuousClock.Instant?
    private var waveDownloadFile: Int32?
    private var waveByteLimit: Int64?
    private var waveFileUpdate: ((Int64, Int64?) -> Void)?
    private var logoutRequested = false
    private static let maxBytes: Int64 = 100 * 1024 * 1024

    private init() {}
#if SPECTRUM_VISUAL_CAPTURE
    // The standalone simulator has no TDLib or live session.
    func loadCollectionFixture(_ offer: TelegramCollectionOffer, cover: Data?) {
        phase = .ready
        access = .open
        collectionSource = offer.source
        collectionOffer = offer
        collectionCover = cover
    }
#endif
    private static var bundledCredentials: (id: String, hash: String)? {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "MTTelegramAPIID") as? String,
              let hash = Bundle.main.object(forInfoDictionaryKey: "MTTelegramAPIHash") as? String,
              TelegramLoginInput.validCredentials(id: id, hash: hash) else { return nil }
        return (id, hash)
    }
    var hasBundledCredentials: Bool { Self.bundledCredentials != nil }
    func connectBundled() {
        guard let pair = Self.bundledCredentials else { return }
        configure(id: pair.id, hash: pair.hash)
    }
    var hasStoredCredentials: Bool { TelegramCredentialStore.load() != nil }

    func restore() {
        guard phase == .setup, let saved = TelegramCredentialStore.load() else { return }
        credentials = saved
        begin()
    }
    func configure(id: String, hash: String) {
        guard phase == .setup else { return }
        guard let apiID = Int32(id.trimmingCharacters(in: .whitespacesAndNewlines)), apiID > 0,
              hash.range(of: "^[0-9a-fA-F]{32}$", options: .regularExpression) != nil else {
            error = TelegramMusicError.invalidCredentials.localizedDescription; return
        }
        do {
            var bytes = Data(count: 32)
            let result = bytes.withUnsafeMutableBytes { raw -> OSStatus in
                guard let address = raw.baseAddress else { return errSecParam }
                return SecRandomCopyBytes(kSecRandomDefault, raw.count, address)
            }
            guard result == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(result)) }
            let value = TelegramCredentials(apiID: apiID, apiHash: hash, encryptionKey: bytes)
            try TelegramCredentialStore.save(value)
            credentials = value
            begin()
        } catch { self.error = "Unable to initialize the local Telegram session." }
    }
    private func begin() {
        #if canImport(TDLibFramework)
        guard client == nil, credentials != nil else { return }
        error = nil; phase = .starting
        _ = #"{"@type":"setLogVerbosityLevel","new_verbosity_level":0}"#.withCString { td_execute($0) }
        client = td_create_client_id()
        // TDLib has one global receive queue. Keep exactly one reader, copy its
        // ephemeral C string before the next receive, then deliver on main.
        if reader == nil {
            reader = Task.detached(priority: .utility) { [weak self] in
                while !Task.isCancelled {
                    if let response = td_receive(0.5) {
                        let raw = String(cString: response)
                        await self?.receive(raw)
                    }
                }
            }
        }
        run(["@type": "getAuthorizationState"])
        #else
        phase = .unavailable
        #endif
    }
    private func run(_ value: JSON) {
        Task { do { _ = try await request(value) } catch { report(error) } }
    }
    private func send(_ value: JSON, to client: Int32) throws {
        #if canImport(TDLibFramework)
        let data = try JSONSerialization.data(withJSONObject: value)
        guard let string = String(data: data, encoding: .utf8) else { throw TelegramMusicError.invalidReply }
        string.withCString { td_send(client, $0) }
        #else
        throw TelegramMusicError.unavailable
        #endif
    }
    private func request(_ value: JSON, timeout: UInt64 = 35) async throws -> JSON {
        guard let client else { throw TelegramMusicError.notReady }
        let token = UUID().uuidString
        var payload = value; payload["@extra"] = token
        return try await withCheckedThrowingContinuation { continuation in
            pending[token] = continuation
            do { try send(payload, to: client) }
            catch { pending.removeValue(forKey: token)?.resume(throwing: error); return }
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: timeout * 1_000_000_000)
                self?.pending.removeValue(forKey: token)?.resume(throwing: TelegramMusicError.timeout)
            }
        }
    }
    private func receive(_ raw: String) {
        guard let data = raw.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? JSON,
              let client, TelegramMusicResults.int(json["@client_id"]) == Int64(client) else { return }
        if let token = json["@extra"] as? String, let continuation = pending.removeValue(forKey: token) {
            if TelegramMusicResults.type(json) == "error" {
                continuation.resume(throwing: TelegramMusicError.server(Int(TelegramMusicResults.int(json["code"]) ?? 0), TelegramLoginInput.errorIdentifier(json["message"] as? String)))
            } else { continuation.resume(returning: json) }
            return
        }
        switch TelegramMusicResults.type(json) {
        case "updateAuthorizationState":
            if let state = json["authorization_state"] as? JSON { authorization(state) }
        case "updateNewMessage":
            if let message = json["message"] as? JSON { accept(message) }
        case "updateMessageSendSucceeded":
            captureWaveInlineSend(json, failed: false)
            if let artistAlbumChatID, let message = json["message"] as? JSON,
               TelegramMusicResults.int(message["chat_id"]) == artistAlbumChatID {
                if let temporary = TelegramMusicResults.int(json["old_message_id"]) {
                    artistAlbumMessages.removeValue(forKey: temporary)
                    if collectionPreview != nil, let sent = TelegramMusicResults.int(message["id"]) {
                        collectionSends[temporary] = sent
                    }
                }
                accept(message)
            }
            if inlineMode, awaitingInlineReply,
               let oldID = TelegramMusicResults.int(json["old_message_id"]),
               let message = json["message"] as? JSON,
               TelegramMusicResults.int(message["chat_id"]) == chatID,
               message["is_outgoing"] as? Bool == true {
                if pendingInlineMessageID == oldID {
                    registerSentInlineMessage(message)
                } else if pendingInlineMessageID == nil, selectedSentMessageID == nil,
                          earlyInlineSendUpdates.count < 16 {
                    earlyInlineSendUpdates[oldID] = message
                }
            }
        case "updateMessageSendFailed":
            captureWaveInlineSend(json, failed: true)
            if collectionPreview != nil, let old = TelegramMusicResults.int(json["old_message_id"]),
               let message = json["message"] as? JSON,
               TelegramMusicResults.int(message["chat_id"]) == artistAlbumChatID {
                collectionSends[old] = 0
            }
            if let pendingID = pendingInlineMessageID,
               TelegramMusicResults.int(json["old_message_id"]) == pendingID,
               let message = json["message"] as? JSON,
               TelegramMusicResults.int(message["chat_id"]) == chatID {
                pendingInlineMessageID = nil; awaitingInlineReply = false
                busy = false; waiting?.cancel(); waiting = nil
                error = "Telegram could not send the selected result."
            }
        case "updateMessageEdited", "updateMessageContent", "updateMessageReplyMarkup":
            if let artistAlbumChatID, let id = TelegramMusicResults.int(json["message_id"]),
               TelegramMusicResults.int(json["chat_id"]) == artistAlbumChatID, artistAlbumMessages[id] != nil {
                let current = generation
                Task {
                    if let fresh = try? await request(["@type":"getMessage", "chat_id":artistAlbumChatID, "message_id":id],timeout:6),
                       generation == current, self.artistAlbumChatID == artistAlbumChatID {
                        accept(fresh)
                    }
                }
                return
            }
            guard let chatID, let id = TelegramMusicResults.int(json["message_id"]),
                  TelegramMusicResults.int(json["chat_id"]) == chatID,
                  seen.contains(id) || (inlineMode && awaitingInlineReply && (id == selectedSentMessageID || id > baseline)) else { return }
            let current = generation
            Task {
                if let message = try? await request(["@type":"getMessage", "chat_id":chatID, "message_id":id]),
                   current == generation { accept(message) }
            }
        case "updateFile":
            guard let file = json["file"] as? JSON, let downloading,
                  TelegramMusicResults.int(file["id"]) == Int64(downloading),
                  let local = file["local"] as? JSON else { return }
            let expected = max(TelegramMusicResults.int(file["expected_size"]) ?? 0, TelegramMusicResults.int(file["size"]) ?? 0)
            let received = TelegramMusicResults.int(local["downloaded_size"]) ?? 0
            let ceiling = waveDownloadFile == downloading ? (waveByteLimit ?? Self.maxBytes) : Self.maxBytes
            if expected > ceiling || received > ceiling {
                run(["@type":"cancelDownloadFile", "file_id":downloading, "only_if_pending":false])
            } else if waveDownloadFile == downloading {
                // TDLib expected_size is only an estimate. Only its exact size
                // can be the denominator of a Wave progress percentage.
                waveFileUpdate?(received, TelegramMusicResults.int(file["size"]))
            } else if let previous = downloadProgress {
                let next = TelegramCollectionRow.progress(received: received, expected: expected, previous: previous)
                // Publish at most one update per visible percentage point.
                if Int(next * 100) > Int(previous * 100) { downloadProgress = next }
            }
        default: break
        }
    }
    private func sessionDirectory() throws -> URL {
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        var folder = root.appendingPathComponent("TelegramMusicSession", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                               attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        return folder
    }
    private func authorization(_ state: JSON) {
        switch TelegramMusicResults.type(state) {
        case "authorizationStateWaitTdlibParameters":
            guard let credentials else { phase = .setup; return }
            do {
                let folder = try sessionDirectory()
                run(["@type":"setTdlibParameters", "use_test_dc":false,
                     "database_directory":folder.appendingPathComponent("db").path,
                     "files_directory":folder.appendingPathComponent("files").path,
                     "database_encryption_key":credentials.encryptionKey.base64EncodedString(),
                     "use_file_database":true, "use_chat_info_database":false,
                     "use_message_database":false, "use_secret_chats":false,
                     "api_id":credentials.apiID, "api_hash":credentials.apiHash,
                     "system_language_code":"en", "device_model":"iPhone",
                     "system_version":UIDevice.current.systemVersion,
                     "application_version":Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"])
            } catch { report(error) }
        case "authorizationStateWaitPhoneNumber": phase = .phone
        case "authorizationStateWaitCode":
            if let info = state["code_info"] as? JSON {
                loginPhone = info["phone_number"] as? String ?? loginPhone
                let raw = TelegramMusicResults.int((info["type"] as? JSON)?["length"])
                if let raw, (1...12).contains(raw) { codeLength = Int(raw) }
            }
            phase = .code
        case "authorizationStateWaitPassword": phase = .password
        case "authorizationStateReady": phase = .ready; error = nil; loginPhone = ""
        case "authorizationStateLoggingOut", "authorizationStateClosing": phase = .closing
        case "authorizationStateClosed":
            client = nil
            let all = pending.values; pending = [:]
            for continuation in all { continuation.resume(throwing: TelegramMusicError.notReady) }
            clearSearch()
            access = .idle; accessGate = nil; channelJoined = false; channelTitle = ""
            joinedChatID = nil; gateURL = nil; accessProbe = false; loginPhone = ""; codeLength = 5
            if logoutRequested {
                TelegramCredentialStore.remove(); credentials = nil
                if let folder = try? sessionDirectory() { try? FileManager.default.removeItem(at: folder) }
            }
            logoutRequested = false; phase = .setup
        default: phase = .unsupported
        }
    }
    func submit(_ value: String) {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy else { return }
        let payload: JSON
        switch phase {
        case .phone:
            guard let number = TelegramLoginInput.phone(text) else {
                error = TelegramMusicError.invalidPhone.localizedDescription; return
            }
            payload = ["@type":"setAuthenticationPhoneNumber", "phone_number":number]
        case .code: payload = ["@type":"checkAuthenticationCode", "code":text]
        case .password: payload = ["@type":"checkAuthenticationPassword", "password":value]
        default: return
        }
        error = nil; busy = true
        Task { defer { busy = false }; do { _ = try await request(payload) } catch { report(error) } }
    }
    func disconnect() {
        guard client != nil, phase != .closing, downloading == nil, !busy else { return }
        clearSearch(); error = nil; logoutRequested = true
        let oldPhase = phase; phase = .closing
        Task {
            do {
                _ = try await request(["@type":oldPhase == .ready ? "logOut" : "close"])
            } catch {
                logoutRequested = false; phase = oldPhase; report(error)
            }
        }
    }
    private func report(_ value: Error) {
        // Never expose arbitrary TDLib error text; it may contain private data.
        error = (value as? TelegramMusicError)?.localizedDescription ?? "Telegram operation failed."
    }
    private func clearSearch() {
        waiting?.cancel(); waiting = nil; generation = UUID()
        chatID = nil; senderID = nil; baseline = 0; seen.removeAll()
        tracks = []; choices = []; inlineItems = []; note = ""; activeBot = ""; busy = false
        inlineMode = false; awaitingInlineReply = false; pendingInlineMessageID = nil
        selectedSentMessageID = nil; earlyInlineSendUpdates.removeAll()
        inlineHistory?.cancel(); inlineHistory = nil; inlineCoverTask?.cancel(); inlineCoverTask = nil
        selectedInlineItem = nil; inlineCover = nil; coverFileID = nil
        artistAlbumChatID = nil; artistAlbumMessages.removeAll()
        artistAlbumCover = nil
        collectionPreview?.cancel()
        collectionPreview = nil
        collectionSends.removeAll()
        collectionSource = nil
        collectionOffer = nil
        collectionCover = nil
        inlineArtworkCache.removeAllObjects(); inlineInternetCache.removeAll(); inlineInternetTried.removeAll()
    }
    private func armWait(_ current: UUID) {
        waiting?.cancel()
        waiting = Task {
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard !Task.isCancelled, current == generation else { return }
            busy = false
            if accessProbe {
                accessProbe = false
                access = channelJoined ? .joined : (accessGate == nil ? .failed : .required)
                error = TelegramMusicError.timeout.localizedDescription
            } else if tracks.isEmpty && choices.isEmpty && note.isEmpty { error = TelegramMusicError.timeout.localizedDescription }
        }
    }
    func search(bot: String, query: String) {
        let username = bot.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"@")))
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard phase == .ready, !busy, downloading == nil,
              username.range(of:"^[A-Za-z0-9_]{5,32}$",options:.regularExpression) != nil,
              !text.isEmpty, text.utf8.count <= 400 else { return }
        clearSearch(); busy = true; error = nil
        let current = generation
        Task {
            do {
                let chat = try await request(["@type":"searchPublicChat","username":username])
                guard current == generation, let cid = TelegramMusicResults.int(chat["id"]),
                      let type = chat["type"] as? JSON, TelegramMusicResults.type(type) == "chatTypePrivate",
                      let uid = TelegramMusicResults.int(type["user_id"]) else { throw TelegramMusicError.invalidBot }
                let user = try await request(["@type":"getUser","user_id":uid])
                guard current == generation, TelegramMusicResults.type(user["type"] as? JSON) == "userTypeBot" else {
                    throw TelegramMusicError.invalidBot
                }
                chatID = cid; senderID = uid; activeBot = username
                baseline = TelegramMusicResults.int((chat["last_message"] as? JSON)?["id"]) ?? 0
                _ = try await request(["@type":"sendMessage","chat_id":cid,
                    "input_message_content":["@type":"inputMessageText",
                        "text":["@type":"formattedText","text":text,"entities":[]]]])
                if current == generation && busy { armWait(current) }
            } catch {
                guard current == generation else { return }
                busy = false
                if accessProbe { accessProbe = false; access = channelJoined ? .joined : .failed }
                report(error)
            }
        }
    }
    private func accept(_ message: JSON) {
        if let artistAlbumChatID, TelegramMusicResults.int(message["chat_id"]) == artistAlbumChatID,
           !(message["sending_state"] is JSON),
           let id = TelegramMusicResults.int(message["id"]), id > baseline,
           artistAlbumMessages[id] != nil || artistAlbumMessages.count < albumMessageLimit {
            artistAlbumMessages[id] = message
        }
        if collectionSource != nil { return }
        if inlineMode {
            acceptInlineReply(message)
            return
        }
        guard let chatID, let senderID,
              TelegramMusicResults.accepts(message, chatID:chatID, senderID:senderID, after:baseline),
              let mid = TelegramMusicResults.int(message["id"]) else { return }
        seen.insert(mid)
        if activeBot.caseInsensitiveCompare(Self.provider) == .orderedSame {
            if TelegramMusicResults.requiresSubscription(message) {
                let gate = TelegramMusicResults.gate(message)
                if let gate {
                    if gateURL != gate.url {
                        channelJoined = false; joinedChatID = nil; channelTitle = ""; gateURL = gate.url
                    }
                    accessGate = gate
                }
                accessProbe = false
                access = channelJoined ? .joined : .required
                tracks = []; choices = []
                note = TelegramMusicResults.text(message) ?? ""
                busy = false; waiting?.cancel(); waiting = nil
                return
            }
            if accessProbe && TelegramMusicResults.providerReady(message) {
                // A welcome may carry an optional channel link; retain it for chat settings.
                if let gate = TelegramMusicResults.gate(message) {
                    if gateURL != gate.url {
                        channelJoined = false; joinedChatID = nil; channelTitle = ""; gateURL = gate.url
                    }
                    accessGate = gate
                }
                accessProbe = false; access = .open; error = nil
                busy = false; waiting?.cancel(); waiting = nil
            }
        }
        tracks.removeAll { $0.messageID == mid }
        if let track = TelegramMusicResults.track(message) { tracks.insert(track, at:0) }
        choices.removeAll { $0.messageID == mid }
        choices.insert(contentsOf: TelegramMusicResults.choices(message), at:0)
        if let text = TelegramMusicResults.text(message) { note = text }
        if tracks.count > 100 { tracks = Array(tracks.prefix(100)) }
        if choices.count > 100 { choices = Array(choices.prefix(100)) }
        if !tracks.isEmpty || !choices.isEmpty {
            busy = false; waiting?.cancel(); waiting = nil
        }
    }
    // Inline results are metadata, not trusted URLs or files. The query goes
    // through Telegram using the already authenticated and verified bot.
    var artistSearchRevision: UUID { generation }

    func searchInline(_ query: String) {
        let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
        guard phase == .ready, access == .open, !busy, downloading == nil,
              !term.isEmpty, term.utf8.count <= 400 else { return }
        clearSearch(); inlineMode = true; busy = true; error = nil
        let current = generation
        Task {
            defer { if generation == current { busy = false } }
            do {
                let (cid, uid) = try await collectionBot(current)
                chatID = cid; senderID = uid; activeBot = Self.provider
                let result = try await request(["@type":"getInlineQueryResults","bot_user_id":uid,"chat_id":cid,
                    "query":term,"offset":""])
                guard generation == current else { return }
                let items = TelegramMusicResults.inlineItems(result)
                // The bot often puts the album below every individual track.
                let albums = items.filter { TelegramMusicResults.inlineAlbum($0) != nil }
                let albumIDs = Set(albums.map(\.id))
                inlineItems = albums + items.filter { !albumIDs.contains($0.id) }
                if inlineItems.isEmpty { note = "No matching inline results." }
            } catch { if generation == current { report(error) } }
        }
    }

    // Only an explicit selection sends a message. Import still requires the
    // existing permission confirmation and TDLib message saveability checks.
    func selectInline(_ item: TelegramInlineMusicItem) {
        guard phase == .ready, access == .open, inlineMode, !busy, downloading == nil,
              inlineItems.contains(item), let cid = chatID else { return }
        inlineHistory?.cancel(); inlineCoverTask?.cancel(); waiting?.cancel()
        generation = UUID()
        collectionSource = nil
        collectionOffer = nil
        collectionCover = nil
        selectedInlineItem = item; inlineCover = nil; coverFileID = nil
        pendingInlineMessageID = nil; selectedSentMessageID = nil; earlyInlineSendUpdates.removeAll()
        busy = true; error = nil; note = "Telegram waiting for audio"; tracks = []; choices = []
        awaitingInlineReply = true
        let current = generation
        Task {
            do {
                let chat = try await request(["@type":"getChat","chat_id":cid])
                guard generation == current else { return }
                baseline = TelegramMusicResults.int((chat["last_message"] as? JSON)?["id"]) ?? baseline
                let message = try await request(["@type":"sendInlineQueryResultMessage","chat_id":cid,
                    "query_id":String(item.queryID),"result_id":item.resultID,"hide_via_bot":false])
                guard generation == current else { return }
                if let state = message["sending_state"] as? JSON, TelegramMusicResults.type(state) == "messageSendingStatePending" {
                    pendingInlineMessageID = TelegramMusicResults.int(message["id"])
                    if let id = pendingInlineMessageID, let sent = earlyInlineSendUpdates[id] {
                        registerSentInlineMessage(sent)
                    }
                } else {
                    registerSentInlineMessage(message)
                }
                earlyInlineSendUpdates.removeAll()
                if awaitingInlineReply { monitorInlineHistory(current, chatID:cid) }
            } catch {
                if generation == current { awaitingInlineReply = false; pendingInlineMessageID = nil; busy = false; report(error) }
            }
        }
    }
    private func registerSentInlineMessage(_ message: JSON) {
        guard inlineMode, awaitingInlineReply,
              let cid = chatID, TelegramMusicResults.int(message["chat_id"]) == cid,
              message["is_outgoing"] as? Bool == true,
              let id = TelegramMusicResults.int(message["id"]), id > 0 else { return }
        selectedSentMessageID = id
        pendingInlineMessageID = nil
        seen.insert(id)
        acceptSelectedInlineAudio(message)
    }

    private func acceptSelectedInlineAudio(_ message: JSON) {
        guard inlineMode, awaitingInlineReply, let cid = chatID, let id = selectedSentMessageID,
              let track = TelegramMusicResults.selectedOutgoingTrack(message,chatID:cid,messageID:id) else { return }
        // Prefer the exact edited result over a duplicate incoming audio response.
        tracks = [track]
        busy = false; error = nil; note = ""
        if let cover = TelegramMusicResults.audioCover(message) { fetchInlineCover(cover, messageID:track.messageID, chatID:cid) }
    }


    private func acceptInlineReply(_ message: JSON) {
        if message["is_outgoing"] as? Bool == true {
            acceptSelectedInlineAudio(message)
            return
        }
        guard awaitingInlineReply, let selection = selectedInlineItem, let cid = chatID, let uid = senderID,
              TelegramMusicResults.accepts(message,chatID:cid,senderID:uid,after:baseline),
              let mid = TelegramMusicResults.int(message["id"]) else { return }
        seen.insert(mid)
        if TelegramMusicResults.requiresSubscription(message) {
            if let gate = TelegramMusicResults.gate(message) { accessGate = gate; gateURL = gate.url }
            awaitingInlineReply = false; busy = false; access = .required
            inlineHistory?.cancel(); note = TelegramMusicResults.text(message) ?? ""
            return
        }
        if let track = TelegramMusicResults.track(message), TelegramMusicResults.matches(track,selection:selection) {
            if !tracks.contains(where:{$0.messageID == selectedSentMessageID || $0.fileID == track.fileID}) { tracks = [track] }
            busy = false; error = nil; note = ""
            if let cover = TelegramMusicResults.audioCover(message) { fetchInlineCover(cover,messageID:mid,chatID:cid) }
        } else if let cover = TelegramMusicResults.photoCover(message,selection:selection) {
            fetchInlineCover(cover,messageID:mid,chatID:cid)
        }
    }

    private func monitorInlineHistory(_ current: UUID, chatID cid: Int64) {
        inlineHistory?.cancel()
        inlineHistory = Task {
            let deadline = Date().addingTimeInterval(120)
            var foundAt: Date?
            while !Task.isCancelled, generation == current, awaitingInlineReply, phase == .ready, Date() < deadline {
                if let messageID = selectedSentMessageID,
                   let message = try? await request(["@type":"getMessage","chat_id":cid,"message_id":messageID],timeout:8),
                   !Task.isCancelled, generation == current, awaitingInlineReply {
                    acceptSelectedInlineAudio(message)
                }
                guard !Task.isCancelled, generation == current, awaitingInlineReply else { return }
                do {
                    let result = try await request(["@type":"getChatHistory","chat_id":cid,
                        "from_message_id":0,"offset":0,"limit":40,"only_local":false],timeout:12)
                    guard !Task.isCancelled, generation == current, awaitingInlineReply else { return }
                    let messages = (result["messages"] as? [JSON] ?? []).sorted {
                        (TelegramMusicResults.int($0["id"]) ?? 0) < (TelegramMusicResults.int($1["id"]) ?? 0)
                    }
                    for message in messages { acceptInlineReply(message) }
                } catch { /* Live updates remain active even if history is temporarily unavailable. */ }
                guard !Task.isCancelled, generation == current, awaitingInlineReply else { return }
                if !tracks.isEmpty {
                    if foundAt == nil { foundAt = Date() }
                    if inlineCover != nil || Date().timeIntervalSince(foundAt ?? Date()) > 15 { break }
                }
                try? await Task.sleep(nanoseconds:3_000_000_000)
            }
            guard !Task.isCancelled, generation == current, awaitingInlineReply else { return }
            awaitingInlineReply = false; pendingInlineMessageID = nil; busy = false
            if tracks.isEmpty { note = ""; error = "Telegram selected audio timeout" }
        }
    }

    private func fetchInlineCover(_ id: Int32, messageID: Int64, chatID cid: Int64) {
        guard coverFileID != id, inlineCover == nil else { return }
        inlineCoverTask?.cancel(); coverFileID = id
        let current = generation
        inlineCoverTask = Task {
            do {
                let properties = try await request(["@type":"getMessageProperties","chat_id":cid,"message_id":messageID])
                guard !Task.isCancelled, generation == current, properties["can_be_saved"] as? Bool == true,
                      properties["has_protected_content_by_other_user"] as? Bool != true else { return }
                let file = try await request(["@type":"downloadFile","file_id":id,"priority":8,"offset":0,"limit":0,"synchronous":true],timeout:20)
                guard !Task.isCancelled, generation == current,
                      let local = file["local"] as? JSON, local["is_downloading_completed"] as? Bool == true,
                      let path = local["path"] as? String, !path.isEmpty else { return }
                let url = URL(fileURLWithPath:path).resolvingSymlinksInPath()
                let root = try sessionDirectory().resolvingSymlinksInPath()
                guard url.path.hasPrefix(root.path + "/"),
                      let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,
                      size > 0, size <= 4 * 1024 * 1024 else { return }
                let data = try Data(contentsOf:url)
                guard UIImage(data:data) != nil else { return }
                inlineCover = data
            } catch { /* Artwork is optional. */ }
        }
    }

    // Metadata-only inline artwork. The file ID must come from the current,
    // verified TDLib inline result; never interpret an article as a media URL.
    func inlineArtwork(_ item: TelegramInlineMusicItem) async -> Data? {
        guard phase == .ready, access == .open, inlineItems.contains(item), let id = item.coverFileID else { return nil }
        if let cached = inlineArtworkCache.object(forKey: item.id as NSString) { return cached as Data }
        let current = generation
        while inlineArtworkRequests >= 4 {
            try? await Task.sleep(nanoseconds:150_000_000)
            guard !Task.isCancelled, generation == current else { return nil }
        }
        inlineArtworkRequests += 1
        defer { inlineArtworkRequests -= 1 }
        let image = await downloadCover(id)
        guard generation == current, !Task.isCancelled else { return nil }
        if let image { inlineArtworkCache.setObject(image as NSData, forKey:item.id as NSString, cost:image.count) }
        return image
    }

    func inlineInternetArtwork(_ item: TelegramInlineMusicItem, artist: String, album: String) async -> URL? {
        guard phase == .ready, access == .open, inlineItems.contains(item) else { return nil }
        let current = generation
        while inlineInternetRequests >= 3 {
            try? await Task.sleep(nanoseconds:160_000_000)
            guard !Task.isCancelled, generation == current else { return nil }
        }
        if inlineInternetTried.contains(item.id) { return inlineInternetCache[item.id] }
        guard inlineInternetTried.count < 24 else { return nil }
        inlineInternetTried.insert(item.id)
        inlineInternetRequests += 1
        defer { inlineInternetRequests -= 1 }
        let url = await PlayerArtistCatalog.exactInternetArtwork(title:item.title, artist:artist, album:album)
        guard generation == current else { return nil }
        if let url { inlineInternetCache[item.id] = url }
        return url
    }

    private func downloadCover(_ id: Int32) async -> Data? {
        let limit = 4 * 1024 * 1024
        guard let file = try? await request(["@type":"downloadFile", "file_id":id, "priority":8,
                    "offset":0, "limit":limit, "synchronous":true], timeout:12),
              let local = file["local"] as? JSON, local["is_downloading_completed"] as? Bool == true,
              let path = local["path"] as? String, !path.isEmpty, !Task.isCancelled else { return nil }
        let url = URL(fileURLWithPath:path).resolvingSymlinksInPath()
        guard let root = try? sessionDirectory().resolvingSymlinksInPath(),
              url.path.hasPrefix(root.path + "/"),
              let size = try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize,
              size > 0, size < limit, let data = try? Data(contentsOf: url), UIImage(data:data) != nil else { return nil }
        return data
    }

    func importArtwork(for track: TelegramMusicTrack) async -> Data? {
        guard phase == .ready, tracks.contains(track), chatID == track.chatID else { return nil }
        let current = generation
        guard let properties = try? await request(["@type":"getMessageProperties","chat_id":track.chatID,
                           "message_id":track.messageID], timeout:8),
              current == generation, properties["can_be_saved"] as? Bool == true,
              properties["has_protected_content_by_other_user"] as? Bool != true else { return nil }
        if let artistAlbumCover { return artistAlbumCover }
        if let id = track.coverFileID, let attached = await downloadCover(id), current == generation { return attached }
        guard current == generation else { return nil }
        guard tracks.count == 1, let selectedInlineItem else { return nil }
        if let inlineCover { return inlineCover }
        return await inlineArtwork(selectedInlineItem)
    }

    // Only the confirmed free Get All callback on the corresponding album is
    // dispatched. The paid ZIP callback and arbitrary bot buttons are ignored.
    func requestArtistAlbum(link: URL, title: String, artist: String, total: Int,
                            expected: [TelegramMusicResults.AlbumTrack], needed: Set<Int>,
                            onReceived: (Int) -> Void) async throws -> [(Int, TelegramMusicTrack)]? {
        guard phase == .ready, access == .open, !busy, downloading == nil, !needed.isEmpty,
              (1...50).contains(expected.count), total >= expected.count,
              link.scheme == "https", link.host == "www.deezer.com",
              link.path.range(of: "^/album/[1-9][0-9]*$", options: .regularExpression) != nil,
              link.user == nil, link.password == nil, link.port == nil,
              link.query == nil, link.fragment == nil else { throw TelegramMusicError.notReady }
        clearSearch()
        busy = true
        let current = generation
        defer {
            if current == generation {
                artistAlbumChatID = nil; artistAlbumMessages.removeAll()
                busy = false
            }
        }
        func ensureCurrent() throws {
            try Task.checkCancellation()
            guard current == generation, phase == .ready, access == .open else { throw TelegramMusicError.notReady }
        }
        let (cid, uid) = try await collectionBot(current)
        let currentChat = try await request(["@type":"getChat","chat_id":cid], timeout:12)
        try ensureCurrent()
        baseline = TelegramMusicResults.int((currentChat["last_message"] as? JSON)?["id"]) ?? 0
        artistAlbumChatID = cid
        let term = link.absoluteString
        let sent = try await request(["@type":"sendMessage","chat_id":cid,
            "input_message_content":["@type":"inputMessageText",
                "text":["@type":"formattedText","text":term,"entities":[]]]], timeout:12)
        try ensureCurrent()

        func outgoingID(_ message: JSON) -> Int64? {
            guard message["is_outgoing"] as? Bool == true, TelegramMusicResults.int(message["chat_id"]) == cid,
                  let id = TelegramMusicResults.int(message["id"]), id > baseline,
                  !(message["sending_state"] is JSON), TelegramMusicResults.text(message) == term else { return nil }
            return id
        }
        var nextHistory = ContinuousClock.now
        func rows() async throws -> [JSON] {
            // Live sends/edits are the primary input. A sparse history read
            // reconciles startup races and occasionally missed update events.
            if ContinuousClock.now >= nextHistory {
                nextHistory = ContinuousClock.now.advanced(by:.seconds(9))
                try await reconcileAlbumHistory(cid, revision: current)
            }
            try ensureCurrent()
            return artistAlbumMessages.keys.sorted().compactMap { artistAlbumMessages[$0] }
        }
        func callback(_ choice: TelegramMusicChoice, after: Int64, card: Int64, getAll: Bool) async throws -> Bool {
            let fresh = try await request(["@type":"getMessage","chat_id":cid,"message_id":choice.messageID],timeout:8)
            try ensureCurrent()
            guard TelegramMusicResults.accepts(fresh, chatID:cid, senderID:uid, after:after) else { return false }
            if getAll {
                guard TelegramMusicResults.exactAlbumKeyboard(fresh, chat:cid, bot:uid, request:after, card:card,
                    title:title, artist:artist, total:total, expected:expected) == choice else { return false }
            } else {
                guard TelegramMusicResults.exactAlbumCard(fresh, title:title, artist:artist, total:total),
                      !TelegramMusicResults.albumReplyHasConflictingParent(fresh, chat:cid, allowedParents:[after, card]),
                      TelegramMusicResults.albumButton(fresh, getAll:false) == choice else { return false }
            }
            do {
                _ = try await request(["@type":"getCallbackQueryAnswer","chat_id":cid,"message_id":choice.messageID,
                    "payload":["@type":"callbackQueryPayloadData","data":choice.data]], timeout:12)
            } catch TelegramMusicError.timeout {
                // The bot may have received the click even without an answer.
                // Don't fire twice; continue waiting for correlated results.
            }
            try ensureCurrent()
            return true
        }
        var requestID = outgoingID(sent)
        var cardID: Int64?
        var cardCover: Int32?
        var listRequested = false
        var dispatchID: Int64?
        var dispatchBaseline: Int64?
        var found: [Int: TelegramMusicTrack] = [:]
        var fileIDs = Set<Int32>()
        var quietFinish: ContinuousClock.Instant?
        var deadline = ContinuousClock.now.advanced(by: .seconds(34))
        while ContinuousClock.now < deadline {
            let messages = try await rows()
            requestID = requestID ?? messages.compactMap(outgoingID).first
            if let requestID {
                // Refuse to associate unthreaded replies if a concurrent user
                // request appeared in the same bot chat after this album.
                if messages.contains(where: {
                    $0["is_outgoing"] as? Bool == true
                        && (TelegramMusicResults.int($0["id"]) ?? 0) > requestID
                }) { throw CancellationError() }
                let currentRows = messages.filter {
                    TelegramMusicResults.accepts($0, chatID:cid, senderID:uid, after:requestID)
                }
                if let gate = currentRows.last(where: { TelegramMusicResults.requiresSubscription($0) }) {
                    if let verified = TelegramMusicResults.gate(gate) {
                        accessGate = verified; gateURL = verified.url
                    }
                    access = .required
                    throw TelegramMusicError.channelVerification
                }
                if let dispatchBaseline, let dispatchID {
                    let allowed = Set([requestID, cardID, dispatchID].compactMap { $0 })
                    var finished = false
                    for message in currentRows {
                        guard let id = TelegramMusicResults.int(message["id"]), id > dispatchBaseline,
                              !TelegramMusicResults.albumReplyHasConflictingParent(message, chat:cid, allowedParents:allowed)
                        else { continue }
                        if let track = TelegramMusicResults.track(message),
                           let index = TelegramMusicResults.albumTrackIndex(track, expected),
                           needed.contains(index), found[index] == nil, fileIDs.insert(track.fileID).inserted {
                            found[index] = track
                            if quietFinish != nil { quietFinish = ContinuousClock.now.advanced(by: .seconds(5)) }
                        }
                        if let body = TelegramMusicResults.text(message),
                           TelegramMusicResults.normalized(body) == "finished" {
                            if TelegramMusicResults.albumLineage(message, chat:cid, allowedParents:allowed) {
                                finished = true
                            } else if !found.isEmpty, quietFinish == nil {
                                quietFinish = ContinuousClock.now.advanced(by: .seconds(5))
                            }
                        }
                    }
                    onReceived(found.count)
                    if found.count == needed.count || finished || quietFinish.map({ ContinuousClock.now >= $0 }) == true { break }
                } else {
                    if cardID == nil {
                        if let card = currentRows.first(where: {
                            !TelegramMusicResults.albumReplyHasConflictingParent($0, chat:cid, allowedParents:[requestID])
                            && TelegramMusicResults.exactAlbumCard($0, title:title, artist:artist, total:total)
                        }) {
                            cardID = TelegramMusicResults.int(card["id"])
                            cardCover = TelegramMusicResults.artistAlbumCover(card)
                        } else if let list = currentRows.first(where: {
                            !TelegramMusicResults.albumReplyHasConflictingParent($0, chat:cid, allowedParents:[requestID])
                                && TelegramMusicResults.recognizableAlbumList($0, expected:expected)
                                && TelegramMusicResults.albumButton($0, getAll:true) != nil
                        }) {
                            cardID = TelegramMusicResults.int(list["id"])
                            cardCover = TelegramMusicResults.artistAlbumCover(list)
                        }
                    }
                    if let cardID {
                        for message in currentRows {
                            guard let id = TelegramMusicResults.int(message["id"]), id >= cardID,
                                  !TelegramMusicResults.albumReplyHasConflictingParent(message, chat:cid, allowedParents:[requestID, cardID])
                            else { continue }
                            // The free keyboard may be a separate unthreaded
                            // message sent without any prior navigation tap.
                            if let choice = TelegramMusicResults.exactAlbumKeyboard(message, chat:cid, bot:uid,
                                request:requestID, card:cardID, title:title, artist:artist, total:total, expected:expected),
                               try await callback(choice, after:requestID, card:cardID, getAll:true) {
                                dispatchID = id
                                dispatchBaseline = messages.compactMap { TelegramMusicResults.int($0["id"]) }.max() ?? id
                                deadline = ContinuousClock.now.advanced(by: .seconds(150))
                                break
                            }
                            if id == cardID, !listRequested,
                               !currentRows.contains(where: { TelegramMusicResults.exactAlbumKeyboard($0, chat:cid, bot:uid,
                                    request:requestID, card:cardID, title:title, artist:artist, total:total, expected:expected) != nil }),
                               let next = TelegramMusicResults.albumButton(message, getAll:false),
                               try await callback(next, after:requestID, card:cardID, getAll:false) {
                                listRequested = true
                                break
                            }
                        }
                    }
                }
            }
            try await Task.sleep(nanoseconds: 1_800_000_000)
        }
        try ensureCurrent()
        guard dispatchID != nil else { return nil }
        let result = found.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        if !result.isEmpty, let cardID, let cardCover,
           let properties = try? await request(["@type":"getMessageProperties","chat_id":cid,"message_id":cardID],timeout:6),
           properties["can_be_saved"] as? Bool == true,
           properties["has_protected_content_by_other_user"] as? Bool != true {
            try ensureCurrent()
            let artwork = await downloadCover(cardCover)
            try ensureCurrent()
            artistAlbumCover = artwork
        }
        try ensureCurrent()
        chatID = cid; senderID = uid; activeBot = Self.provider; tracks = result.map { $0.1 }
        return result
    }

    func prepareAccess(force: Bool = false) {
        guard phase == .ready, !busy, downloading == nil, force || access == .idle || access == .failed else { return }
        access = channelJoined ? .verifying : .probing
        accessProbe = true
        search(bot: Self.provider, query: "/start")
    }
    private func verifyMembership(_ id: Int64) async throws -> Bool {
        let me = try await request(["@type":"getMe"])
        guard let uid = TelegramMusicResults.int(me["id"]) else { throw TelegramMusicError.invalidReply }
        let member = try await request(["@type":"getChatMember","chat_id":id,
            "member_id":["@type":"messageSenderUser","user_id":uid]])
        return TelegramMusicResults.isMember(member)
    }
    func joinAccessChannel() {
        guard phase == .ready, !busy, access == .required, let gate = accessGate,
              let link = TelegramChannelLink.parse(gate.url) else { return }
        busy = true; error = nil
        Task {
            defer { busy = false }
            do {
                let chat: JSON
                switch link {
                case .publicName(let name):
                    chat = try await request(["@type":"searchPublicChat","username":name])
                    guard let cid = TelegramMusicResults.int(chat["id"]),
                          let kind = chat["type"] as? JSON, TelegramMusicResults.type(kind) == "chatTypeSupergroup",
                          kind["is_channel"] as? Bool == true else { throw TelegramMusicError.channelVerification }
                    if (try? await verifyMembership(cid)) != true {
                        _ = try await request(["@type":"joinChat","chat_id":cid])
                    }
                case .invite(let url):
                    let info = try await request(["@type":"checkChatInviteLink","invite_link":url])
                    guard info["is_channel"] as? Bool == true,
                          info["subscription_info"] == nil || info["subscription_info"] is NSNull else {
                        throw TelegramMusicError.channelVerification
                    }
                    if let id = TelegramMusicResults.int(info["chat_id"]), id != 0,
                       (try? await verifyMembership(id)) == true {
                        chat = try await request(["@type":"getChat","chat_id":id])
                    } else { chat = try await request(["@type":"joinChatByInviteLink","invite_link":url]) }
                }
                guard let id = TelegramMusicResults.int(chat["id"]),
                      try await verifyMembership(id) else { throw TelegramMusicError.channelVerification }
                joinedChatID = id; channelTitle = chat["title"] as? String ?? ""
                channelJoined = true; access = .joined
            } catch { self.error = TelegramMusicError.channelVerification.localizedDescription }
        }
    }
    func verifyAccessChannel() {
        guard phase == .ready, access == .joined, !busy, let id = joinedChatID else { return }
        access = .verifying; busy = true; error = nil
        Task {
            do {
                guard try await verifyMembership(id) else {
                    channelJoined = false; access = .required; busy = false; return
                }
                if let choice = accessGate?.confirmation {
                    _ = try await request(["@type":"getCallbackQueryAnswer","chat_id":choice.chatID,"message_id":choice.messageID,
                        "payload":["@type":"callbackQueryPayloadData","data":choice.data]])
                }
                busy = false
                // A callback acknowledgement alone is not proof of bot access.
                // Ask the verified provider again and inspect its new response.
                prepareAccess(force: true)
            } catch {
                busy = false; access = .joined; report(error)
            }
        }
    }
    // The user explicitly confirms after joining in Telegram. The bot itself
    // verifies access; a callback acknowledgement is never treated as proof.
    func recheckAccessAfterSubscription() {
        guard phase == .ready, !busy, downloading == nil else { return }
        busy = true; error = nil; access = .verifying
        let confirmation = accessGate?.confirmation
        Task {
            if let choice = confirmation {
                _ = try? await request(["@type":"getCallbackQueryAnswer","chat_id":choice.chatID,"message_id":choice.messageID,
                    "payload":["@type":"callbackQueryPayloadData","data":choice.data]])
            }
            busy = false
            prepareAccess(force: true)
        }
    }
    // Only the verified provider chat and a confirmed member channel are affected.
    // These optional operations never gate audio access.
    func applyMusicChatSettings(mute: Bool, archive: Bool) {
        guard phase == .ready, access == .open, mute || archive,
              activeBot.caseInsensitiveCompare(Self.provider) == .orderedSame,
              let botID = chatID, let currentClient = client else { return }
        let knownChannel = joinedChatID
        let channelLink = accessGate.flatMap { TelegramChannelLink.parse($0.url) }
        chatSettingsNotice = nil
        Task {
            var ids = [botID]
            var channelFound = false
            do {
                var channelID = knownChannel
                if channelID == nil, let channelLink {
                    switch channelLink {
                    case .publicName(let name):
                        let chat = try await request(["@type":"searchPublicChat","username":name])
                        if let kind = chat["type"] as? JSON,
                           TelegramMusicResults.type(kind) == "chatTypeSupergroup",
                           kind["is_channel"] as? Bool == true {
                            channelID = TelegramMusicResults.int(chat["id"])
                        }
                    case .invite(let url):
                        let info = try await request(["@type":"checkChatInviteLink","invite_link":url])
                        if info["is_channel"] as? Bool == true,
                           let id = TelegramMusicResults.int(info["chat_id"]), id != 0 {
                            channelID = id
                        }
                    }
                }
                if let id = channelID, id != botID,
                   client == currentClient, phase == .ready,
                   try await verifyMembership(id) {
                    ids.append(id)
                    channelFound = true
                }
            } catch { /* Optional channel discovery must not block the bot or audio. */ }
            var failed = false
            for id in ids {
                guard client == currentClient, phase == .ready else { return }
                if mute {
                    do {
                        let chat = try await request(["@type":"getChat","chat_id":id])
                        guard client == currentClient, phase == .ready,
                              let old = chat["notification_settings"] as? JSON else { return }
                        let settings = TelegramMusicResults.mutedSettings(old)
                        _ = try await request(["@type":"setChatNotificationSettings","chat_id":id,"notification_settings":settings])
                    } catch { failed = true }
                }
                guard client == currentClient, phase == .ready else { return }
                if archive {
                    do {
                        _ = try await request(["@type":"addChatToList","chat_id":id,"chat_list":["@type":"chatListArchive"]])
                    } catch { failed = true }
                }
            }
            guard client == currentClient, phase == .ready else { return }
            if failed { chatSettingsNotice = "Telegram chat settings failed" }
            else if !channelFound { chatSettingsNotice = "Telegram bot settings only" }
            else { chatSettingsNotice = "Telegram chat settings applied" }
        }
    }

    func choose(_ choice: TelegramMusicChoice) {
        guard phase == .ready, !busy, downloading == nil, choices.contains(choice), chatID == choice.chatID else { return }
        busy = true; error = nil; choices = []
        let current = generation
        Task {
            do {
                let reply = try await request(["@type":"getCallbackQueryAnswer","chat_id":choice.chatID,"message_id":choice.messageID,
                    "payload":["@type":"callbackQueryPayloadData","data":choice.data]])
                guard current == generation else { return }
                if let message = reply["text"] as? String, !message.isEmpty { note = String(message.prefix(600)) }
                if busy { armWait(current) }
            } catch { if current == generation { busy = false; report(error) } }
        }
    }
    func download(_ track: TelegramMusicTrack) async throws -> URL {
        guard phase == .ready, !busy, downloading == nil, tracks.contains(track), chatID == track.chatID else {
            throw TelegramMusicError.notReady
        }
        guard track.size > 0, track.size <= Self.maxBytes else { throw TelegramMusicError.tooLarge }
        downloading = track.fileID; downloadProgress = 0; error = nil
        defer { downloading = nil; downloadProgress = nil }
        let properties = try await request(["@type":"getMessageProperties","chat_id":track.chatID,"message_id":track.messageID])
        guard properties["can_be_saved"] as? Bool == true,
              properties["has_protected_content_by_other_user"] as? Bool != true else { throw TelegramMusicError.protectedAudio }
        let file = try await request(["@type":"downloadFile","file_id":track.fileID,"priority":16,"offset":0,"limit":0,"synchronous":true],timeout:180)
        guard let local = file["local"] as? JSON, local["is_downloading_completed"] as? Bool == true,
              let path = local["path"] as? String, !path.isEmpty else { throw TelegramMusicError.invalidReply }
        let url = URL(fileURLWithPath:path).resolvingSymlinksInPath()
        let folder = try sessionDirectory().resolvingSymlinksInPath()
        guard url.path.hasPrefix(folder.path + "/"),
              let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,
              size > 0, Int64(size) <= Self.maxBytes else { throw TelegramMusicError.invalidReply }
        return url
    }
    func cancelDownload() {
        if let downloading { run(["@type":"cancelDownloadFile","file_id":downloading,"only_if_pending":false]) }
    }
}

extension TelegramMusicSession {
    /// Wave takes a separate lease, without touching search text, bot messages,
    /// UI results or inline selections. If manual search starts, it takes priority.
    /// Reopen the existing local account only. Never call prepareAccess from
    /// Wave: the manual catalog's verification sends /start to the music bot.
    private func restoreWaveAccount() async throws {
        guard WaveTelegram.isEnabled else { throw TelegramMusicError.notReady }
        if phase == .setup { restore() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        while phase == .starting, ContinuousClock.now < deadline {
            try Task.checkCancellation()
            guard WaveTelegram.isEnabled else { throw TelegramMusicError.notReady }
            try await Task.sleep(nanoseconds: 120_000_000)
        }
        guard phase == .ready else { throw TelegramMusicError.notReady }
    }

    /// The catalog's fresh-session .idle means its outbound bot probe has not
    /// run. Reading already received, saveable history doesn't invoke the bot.
    /// Known closed/pending gates still take priority. For idle sessions we
    /// additionally check the newest relevant incoming bot access signal.
    private var mayReadWaveHistory: Bool { access == .open || access == .idle }

    private func beginWaveOperation() throws -> (token: UUID, revision: UUID) {
        guard WaveTelegram.isEnabled, waveOperation == nil, phase == .ready, mayReadWaveHistory,
              !busy, !awaitingInlineReply, downloading == nil else { throw TelegramMusicError.notReady }
        try Task.checkCancellation()
        let token = UUID()
        waveOperation = token
        return (token, generation)
    }

    private func checkWaveOperation(_ token: UUID, _ revision: UUID, file: Int32? = nil) throws {
        try Task.checkCancellation()
        guard WaveTelegram.isEnabled, waveOperation == token, generation == revision,
              phase == .ready, mayReadWaveHistory, !busy, !awaitingInlineReply,
              downloading == file else { throw TelegramMusicError.notReady }
    }

    private func waveBot(_ token: UUID, _ revision: UUID) async throws -> (chat: Int64, sender: Int64) {
        try checkWaveOperation(token, revision)
        let chat = try await request(["@type":"searchPublicChat", "username":Self.provider], timeout: 8)
        try checkWaveOperation(token, revision)
        guard let id = TelegramMusicResults.int(chat["id"]),
              let type = chat["type"] as? JSON, TelegramMusicResults.type(type) == "chatTypePrivate",
              let userID = TelegramMusicResults.int(type["user_id"]) else { throw TelegramMusicError.invalidBot }
        let user = try await request(["@type":"getUser", "user_id":userID], timeout: 8)
        try checkWaveOperation(token, revision)
        guard TelegramMusicResults.type(user["type"] as? JSON) == "userTypeBot" else {
            throw TelegramMusicError.invalidBot
        }
        return (id, userID)
    }

    private func waveTrack(_ message: JSON, chat: Int64, sender: Int64) -> TelegramMusicTrack? {
        // Incoming messages must be from the verified bot. A previous outgoing
        // inline audio message also counts if TDLib attributes it to that bot.
        let isBotAudio = TelegramMusicResults.accepts(message, chatID: chat, senderID: sender, after: 0)
            || (message["is_outgoing"] as? Bool == true
                && TelegramMusicResults.int(message["chat_id"]) == chat
                && TelegramMusicResults.int(message["via_bot_user_id"]) == sender)
        guard isBotAudio, let track = TelegramMusicResults.track(message), track.messageID > 0,
              track.size >= 0, track.size <= Self.maxBytes else { return nil }
        return track
    }

    private func canSaveWaveTrack(_ track: TelegramMusicTrack) async throws -> Bool {
        let properties = try await request(["@type":"getMessageProperties", "chat_id":track.chatID,
                                            "message_id":track.messageID], timeout: 4)
        return properties["can_be_saved"] as? Bool == true
            && properties["has_protected_content_by_other_user"] as? Bool != true
    }


    // Share the existing manual transport without mutating manual search UI.
    // These callbacks link a temporary TDLib ID to its exact committed ID.
    private func captureWaveInlineSend(_ update: JSON, failed: Bool) {
        guard let cid = waveInlineChat, let previous = TelegramMusicResults.int(update["old_message_id"]),
              let message = update["message"] as? JSON,
              TelegramMusicResults.int(message["chat_id"]) == cid,
              message["is_outgoing"] as? Bool == true else { return }
        if failed {
            if waveInlineFailed.count < 16 { waveInlineFailed.insert(previous) }
        } else if waveInlineSent.count < 16 {
            waveInlineSent[previous] = message
        }
    }

    private func checkAutomaticWave(_ token: UUID, _ revision: UUID) throws {
        try checkWaveOperation(token, revision)
        guard WaveTelegram.isAutomaticEnabled else { throw TelegramMusicError.notReady }
        if let stop = waveFloodUntil, stop > ContinuousClock.now {
            throw TelegramMusicError.server(429, nil)
        }
    }

    private func throttleWave(_ error: Error) {
        guard let fault = error as? TelegramMusicError, case .server(let code, let label) = fault,
              code == 429 || label?.contains("FLOOD") == true else { return }
        // Never retry around an upstream flood gate.
        waveFloodUntil = ContinuousClock.now.advanced(by: .seconds(900))
    }

    private func automaticWaveItems(_ query: String, bot: (chat: Int64, sender: Int64),
                                     token: UUID, revision: UUID) async throws -> [TelegramInlineMusicItem] {
        try checkAutomaticWave(token, revision)
        if let next = waveNextQuery, next > ContinuousClock.now {
            try await ContinuousClock().sleep(until: next)
        }
        try checkAutomaticWave(token, revision)
        waveNextQuery = ContinuousClock.now.advanced(by: .seconds(2))
        let result = try await request(["@type":"getInlineQueryResults", "bot_user_id":bot.sender,
                                        "chat_id":bot.chat, "query":query, "offset":""], timeout: 12)
        try checkAutomaticWave(token, revision)
        guard TelegramMusicResults.type(result) == "inlineQueryResults" else { throw TelegramMusicError.invalidReply }
        return TelegramMusicResults.inlineItems(result)
    }

    func waveSuggest(_ query: String) async throws -> [WaveTelegramSuggestion] {
        guard WaveTelegram.isAutomaticEnabled,
              let term = TelegramMusicResults.waveQuery(query) else { throw TelegramMusicError.notReady }
        try await restoreWaveAccount()
        let (token, revision) = try beginWaveOperation()
        defer { waveOperation = nil }
        do {
            let bot = try await waveBot(token, revision)
            let items = try await automaticWaveItems(term, bot: bot, token: token, revision: revision)
            var seen = Set<String>()
            return items.compactMap(TelegramMusicResults.waveSuggestion).filter { row in
                let id = TelegramMusicResults.normalized(row.artist) + "|" + TelegramMusicResults.normalized(row.title)
                return seen.insert(id).inserted && (row.duration.map { (30...600).contains($0) } ?? true)
            }.prefix(16).map { $0 }
        } catch { throttleWave(error); throw error }
    }

    func waveResolve(_ target: WaveTelegramSuggestion) async throws -> TelegramMusicTrack {
        guard WaveTelegram.isAutomaticEnabled,
              let term = TelegramMusicResults.waveQuery(target.title + " " + target.artist),
              !TelegramMusicResults.normalized(target.artist).isEmpty,
              !TelegramMusicResults.normalized(target.title).isEmpty else { throw TelegramMusicError.notReady }
        try await restoreWaveAccount()
        let (token, revision) = try beginWaveOperation()
        defer {
            waveOperation = nil
            waveInlineChat = nil
            waveInlineSent.removeAll()
            waveInlineFailed.removeAll()
        }
        do {
            let bot = try await waveBot(token, revision)
            // Submit the exact recommended recording title to the verified bot,
            // then send only a matching selection using the same API as manual search.
            let rows = try await automaticWaveItems(term, bot: bot, token: token, revision: revision)
            let artist = TelegramMusicResults.normalized(target.artist)
            let title = TelegramMusicResults.normalized(target.title)
            guard let item = TelegramMusicResults.bestWaveItem(rows, target: target) else {
                throw TelegramMusicError.invalidReply
            }

            let chat = try await request(["@type":"getChat", "chat_id":bot.chat], timeout: 8)
            try checkAutomaticWave(token, revision)
            let last = chat["last_message"] as? JSON
            if let last, TelegramMusicResults.accepts(last, chatID:bot.chat, senderID:bot.sender, after:0),
               TelegramMusicResults.requiresSubscription(last) {
                access = .required
                throw TelegramMusicError.channelVerification
            }
            let baseline = TelegramMusicResults.int(last?["id"]) ?? 0
            let key = String(bot.chat) + "|" + artist + "|" + title
            let now = ContinuousClock.now
            waveLastTitleRequests = waveLastTitleRequests.filter { $0.value.duration(to: now) < .seconds(600) }
            guard waveLastTitleRequests[key] == nil, waveLastTitleRequests.count < 12 else {
                throw TelegramMusicError.waveRequestDeferred
            }
            // Reserve before send: a local timeout must not make us duplicate a received request.
            waveLastTitleRequests[key] = now
            waveInlineChat = bot.chat
            let sent = try await request(["@type":"sendInlineQueryResultMessage", "chat_id":bot.chat,
                                          "query_id":String(item.queryID), "result_id":item.resultID,
                                          "hide_via_bot":false], timeout: 12)
            try checkAutomaticWave(token, revision)
            guard TelegramMusicResults.int(sent["chat_id"]) == bot.chat,
                  sent["is_outgoing"] as? Bool == true,
                  let returnedID = TelegramMusicResults.int(sent["id"]), returnedID != 0 else {
                throw TelegramMusicError.invalidReply
            }
            let pending = TelegramMusicResults.type(sent["sending_state"] as? JSON) == "messageSendingStatePending"
            let sentState = TelegramMusicResults.type(sent["sending_state"] as? JSON)
            guard pending || sentState.isEmpty else { throw TelegramMusicError.invalidReply }
            let deadline = ContinuousClock.now.advanced(by: .seconds(40))
            var confirmed: JSON? = pending ? nil : sent
            while ContinuousClock.now < deadline {
                try checkAutomaticWave(token, revision)
                if confirmed == nil {
                    if waveInlineFailed.contains(returnedID) { throw TelegramMusicError.invalidReply }
                    confirmed = waveInlineSent[returnedID]
                    if confirmed == nil {
                        try await Task.sleep(nanoseconds: 300_000_000)
                        continue
                    }
                }
                guard let confirmed,
                      let sentID = TelegramMusicResults.int(confirmed["id"]), sentID > baseline,
                      TelegramMusicResults.int(confirmed["chat_id"]) == bot.chat,
                      confirmed["is_outgoing"] as? Bool == true else { throw TelegramMusicError.invalidReply }

                // Read the committed message directly: history can be short
                // or paged and need not include an edited outgoing result.
                var outgoing = confirmed
                let directBudget = deadline - ContinuousClock.now
                if directBudget >= .seconds(1) {
                    do {
                        outgoing = try await request(["@type":"getMessage", "chat_id":bot.chat, "message_id":sentID],
                                                     timeout: UInt64(min(4, directBudget.components.seconds)))
                    } catch let error as TelegramMusicError {
                        throttleWave(error)
                    }
                    try checkAutomaticWave(token, revision)
                }
                if let track = TelegramMusicResults.waveReply(outgoing, chatID: bot.chat, botID: bot.sender,
                                                              sentID: sentID, permitUnthreaded: false, target: target) {
                    if try await canSaveWaveTrack(track) {
                        try checkAutomaticWave(token, revision)
                        return track
                    }
                    throw TelegramMusicError.protectedAudio
                }
                // Bot can edit the outgoing result or reply with an audio message.
                // Query history only while this request still owns the Wave lease.
                let historyBudget = deadline - ContinuousClock.now
                guard historyBudget >= .seconds(1) else { break }
                let history = try await request(["@type":"getChatHistory", "chat_id":bot.chat,
                                                "from_message_id":0,"offset":0,"limit":18,"only_local":false],
                                               timeout: UInt64(min(8, historyBudget.components.seconds)))
                try checkAutomaticWave(token, revision)
                guard let messages = history["messages"] as? [JSON] else { throw TelegramMusicError.invalidReply }
                let laterOutgoing = messages.contains {
                    TelegramMusicResults.int($0["chat_id"]) == bot.chat && $0["is_outgoing"] as? Bool == true
                       && (TelegramMusicResults.int($0["id"]) ?? 0) > sentID
                }
                for message in messages {
                    if TelegramMusicResults.accepts(message, chatID:bot.chat, senderID:bot.sender, after:sentID),
                       TelegramMusicResults.requiresSubscription(message) {
                        access = .required
                        throw TelegramMusicError.channelVerification
                    }
                    guard let track = TelegramMusicResults.waveReply(message, chatID: bot.chat, botID: bot.sender,
                                                                     sentID: sentID, permitUnthreaded: !laterOutgoing,
                                                                     target: target) else { continue }
                    let maySave = try await canSaveWaveTrack(track)
                    try checkAutomaticWave(token, revision)
                    guard maySave else { throw TelegramMusicError.protectedAudio }
                    return track
                }
                try await Task.sleep(nanoseconds: 2_500_000_000)
            }
            throw TelegramMusicError.timeout
        } catch { throttleWave(error); throw error }
    }

    func waveSearch(terms: [String], excluding: Set<String> = []) async throws -> [TelegramMusicTrack] {
        try await restoreWaveAccount()
        let (token, revision) = try beginWaveOperation()
        defer { waveOperation = nil }
        let bot = try await waveBot(token, revision)
        // Keep the entire query on the phone and read only this one verified
        // private bot chat. The first history call sometimes returns one row.
        var candidates: [TelegramMusicTrack] = []
        var cursor: Int64 = 0
        var sawAccessSignal = false
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        for _ in 0..<4 {
            try checkWaveOperation(token, revision)
            guard ContinuousClock.now < deadline else { break }
            let result = try await request(["@type":"getChatHistory", "chat_id":bot.chat,
                                            "from_message_id":cursor, "offset":0, "limit":32,
                                            "only_local":false], timeout: 6)
            try checkWaveOperation(token, revision)
            guard let page = result["messages"] as? [JSON] else { throw TelegramMusicError.invalidReply }
            let rows = Array(page.prefix(32))
            for message in rows {
                if !sawAccessSignal,
                   TelegramMusicResults.accepts(message, chatID:bot.chat, senderID:bot.sender, after:0) {
                    if TelegramMusicResults.requiresSubscription(message) { throw TelegramMusicError.channelVerification }
                    sawAccessSignal = TelegramMusicResults.providerReady(message)
                }
                if let track = waveTrack(message, chat: bot.chat, sender: bot.sender),
                   !excluding.contains(WaveRanking.identity(title: track.title, artist: track.artist)),
                   !excluding.contains("telegram:" + track.id) {
                    candidates.append(track)
                }
            }
            guard candidates.count < 24,
                  let older = TelegramMusicResults.nextHistoryCursor(rows, current:cursor, chat:bot.chat) else { break }
            cursor = older
        }
        // Read-only history is a different operation from invoking a new bot
        // result: no subscription probe, no private search terms leave the app.
        var matches: [TelegramMusicTrack] = []
        var unknownRights = false
        let propertiesDeadline = ContinuousClock.now.advanced(by: .seconds(8))
        for track in TelegramMusicResults.waveHistoryOrder(candidates, terms:terms).prefix(16) {
            guard ContinuousClock.now < propertiesDeadline, matches.count < 12 else { break }
            try checkWaveOperation(token, revision)
            do { if try await canSaveWaveTrack(track) { matches.append(track) } }
            catch { unknownRights = true }
            try checkWaveOperation(token, revision)
        }
        if matches.isEmpty && unknownRights { throw TelegramMusicError.notReady }
        return matches
    }

    func waveDownload(_ track: TelegramMusicTrack, maximumBytes: Int64,
                      progress: @escaping @MainActor (WaveTrackProgress.Stage, Double?) -> Void) async throws -> (audio: URL, cover: Data?) {
        let ceiling = min(Self.maxBytes, maximumBytes)
        guard ceiling > 0, track.size <= ceiling else { throw TelegramMusicError.tooLarge }
        let (token, revision) = try beginWaveOperation()
        defer { waveOperation = nil }
        let bot = try await waveBot(token, revision)
        guard track.chatID == bot.chat, track.messageID > 0 else { throw TelegramMusicError.invalidReply }
        let message = try await request(["@type":"getMessage", "chat_id":bot.chat,
                                         "message_id":track.messageID], timeout: 8)
        try checkWaveOperation(token, revision)
        guard let actual = waveTrack(message, chat: bot.chat, sender: bot.sender), track.isSameRecording(as: actual) else {
            throw TelegramMusicError.invalidReply
        }
        guard actual.size <= ceiling else { throw TelegramMusicError.tooLarge }
        let allowed = try await canSaveWaveTrack(actual)
        try checkWaveOperation(token, revision)
        guard allowed else { throw TelegramMusicError.protectedAudio }

        // Reuse the existing download gate and size enforcement without changing
        // the manual Telegram search state or showing its progress UI.
        let id = actual.fileID
        downloading = id
        waveDownloadFile = id
        waveByteLimit = ceiling
        progress(.download, nil)
        waveFileUpdate = { received, total in
            progress(.download, WaveTrackProgress.byteFraction(received: received, total: total))
        }
        defer { downloading = nil; waveDownloadFile = nil; waveByteLimit = nil; waveFileUpdate = nil }
        // Never evict a byte that existed before this Wave request. If TDLib
        // does not confirm the prior state we leave its managed cache alone.
        let prior = try? await request(["@type":"getFile", "file_id":id], timeout: 4)
        let priorLocal = prior?["local"] as? JSON
        let startedEmpty = priorLocal?["is_downloading_completed"] as? Bool == false
            && priorLocal?["is_downloading_active"] as? Bool == false
            && priorLocal?["path"] as? String == ""
            && TelegramMusicResults.int(priorLocal?["downloaded_size"]) == 0
        try checkWaveOperation(token, revision, file: id)
        let file = try await withTaskCancellationHandler(operation: {
            try checkWaveOperation(token, revision, file: id)
            return try await request(["@type":"downloadFile", "file_id":id,"priority":16,
                                      "offset":0, "limit":ceiling, "synchronous":true], timeout: 180)
        }, onCancel: { [weak self] in
            Task { @MainActor in
                guard let self, self.waveOperation == token, self.waveDownloadFile == id else { return }
                _ = try? await self.request(["@type":"cancelDownloadFile", "file_id":id,
                                            "only_if_pending":false], timeout: 8)
            }
        })
        try checkWaveOperation(token, revision, file: id)
        guard let local = file["local"] as? JSON,
              local["is_downloading_completed"] as? Bool == true,
              let path = local["path"] as? String, !path.isEmpty else {
            // A partial prefix at the byte ceiling is not a complete audio file.
            if startedEmpty, let partial = file["local"] as? JSON,
               partial["can_be_deleted"] as? Bool == true,
               partial["is_downloading_active"] as? Bool == false {
                _ = try? await request(["@type":"deleteFile", "file_id":id], timeout:4)
            }
            throw TelegramMusicError.invalidReply
        }
        let url = URL(fileURLWithPath:path).resolvingSymlinksInPath()
        let folder = try sessionDirectory().resolvingSymlinksInPath()
        guard url.path.hasPrefix(folder.path + "/") else { throw TelegramMusicError.invalidReply }
        let attributes = try url.resourceValues(forKeys:[.fileSizeKey, .isRegularFileKey])
        guard attributes.isRegularFile == true, let size = attributes.fileSize,
              TelegramMusicResults.completeWaveSize(Int64(size),
                  exact: TelegramMusicResults.int(file["size"]), ceiling: ceiling) else {
            throw TelegramMusicError.invalidReply
        }
        waveFileUpdate = nil
        progress(.verify, nil)
        let staged = try await WaveTelegram.stage(url, metadataExtension: actual.fileExtension)
        do {
            try checkWaveOperation(token, revision, file: id)
            if startedEmpty, local["can_be_deleted"] as? Bool == true {
                // This TDLib method clears its local cache entry only; it
                // doesn't delete or alter Telegram messages or cloud files.
                _ = try? await request(["@type":"deleteFile", "file_id":id], timeout: 4)
            }
            try checkWaveOperation(token, revision, file: id)
            let coverLimit = min(Int64(4 * 1024 * 1024), ceiling - Int64(size))
            var cover: Data?
            if coverLimit > 0, WaveTelegram.isAutomaticEnabled {
                if let coverID = TelegramMusicResults.audioCover(message), coverID != id {
                    cover = await waveCover(coverID, token: token, limit: coverLimit, folder: folder)
                } else if let coverID = try? await waveReplyCover(actual, botID: bot.sender,
                                                                  token: token, revision: revision), coverID != id {
                    cover = await waveCover(coverID, token: token, limit: coverLimit, folder: folder)
                }
            }
            try checkWaveOperation(token, revision, file: id)
            return (staged, cover)
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
    }

    private func waveReplyCover(_ track: TelegramMusicTrack, botID: Int64,
                                token: UUID, revision: UUID) async throws -> Int32? {
        try checkWaveOperation(token, revision, file: track.fileID)
        guard WaveTelegram.isAutomaticEnabled else { return nil }
        // A single short lookup, never poll or send to the bot for artwork.
        let history = try await request(["@type":"getChatHistory", "chat_id":track.chatID,
                                         "from_message_id":0, "offset":0, "limit":8,
                                         "only_local":false], timeout: 3)
        try checkWaveOperation(token, revision, file: track.fileID)
        guard WaveTelegram.isAutomaticEnabled, let rows = history["messages"] as? [JSON] else { return nil }
        let matches = rows.prefix(8).compactMap { row -> (Int64, Int32)? in
            guard let messageID = TelegramMusicResults.int(row["id"]),
                  let coverID = TelegramMusicResults.wavePhotoCover(row, track: track, botID: botID)
            else { return nil }
            return (messageID, coverID)
        }
        guard matches.count == 1, let (messageID, coverID) = matches.first else { return nil }
        let properties = try await request(["@type":"getMessageProperties", "chat_id":track.chatID,
                                            "message_id":messageID], timeout: 3)
        try checkWaveOperation(token, revision, file: track.fileID)
        guard WaveTelegram.isAutomaticEnabled, properties["can_be_saved"] as? Bool == true,
              properties["has_protected_content_by_other_user"] as? Bool != true else { return nil }
        return coverID
    }

    private func waveCover(_ id: Int32, token: UUID, limit: Int64, folder: URL) async -> Data? {
        // This is the thumbnail attached to the already verified audio
        // message, not a separate bot request or an unassociated image.
        let result: JSON?
        do {
            result = try await withTaskCancellationHandler(operation: {
                try Task.checkCancellation()
                return try await request(["@type":"downloadFile", "file_id":id, "priority":8,
                                          "offset":0, "limit":limit, "synchronous":true], timeout: 5)
            }, onCancel: { [weak self] in
                Task { @MainActor in
                    guard let self, self.waveOperation == token else { return }
                    _ = try? await self.request(["@type":"cancelDownloadFile", "file_id":id,
                                                "only_if_pending":false], timeout: 4)
                }
            })
        } catch {
            if !Task.isCancelled {
                _ = try? await request(["@type":"cancelDownloadFile", "file_id":id,
                                        "only_if_pending":false], timeout: 3)
            }
            return nil
        }
        guard !Task.isCancelled, WaveTelegram.isAutomaticEnabled,
              TelegramMusicResults.int(result?["id"]) == Int64(id),
              let local = result?["local"] as? JSON,
              local["is_downloading_completed"] as? Bool == true,
              let path = local["path"] as? String, !path.isEmpty else { return nil }
        return await Task.detached(priority: .utility) {
            let url = URL(fileURLWithPath:path).resolvingSymlinksInPath()
            guard url.path.hasPrefix(folder.path + "/"),
                  let info = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  info.isRegularFile == true, let size = info.fileSize, size > 0, size <= limit,
                  let handle = try? FileHandle(forReadingFrom: url) else { return nil as Data? }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: Int(limit) + 1),
                  !data.isEmpty, data.count <= limit else { return nil }
            return data
        }.value
    }
}

// Album search and Spotify use the same verified keyboard. Keep the bot
// conversation separate from regular single-track results and from Wave.
extension TelegramMusicSession {
    private func checkCollection(_ revision: UUID) throws {
        try Task.checkCancellation()
        guard generation == revision, phase == .ready, access == .open else { throw CancellationError() }
    }

    private func collectionBot(_ revision: UUID) async throws -> (Int64, Int64) {
        let chat = try await request(["@type":"searchPublicChat","username":Self.provider], timeout:12)
        try checkCollection(revision)
        guard let cid = TelegramMusicResults.int(chat["id"]),
              let type = chat["type"] as? JSON, TelegramMusicResults.type(type) == "chatTypePrivate",
              let uid = TelegramMusicResults.int(type["user_id"]) else { throw TelegramMusicError.invalidBot }
        let user = try await request(["@type":"getUser","user_id":uid], timeout:12)
        try checkCollection(revision)
        guard TelegramMusicResults.type(user["type"] as? JSON) == "userTypeBot" else { throw TelegramMusicError.invalidBot }
        return (cid, uid)
    }

    private func reconcileAlbumHistory(_ chat: Int64, revision: UUID) async throws {
        let history = try? await request(["@type":"getChatHistory","chat_id":chat,
            "from_message_id":0,"offset":0,"limit":100,"only_local":false], timeout:6)
        try checkCollection(revision)
        for row in history?["messages"] as? [JSON] ?? [] {
            guard TelegramMusicResults.int(row["chat_id"]) == chat, !(row["sending_state"] is JSON),
                  let id = TelegramMusicResults.int(row["id"]), id > baseline,
                  artistAlbumMessages[id] == nil, artistAlbumMessages.count < albumMessageLimit else { continue }
            // Don't overwrite a live edit received while history was in flight.
            artistAlbumMessages[id] = row
        }
    }

    private func collectionRows(chat: Int64, bot: Int64, sent: Int64) throws -> [JSON] {
        let rows = artistAlbumMessages.keys.sorted().compactMap { artistAlbumMessages[$0] }
        for row in rows where (TelegramMusicResults.int(row["id"]) ?? 0) > sent {
            // Unthreaded audio becomes ambiguous as soon as another request appears.
            if row["is_outgoing"] as? Bool == true { throw CancellationError() }
            if TelegramMusicResults.accepts(row, chatID: chat, senderID: bot, after: sent),
               TelegramMusicResults.requiresSubscription(row) {
                if let gate = TelegramMusicResults.gate(row) { accessGate = gate; gateURL = gate.url }
                access = .required
                throw TelegramMusicError.channelVerification
            }
        }
        return rows
    }

    func returnToInlineResults() {
        guard case .inline = collectionSource, downloading == nil else { return }
        let items = inlineItems, chat = chatID, bot = senderID
        dismissCollection()
        inlineItems = items
        inlineMode = true
        chatID = chat
        senderID = bot
        activeBot = Self.provider
    }

    func dismissCollection() {
        guard collectionSource != nil, downloading == nil else { return }
        clearSearch()
        error = nil
    }

    func previewCollection(_ source: TelegramCollectionSource) {
        guard phase == .ready, access == .open, downloading == nil, !busy else { return }
        var previous: [TelegramInlineMusicItem] = []
        if case .inline(let item, let album) = source {
            guard inlineItems.contains(item), TelegramMusicResults.inlineAlbum(item) == album else { return }
            previous = inlineItems
        }
        clearSearch()
        collectionSource = source
        inlineItems = previous
        inlineMode = !previous.isEmpty
        busy = true
        error = nil
        let revision = generation
        collectionPreview = Task {
            defer {
                if revision == generation {
                    artistAlbumChatID = nil
                    artistAlbumMessages.removeAll()
                    collectionSends.removeAll()
                    busy = false
                    collectionPreview = nil
                }
            }
            do {
                let (chat, bot) = try await collectionBot(revision)
                let currentChat = try await request(["@type":"getChat","chat_id":chat], timeout:10)
                try checkCollection(revision)
                baseline = TelegramMusicResults.int((currentChat["last_message"] as? JSON)?["id"]) ?? 0
                chatID = chat
                senderID = bot
                activeBot = Self.provider
                artistAlbumChatID = chat
                let message: JSON
                switch source {
                case .inline(let item, _):
                    message = try await request(["@type":"sendInlineQueryResultMessage","chat_id":chat,
                        "query_id":String(item.queryID),"result_id":item.resultID,"hide_via_bot":false], timeout:12)
                case .spotify(let link):
                    message = try await request(["@type":"sendMessage","chat_id":chat,
                        "input_message_content":["@type":"inputMessageText",
                            "text":["@type":"formattedText","text":link.url.absoluteString,"entities":[]]]], timeout:12)
                }
                try checkCollection(revision)
                guard let temporary = TelegramMusicResults.int(message["id"]),
                      TelegramMusicResults.int(message["chat_id"]) == chat,
                      message["is_outgoing"] as? Bool == true else { throw TelegramMusicError.invalidReply }
                if !(message["sending_state"] is JSON) {
                    collectionSends[temporary] = temporary
                    if artistAlbumMessages[temporary] == nil { artistAlbumMessages[temporary] = message }
                }
                var listRequested = false
                var nextHistory = ContinuousClock.now.advanced(by: .seconds(2))
                let deadline = ContinuousClock.now.advanced(by: .seconds(35))
                while ContinuousClock.now < deadline {
                    try checkCollection(revision)
                    if ContinuousClock.now >= nextHistory {
                        try await reconcileAlbumHistory(chat, revision: revision)
                        nextHistory = ContinuousClock.now.advanced(by: .seconds(7))
                    }
                    if let sent = collectionSends[temporary] {
                        guard sent > baseline else { throw TelegramMusicError.invalidReply }
                        let rows = try collectionRows(chat: chat, bot: bot, sent: sent)
                        if let offer = TelegramCollectionOffer.find(in: rows, source: source, chat: chat, bot: bot, sent: sent) {
                            collectionOffer = offer
                            if let file = offer.card.coverFileID,
                               let props = try? await request(["@type":"getMessageProperties","chat_id":chat,
                                    "message_id":offer.cardID], timeout:6),
                               props["can_be_saved"] as? Bool == true,
                               props["has_protected_content_by_other_user"] as? Bool != true,
                               let data = await downloadCover(file) {
                                let cover = await Task.detached(priority: .utility) { CoverCache.jpeg(data) }.value
                                try checkCollection(revision)
                                collectionCover = cover
                            }
                            return
                        }
                        if !listRequested, let next = TelegramCollectionOffer.find(in: rows, source: source,
                                chat: chat, bot: bot, sent: sent, getAll: false) {
                            listRequested = true
                            try await pressCollectionButton(next, getAll: false, revision: revision)
                        }
                    }
                    try await Task.sleep(nanoseconds: 350_000_000)
                }
                note = "Telegram collection unavailable"
            } catch {
                if revision == generation { report(error) }
            }
        }
    }

    /// Re-read both the card and the keyboard immediately before a click.
    /// Callback data is never synthesized, and a timeout is never auto-retried.
    private func pressCollectionButton(_ offer: TelegramCollectionOffer, getAll: Bool, revision: UUID) async throws {
        var fresh: [JSON] = []
        for id in Set([offer.cardID, offer.choice.messageID]) {
            fresh.append(try await request(["@type":"getMessage","chat_id":offer.chat,"message_id":id], timeout:8))
            try checkCollection(revision)
        }
        guard let current = TelegramCollectionOffer.find(in: fresh, source: offer.source, chat: offer.chat,
            bot: offer.bot, sent: offer.requestID, getAll: getAll), offer.isSameAction(as: current)
        else { throw TelegramMusicError.invalidReply }
        do {
            _ = try await request(["@type":"getCallbackQueryAnswer","chat_id":offer.chat,
                "message_id":offer.choice.messageID,
                "payload":["@type":"callbackQueryPayloadData","data":offer.choice.data]], timeout:12)
        } catch TelegramMusicError.timeout {
            // Look for the result even if the answer was lost.
        }
        try checkCollection(revision)
    }

    func collectAudio(_ offer: TelegramCollectionOffer,
                      received: ([TelegramMusicTrack]) -> Void) async throws -> [TelegramMusicTrack] {
        guard phase == .ready, access == .open, !busy, downloading == nil,
              offer == collectionOffer, chatID == offer.chat, senderID == offer.bot else { throw TelegramMusicError.notReady }
        let revision = generation
        busy = true
        artistAlbumChatID = offer.chat
        artistAlbumMessages.removeAll()
        defer {
            if revision == generation {
                artistAlbumChatID = nil
                artistAlbumMessages.removeAll()
                busy = false
            }
        }
        let current = try await request(["@type":"getChat","chat_id":offer.chat], timeout:10)
        try checkCollection(revision)
        let last = current["last_message"] as? JSON
        if let last, last["is_outgoing"] as? Bool == true,
           (TelegramMusicResults.int(last["id"]) ?? 0) > offer.requestID { throw CancellationError() }
        baseline = max(offer.choice.messageID, TelegramMusicResults.int(last?["id"]) ?? 0)
        try await pressCollectionButton(offer, getAll: true, revision: revision)
        var nextHistory = ContinuousClock.now.advanced(by: .seconds(3))
        var deadline = ContinuousClock.now.advanced(by: .seconds(120))
        var audio: [TelegramMusicTrack] = []
        var lastSize = -1
        while ContinuousClock.now < deadline {
            try checkCollection(revision)
            let refresh = ContinuousClock.now >= nextHistory
            if refresh {
                try await reconcileAlbumHistory(offer.chat, revision: revision)
                nextHistory = ContinuousClock.now.advanced(by: .seconds(9))
            }
            if refresh || artistAlbumMessages.count != lastSize {
                lastSize = artistAlbumMessages.count
                let rows = try collectionRows(chat: offer.chat, bot: offer.bot, sent: offer.requestID)
                let batch = offer.batch(rows, after: baseline)
                if audio != batch.tracks {
                    audio = batch.tracks
                    received(audio)
                    deadline = ContinuousClock.now.advanced(by: .seconds(90))
                }
                if batch.finished {
                    if audio.count < offer.card.count {
                        // A threaded Finished update can overtake some of the audio messages.
                        try await reconcileAlbumHistory(offer.chat, revision: revision)
                        let finalRows = try collectionRows(chat: offer.chat, bot: offer.bot, sent: offer.requestID)
                        audio = offer.batch(finalRows, after: baseline).tracks
                        received(audio)
                    }
                    break
                }
            }
            try await Task.sleep(nanoseconds: 450_000_000)
        }
        try checkCollection(revision)
        guard !audio.isEmpty else { throw TelegramMusicError.invalidReply }
        tracks = audio
        return audio
    }
}
