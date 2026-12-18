import Foundation

class CloudHTTP: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.httpCookieStorage = nil
        c.urlCredentialStorage = nil
        c.timeoutIntervalForRequest = 30
        c.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration:c, delegate:CloudHTTP(),delegateQueue:nil)
    }()
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let target = request.url, target.scheme == "https", target.host != nil,
              target.user == nil, target.password == nil, target.fragment == nil,
              task.originalRequest?.httpMethod == "GET" else {
            completionHandler(nil); return
        }
        var redirected = request
        if request.url?.host != task.originalRequest?.url?.host || request.url?.port != task.originalRequest?.url?.port {
            redirected = URLRequest(url:target)
            redirected.setValue("identity",forHTTPHeaderField:"Accept-Encoding")
            redirected.allowsCellularAccess = task.originalRequest?.allowsCellularAccess ?? true
            redirected.setValue(task.originalRequest?.value(forHTTPHeaderField:"Range"), forHTTPHeaderField:"Range")
        }
        completionHandler(redirected)
    }

    static func make(_ url: String, _ query: [String:String] = [:]) throws -> URLRequest {
        let suffix = query.isEmpty ? "" : "?" + CloudOAuth.form(query)
        guard let u = URL(string:url + suffix), u.scheme == "https", u.host != nil, u.user == nil,
              u.password == nil, u.fragment == nil else { throw CloudError.address }
        return URLRequest(url:u)
    }
    static func checked(_ response: URLResponse) throws -> HTTPURLResponse {
        guard let response = response as? HTTPURLResponse else { throw CloudError.corrupt }
        guard (200...299).contains(response.statusCode) else { throw CloudError.http(response.statusCode) }
        return response
    }
    static func data(_ request: URLRequest, limit: Int = 32 << 20) async throws -> Data {
        let (url,response) = try await session.download(for:request)
        defer { try? FileManager.default.removeItem(at:url) }
        _ = try checked(response)
        guard let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize, size <= limit else { throw CloudError.tooLarge }
        return try Data(contentsOf:url)
    }
    static func json(_ request: URLRequest) async throws -> [String:Any] {
        let data = try await data(request)
        guard let payload = try JSONSerialization.jsonObject(with:data) as? [String:Any] else { throw CloudError.corrupt }
        return payload
    }
    static func upload(_ url: URL, to request: URLRequest) async throws {
        let (_,response) = try await session.upload(for:request,fromFile:url)
        _ = try checked(response)
    }
}

// A Yandex public client can exchange a PKCE code without an application secret.
// Never log provider response bodies or preserve partial grants as usable sessions.
enum YandexTokenResponse {
    static func load(_ request: URLRequest, refresh: Bool, write: Bool) async throws -> [String:Any] {
        let (file,response) = try await CloudHTTP.session.download(for:request)
        defer { try? FileManager.default.removeItem(at:file) }
        guard let http = response as? HTTPURLResponse else { throw CloudError.corrupt }
        guard http.statusCode == 400 || http.statusCode == 401 || (200...299).contains(http.statusCode)
        else { throw CloudError.http(http.statusCode) }
        guard let length = try file.resourceValues(forKeys:[.fileSizeKey]).fileSize,
              length <= 64 * 1024 else { throw CloudError.tooLarge }
        let bytes = try Data(contentsOf:file)
        return try decode(bytes,status:http.statusCode,refresh:refresh,write:write)
    }

    static func decode(_ bytes: Data, status: Int, refresh: Bool, write: Bool) throws -> [String:Any] {
        let json = (try? JSONSerialization.jsonObject(with:bytes)) as? [String:Any]
        if !(200...299).contains(status) {
            if status == 400 || status == 401, let reason = json?["error"] as? String {
                switch reason {
                case "invalid_grant": throw CloudError.login
                // Some registrations require confidential-client authentication for refresh.
                // Reopen the public sign-in flow; never ship a secret to satisfy that policy.
                case "invalid_client" where refresh: throw CloudError.login
                case "invalid_client", "unauthorized_client": throw CloudError.configuration
                case "invalid_scope": throw (write ? CloudError.permission : CloudError.login)
                default: break
                }
            }
            throw CloudError.http(status)
        }
        guard let json else { throw CloudError.corrupt }
        // Yandex may omit "scope" on a full grant. A present field is authoritative.
        if let scope = json["scope"] {
            guard let text = scope as? String else { throw CloudError.corrupt }
            let rights = Set(text.split(whereSeparator:{ $0.isWhitespace }).map(String.init))
            guard rights.contains("cloud_api:disk.read") else { throw CloudError.login }
            guard !write || rights.contains("cloud_api:disk.write") else { throw CloudError.permission }
        }
        return json
    }
}

