import AuthenticationServices
import CryptoKit
import Security
import UIKit

struct CloudCredentials: Codable {
    var login = ""
    var secret: String
    var refresh: String?
    var expires: Date?
    var write = false
    var endpoint: String?
    // Provider identity is a Keychain-only binding. It must survive token rotation.
    var subject: String?
    var valid: Bool { expires.map { $0.timeIntervalSinceNow > 90 } ?? true }
}

/// A portable UUID is a reference, never a credential. Bookmarks have their own
/// namespace, scoped to the slot that acquired access through the document picker.
struct CloudVault {
    let service: String
    let id: UUID
    init(_ account: CloudAccount, folder: UUID? = nil) {
        let prefix = "com.byterbrod.magictiles.cloud." + account.kind.rawValue
        service = folder == nil ? prefix : prefix + ".folder." + account.id.uuidString
        id = folder ?? account.id
    }
    private var query: [String:Any] {
        [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:service,
         kSecAttrAccount as String:id.uuidString]
    }
    func save(_ data: Data) throws {
        let q = query
        let attrs: [String:Any] = [kSecValueData as String:data, kSecAttrAccessible as String:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let result = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
        let status = result == errSecItemNotFound ?
            SecItemAdd(q.merging(attrs) { _, value in value } as CFDictionary, nil) : result
        guard status == errSecSuccess else {
            #if targetEnvironment(simulator)
            NSLog("Cloud Keychain write OSStatus %d", status)
            #endif
            throw CloudError.login
        }
    }
    func read() throws -> Data {
        guard let data = try readIfPresent() else { throw CloudError.login }
        return data
    }
    func readIfPresent() throws -> Data? {
        var q = query
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw CloudError.login }
        return data
    }
    func remove() { SecItemDelete(query as CFDictionary) }
}

struct CloudOAuth {
    let client: String, redirect: String, authorize: String, token: String, scopes: String
    let extra: [String:String]
    let kind: CloudKind
    init(_ kind: CloudKind, write: Bool) throws {
        self.kind = kind
        let prefix: String
        switch kind {
        case .google:
            prefix = "Google"
            authorize = "https://accounts.google.com/o/oauth2/v2/auth"
            token = "https://oauth2.googleapis.com/token"
            scopes = "https://www.googleapis.com/auth/drive.readonly" + (write ? " https://www.googleapis.com/auth/drive.file" : "")
            extra = ["access_type":"offline","prompt":"consent select_account"]
        case .dropbox:
            prefix = "Dropbox"
            authorize = "https://www.dropbox.com/oauth2/authorize"
            token = "https://api.dropboxapi.com/oauth2/token"
            scopes = "files.metadata.read files.content.read" + (write ? " files.content.write" : "")
            extra = ["token_access_type":"offline","force_reauthentication":"true"]
        case .microsoft:
            prefix = "Microsoft"
            let authority = try Self.microsoftAuthority(Bundle.main.object(forInfoDictionaryKey:"CloudMicrosoftTenant") as? String)
            authorize = authority + "/authorize"
            token = authority + "/token"
            scopes = write ? "offline_access Files.ReadWrite" : "offline_access Files.Read"
            extra = ["prompt":"select_account"]
        case .yandex:
            prefix = "Yandex"
            authorize = "https://oauth.yandex.ru/authorize"
            token = "https://oauth.yandex.ru/token"
            scopes = "cloud_api:disk.read" + (write ? " cloud_api:disk.write" : "")
            extra = ["force_confirm":"yes"]
        default: throw CloudError.configuration
        }
        guard let id = Bundle.main.object(forInfoDictionaryKey:"Cloud\(prefix)ClientID") as? String,
              !id.isEmpty else { throw CloudError.configuration }
        client = id
        let urlTypes = Bundle.main.object(forInfoDictionaryKey:"CFBundleURLTypes") as? [[String:Any]] ?? []
        redirect = try Self.nativeRedirect(kind:kind,client:id,urlTypes:urlTypes)
    }

    /// Entra rejects /common for a single-tenant app. The build chooses an audience,
    /// never a custom host, so both PKCE exchange and refresh use the same authority.
    static func microsoftAuthority(_ configuredTenant: String?) throws -> String {
        let tenant = configuredTenant?.lowercased() ?? "common"
        guard ["common","organizations","consumers"].contains(tenant) || UUID(uuidString:tenant) != nil
        else { throw CloudError.configuration }
        return "https://login.microsoftonline.com/" + tenant + "/oauth2/v2.0"
    }

    static func nativeRedirect(kind: CloudKind, client: String, urlTypes: [[String:Any]]) throws -> String {
        let scheme: String
        let suffix: String
        switch kind {
        case .google:
            guard client.range(of:#"^[a-zA-Z0-9_-]+\.apps\.googleusercontent\.com$"#,
                               options:.regularExpression) != nil else { throw CloudError.configuration }
            scheme = client.split(separator:".").reversed().joined(separator:".")
            suffix = ":/oauthredirect"
        case .microsoft:
            guard UUID(uuidString:client) != nil else { throw CloudError.configuration }
            scheme = "msauth.com.byterbrod.magictiles"
            suffix = "://auth"
        case .dropbox, .yandex:
            scheme = kind == .dropbox ? "magictiles-dropbox" : "magictiles-yandex"
            suffix = "://auth"
        default: throw CloudError.configuration
        }
        let registered = urlTypes.contains { entry in
            (entry["CFBundleURLSchemes"] as? [String])?.contains(scheme) == true
        }
        guard registered else { throw CloudError.configuration }
        return scheme + suffix
    }

    static func form(_ fields: [String:String]) -> String {
        fields.map { $0.key.cloudEncoded + "=" + $0.value.cloudEncoded }.sorted().joined(separator:"&")
    }
    func exchange(_ fields: [String:String], write: Bool) async throws -> CloudCredentials {
        var request = try CloudHTTP.make(token)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField:"Content-Type")
        request.httpBody = Data(Self.form(fields.merging(["client_id":client]) { a,_ in a }).utf8)
        let json: [String:Any]
        if kind == .yandex {
            json = try await YandexTokenResponse.load(request,refresh:fields["grant_type"] == "refresh_token",write:write)
        } else {
            json = try await CloudHTTP.json(request)
        }
        guard let access = json["access_token"] as? String, !access.isEmpty else { throw CloudError.login }
        if kind == .google, let granted = json["scope"] as? String {
            let permissions = Set(granted.split(whereSeparator: { $0.isWhitespace }).map(String.init))
            let required = scopes.split(separator:" ").map(String.init)
            guard permissions.isSuperset(of:required) else { throw CloudError.permission }
        } else if write, let granted = json["scope"] as? String, let required = scopes.split(separator:" ").last.map(String.init) {
            let permissions = granted.split { $0 == " " || $0 == "," }.map(String.init)
            guard permissions.contains(required) || permissions.contains("https://graph.microsoft.com/" + required) else {
                throw CloudError.permission
            }
        }
        var subject = kind == .dropbox ? json["account_id"] as? String : nil
        if fields["grant_type"] == "authorization_code" {
            subject = try await identity(access:access,dropboxID:subject)
        }
        let seconds = (json["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        return CloudCredentials(secret:access, refresh:json["refresh_token"] as? String ?? fields["refresh_token"],
                                expires:Date().addingTimeInterval(seconds), write:write,subject:subject)
    }