struct RESTDrive: CloudMusicProvider {
    let account: CloudAccount
    private let graph = "https://graph.microsoft.com/v1.0/me/drive"
    private let drive = "https://www.googleapis.com/drive/v3/files"
    private let disk = "https://cloud-api.yandex.net/v1/disk/resources"
    private let box = "https://api.dropboxapi.com/2/files/"
    private func authorized(_ url: String, _ credential: CloudCredentials, query: [String:String] = [:],
                            body: [String:Any]? = nil) throws -> URLRequest {
        var request = try CloudHTTP.make(url,query)
        let prefix = account.kind == .yandex ? "OAuth " : "Bearer "
        request.setValue(prefix + credential.secret,forHTTPHeaderField:"Authorization")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json",forHTTPHeaderField:"Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject:body)
        }
        return request
    }
    func page(_ path: String, cursor: String?) async throws -> CloudPage {
        do { return try await list(path,cursor:cursor,refresh:false) }
        catch CloudError.http(401) { return try await list(path,cursor:cursor,refresh:true) }
    }
    private func list(_ path: String, cursor: String?, refresh: Bool) async throws -> CloudPage {
        let auth = try await CloudAuthManager.shared.credentials(account,refresh:refresh)
        let items: Any?
        var next: String?
        switch account.kind {
        case .google:
            guard !path.contains("'"), !path.contains("\\") else { throw CloudError.address }
            var query = ["q":"'\(path)' in parents and trashed=false","pageSize":"500",
                         "fields":"nextPageToken,files(id,name,mimeType,size,version,sha256Checksum)"]
            query["pageToken"] = cursor
            let data = try await CloudHTTP.json(authorized(drive,auth,query:query))
            items = data["files"]
            next = data["nextPageToken"] as? String
        case .yandex:
            let offset = Int(cursor ?? "") ?? 0
            let data = try await CloudHTTP.json(authorized(disk,auth,query:["path":path,"limit":"500","offset":"\(offset)"]))
            let embedded = data["_embedded"] as? [String:Any]
            items = embedded?["items"]
            let count = (items as? [Any])?.count ?? 0
            if count > 0 && offset + count < (embedded?["total"] as? Int ?? 0) { next = String(offset + count) }
        case .microsoft:
            guard path.safeLeaf else { throw CloudError.address }
            let url = cursor ?? graph + (path == "root" ? "/root" : "/items/" + path.cloudEncoded) + "/children"
            guard URL(string:url)?.host == "graph.microsoft.com", URL(string:url)?.port == nil else { throw CloudError.address }
            let data = try await CloudHTTP.json(authorized(url,auth))
            items = data["value"]
            next = data["@odata.nextLink"] as? String
        case .dropbox:
            let api = box + (cursor == nil ? "list_folder" : "list_folder/continue")
            let data = try await CloudHTTP.json(authorized(api,auth,body:cursor.map { ["cursor":$0] } ?? ["path":path]))
            items = data["entries"]
            if data["has_more"] as? Bool == true { next = data["cursor"] as? String }
        default: throw CloudError.unsupported
        }
        guard let rows = items as? [[String:Any]] else { throw CloudError.corrupt }
        return CloudPage(items:rows.compactMap { row -> CloudFile? in
            guard let name = row["name"] as? String, name.safeLeaf,
                  let id = (row["id"] ?? row["path"]) as? String else { return nil }
            let folder = row["folder"] != nil || row["type"] as? String == "dir" ||
                row[".tag"] as? String == "folder" || row["mimeType"] as? String == "application/vnd.google-apps.folder"
            let rev = ["version","rev","cTag","eTag","modified"].compactMap { row[$0] as? String }.first ?? ""
            let bytes = (row["size"] as? NSNumber)?.int64Value ?? Int64(row["size"] as? String ?? "")
            let digest = (row["sha256Checksum"] ?? row["sha256"]) as? String
            let stable = row["resource_id"] as? String ?? id
            return CloudFile(id:stable,name:name,revision:rev,bytes:bytes,sha256:digest?.lowercased(),
                             directory:folder,locator:stable == id ? nil : id)
        },cursor:next)
    }

    func source(_ file: CloudFile, refresh: Bool) async throws -> CloudSource {
        .http(try await request(file,refresh:refresh))
    }
    private func request(_ file: CloudFile, refresh: Bool) async throws -> URLRequest {
        if account.kind == .google || account.kind == .microsoft {
            guard file.id.safeLeaf else { throw CloudError.address }
        }
        let auth = try await CloudAuthManager.shared.credentials(account,refresh:refresh)
        let lookup: URLRequest
        let key: String
        switch account.kind {
        case .google: return try authorized(drive + "/" + file.id.cloudEncoded,auth,query:["alt":"media"])
        case .yandex:
            lookup = try authorized(disk + "/download",auth,query:["path":file.path])
            key = "href"
        case .dropbox:
            lookup = try authorized(box + "get_temporary_link",auth,body:["path":file.id])
            key = "link"
        case .microsoft:
            lookup = try authorized(graph + "/items/" + file.id.cloudEncoded,auth,query:["$select":"id,@microsoft.graph.downloadUrl"])
            key = "@microsoft.graph.downloadUrl"
        default: throw CloudError.unsupported
        }
        guard let link = try await CloudHTTP.json(lookup)[key] as? String else { throw CloudError.missing }
        // A preauthenticated link must never receive the account bearer token.
        return try CloudHTTP.make(link)
    }

    func upload(_ url: URL, name: String) async throws {
        let auth = try await CloudAuthManager.shared.credentials(account)
        guard (account.backup || account.sync), auth.write, name.safeLeaf else { throw CloudError.permission }
        let size = Int64(try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)
        guard size > 0 else { throw CloudError.corrupt }
        var upload: URLRequest
        switch account.kind {
        case .google:
            var start = try authorized("https://www.googleapis.com/upload/drive/v3/files",auth,query:["uploadType":"resumable"],body:["name":name])
            start.setValue(String(size),forHTTPHeaderField:"X-Upload-Content-Length")
            start.setValue("application/octet-stream",forHTTPHeaderField:"X-Upload-Content-Type")
            let (_,response) = try await CloudHTTP.session.data(for:start)
            guard let location = try CloudHTTP.checked(response).value(forHTTPHeaderField:"Location"),
                  URL(string:location)?.host?.hasSuffix(".googleapis.com") == true else { throw CloudError.address }
            return try await uploadRanges(url,size:size,to:CloudHTTP.make(location))
        case .yandex:
            let start = try authorized(disk + "/upload",auth,query:["path":"disk:/" + name,"overwrite":"false"])
            guard let link = try await CloudHTTP.json(start)["href"] as? String else { throw CloudError.address }
            upload = try CloudHTTP.make(link)
        case .microsoft:
            if size > 10 << 20 {
                let item = ["@microsoft.graph.conflictBehavior":"fail","name":name]
                let start = try authorized(graph + "/root:/" + name.cloudEncoded + ":/createUploadSession",auth,body:["item":item])
                guard let location = try await CloudHTTP.json(start)["uploadUrl"] as? String else { throw CloudError.address }
                return try await uploadRanges(url,size:size,to:CloudHTTP.make(location))
            }
            upload = try authorized(graph + "/root:/" + name.cloudEncoded + ":/content",auth)
        case .dropbox:
            if size > 16 << 20 { return try await uploadDropbox(url,name:name,size:size) }
            upload = try authorized("https://content.dropboxapi.com/2/files/upload",auth)
            let arg = try JSONSerialization.data(withJSONObject:["path":"/" + name,"mode":"add"])
            upload.setValue(String(decoding:arg,as:UTF8.self),forHTTPHeaderField:"Dropbox-API-Arg")
        default: throw CloudError.unsupported
        }
        upload.httpMethod = account.kind == .dropbox ? "POST" : "PUT"
        upload.setValue("application/octet-stream",forHTTPHeaderField:"Content-Type")
        try await CloudHTTP.upload(url,to:upload)
    }
}