    /// The email field is a local label. Bind to a provider-reported principal or
    /// drive instead, using the existing read grant without requesting profile scopes.
    private func identity(access: String, dropboxID: String?) async throws -> String {
        let request: URLRequest
        switch kind {
        case .dropbox:
            guard let dropboxID, !dropboxID.isEmpty else { throw CloudError.login }
            return dropboxID
        case .google:
            request = try CloudHTTP.make("https://www.googleapis.com/drive/v3/about",["fields":"user(permissionId)"])
        case .microsoft:
            request = try CloudHTTP.make("https://graph.microsoft.com/v1.0/me/drive",["$select":"id"])
        case .yandex:
            request = try CloudHTTP.make("https://cloud-api.yandex.net/v1/disk/resources",["path":"disk:/","fields":"resource_id"])
        default: throw CloudError.configuration
        }
        var lookup = request
        lookup.setValue((kind == .yandex ? "OAuth " : "Bearer ") + access,forHTTPHeaderField:"Authorization")
        let data = try await CloudHTTP.json(lookup)
        let subject: String?
        switch kind {
        case .google: subject = (data["user"] as? [String:Any])?["permissionId"] as? String
        case .microsoft: subject = data["id"] as? String
        case .yandex: subject = data["resource_id"] as? String
        default: throw CloudError.configuration
        }
        guard let subject, !subject.isEmpty else { throw CloudError.login }
        return subject
    }
}

@MainActor final class CloudLogin: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private var awaiting: CheckedContinuation<URL,Error>?
    private func finish(_ result: Result<URL,Error>) {
        let continuation = awaiting
        awaiting = nil
        session = nil
        continuation?.resume(with:result)
    }
    private let window: UIWindow
    init(window: UIWindow) { self.window = window }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { window }
    func signIn(_ account: CloudAccount, write: Bool) async throws -> CloudCredentials {
        let config = try CloudOAuth(account.kind, write:write)
        let state = UUID().uuidString
        let verifier = UUID().uuidString + UUID().uuidString
        let challenge = Data(SHA256.hash(data:Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
        let fields = ["client_id":config.client,"redirect_uri":config.redirect,"response_type":"code","state":state,
                      "scope":config.scopes,"code_challenge":challenge,"code_challenge_method":"S256"]
        guard let url = URL(string:config.authorize + "?" + CloudOAuth.form(fields.merging(config.extra) { a,_ in a })),
              let scheme = URL(string:config.redirect)?.scheme else { throw CloudError.configuration }
        let callback: URL = try await withTaskCancellationHandler(operation: {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                awaiting = continuation
                let auth = ASWebAuthenticationSession(url:url,callbackURLScheme:scheme) { callback,error in
                    Task { @MainActor in
                        if let callback { self.finish(.success(callback)) }
                        else { self.finish(.failure(error ?? CloudError.login)) }
                    }
                }
                session = auth
                auth.prefersEphemeralWebBrowserSession = true
                auth.presentationContextProvider = self
                if !auth.start() { finish(.failure(CloudError.login)) }
            }
        }, onCancel: { [weak self] in
            Task { @MainActor in
                self?.session?.cancel()
                self?.finish(.failure(CancellationError()))
            }
        })
        try Task.checkCancellation()
        guard var parts = URLComponents(url:callback,resolvingAgainstBaseURL:false),
              let query = parts.queryItems, parts.fragment == nil else { throw CloudError.login }
        parts.query = nil
        guard parts.string == config.redirect, query.filter({ $0.name == "state" }).map(\.value) == [state],
              query.filter({ $0.name == "code" }).count == 1, let code = query.first(where:{ $0.name == "code" })?.value, !code.isEmpty,
              !query.contains(where:{ $0.name == "error" }) else { throw CloudError.login }
        let credentials = try await config.exchange(["grant_type":"authorization_code","code":code,
                                                       "redirect_uri":config.redirect,"code_verifier":verifier], write:write)
        try Task.checkCancellation()
        return credentials
    }
}

actor CloudAuthManager {
    static let shared = CloudAuthManager()
    private var pending: [UUID:Task<CloudCredentials,Error>] = [:]
    private var epochs: [UUID:UUID] = [:]
    private var probes: [UUID:CloudCredentials] = [:]
    typealias Exchange = @Sendable (CloudKind, String, Bool) async throws -> CloudCredentials
    private let refreshToken: Exchange
    init(exchange: @escaping Exchange = { kind,token,write in
        let config = try CloudOAuth(kind,write:write)
        return try await config.exchange(["grant_type":"refresh_token","refresh_token":token],write:write)
    }) { refreshToken = exchange }
    func clear(_ account: CloudAccount) {
        revoke(account.id)
        CloudVault(account).remove()
        for folder in account.folders where account.kind.system { CloudVault(account,folder:folder.id).remove() }
    }
    private func revoke(_ id: UUID) {
        epochs[id] = UUID()
        pending.removeValue(forKey:id)?.cancel()
    }
    /// Keep a relinked folder's original bookmark until the picker operation succeeds.
    func prepareBookmark(_ url: URL, account: CloudAccount, id: UUID) async throws -> CloudFolder {
        let temporary = UUID()
        let staged = CloudVault(account,folder:temporary)
        defer { staged.remove() }
        let folder = try await SystemDrive.bookmark(url,account:account,id:temporary)
        try Task.checkCancellation()
        try CloudVault(account,folder:id).save(staged.read())
        return CloudFolder(id:id,path:id.uuidString,title:folder.title)
    }

    /// Validate a server login in isolation before committing it to the live slot.
    func checkServer(_ credentials: CloudCredentials, _ account: CloudAccount) async throws {
        guard account.kind.server, credentials.endpoint == account.address else { throw CloudError.address }
        var probe = account
        probe.id = UUID()
        probe.backup = false
        probe.sync = false
        probes[probe.id] = credentials
        defer { probes[probe.id] = nil }
        _ = try await probe.provider().page(probe.root,cursor:nil)
        try Task.checkCancellation()
    }

    func store(_ credentials: CloudCredentials, _ account: CloudAccount) throws {
        try Task.checkCancellation()
        var bound = credentials
        if account.kind.oauth, let data = try CloudVault(account).readIfPresent() {
            let current = try JSONDecoder().decode(CloudCredentials.self,from:data)
            if let subject = current.subject, subject != credentials.subject { throw CloudError.conflict }
            // Google may omit refresh_token on a repeat consent. Keep a working slot
            // renewable, never reusing an old token across identities or grant levels.
            if account.kind == .google, bound.refresh?.isEmpty != false,
               let subject = current.subject, !subject.isEmpty, subject == bound.subject,
               current.write == bound.write, let refresh = current.refresh, !refresh.isEmpty {
                bound.refresh = refresh
            }
        }
        if account.kind.server { _ = try account.endpoint() }
        if account.kind.server || account.kind == .mega { bound.endpoint = account.address }
        try CloudVault(account).save(JSONEncoder().encode(bound))
        revoke(account.id)
    }
    func credentials(_ account: CloudAccount, refresh: Bool = false) async throws -> CloudCredentials {
        guard account.enabled else { throw CloudError.login }
        let id = account.id
        if account.kind.server, let probe = probes[id], probe.endpoint == account.address { return probe }
        let old = try JSONDecoder().decode(CloudCredentials.self,from:CloudVault(account).read())
        if account.kind.server || account.kind == .mega {
            guard old.endpoint == account.address else { throw CloudError.login }
            return old
        }
        if let task = pending[id] { return try await task.value }
        if old.valid && !refresh { return old }
        guard let token = old.refresh else { throw CloudError.login }
        let epoch = epochs[id]
        let task = Task {
            var new = try await refreshToken(account.kind,token,old.write)
            if let subject = old.subject {
                if let returned = new.subject, returned != subject { throw CloudError.conflict }
                new.subject = subject
            }
            try Task.checkCancellation()
            guard epochs[id] == epoch else { throw CloudError.login }
            try CloudVault(account).save(JSONEncoder().encode(new))
            return new
        }
        pending[id] = task
        defer { if epochs[id] == epoch { pending[id] = nil } }
        return try await task.value
    }
}