extension RESTDrive {
    /// Take the watermark *before* traversal, so concurrent writes are seen next time.
    /// Changes trigger a metadata diff of selected roots; pure no-op polls avoid enumeration.
    func changeToken(_ current: String?) async throws -> (token:String,changed:Bool)? {
        let auth = try await CloudAuthManager.shared.credentials(account)
        switch account.kind {
        case .google:
            let base = "https://www.googleapis.com/drive/v3/changes"
            if let current {
                let check = try await CloudHTTP.json(authorized(base,auth,query:["pageToken":current,"pageSize":"1","fields":"newStartPageToken,nextPageToken,changes(fileId)"]))
                if let items = check["changes"] as? [Any], items.isEmpty, let token = check["newStartPageToken"] as? String {
                    return (token,false)
                }
            }
            let json = try await CloudHTTP.json(authorized(base + "/startPageToken",auth))
            return (json["startPageToken"] as? String).map { ($0,true) }
        case .dropbox:
            if let current {
                let check = try await CloudHTTP.json(authorized(box + "list_folder/continue",auth,body:["cursor":current]))
                if let rows = check["entries"] as? [Any], rows.isEmpty, check["has_more"] as? Bool == false,
                   let token = check["cursor"] as? String { return (token,false) }
            }
            let json = try await CloudHTTP.json(authorized(box + "list_folder/get_latest_cursor",auth,body:["path":"","recursive":true]))
            return (json["cursor"] as? String).map { ($0,true) }
        case .microsoft:
            if let current, URL(string:current)?.host == "graph.microsoft.com", URL(string:current)?.port == nil {
                let check = try await CloudHTTP.json(authorized(current,auth))
                if let rows = check["value"] as? [Any], rows.isEmpty, let token = check["@odata.deltaLink"] as? String {
                    return (token,false)
                }
            }
            let json = try await CloudHTTP.json(authorized(graph + "/root/delta",auth,query:["token":"latest"]))
            return (json["@odata.deltaLink"] as? String).map { ($0,true) }
        default: return nil
        }
    }
}
