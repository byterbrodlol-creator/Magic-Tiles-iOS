import Foundation
import CryptoKit

/// Path-style S3: the endpoint includes the bucket. No global mutable date formatters.
struct S3Signer {
    let access: String
    let secret: String
    let region: String

    private func hmac(_ text: String, key: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: SymmetricKey(data:key)))
    }

    func sign(_ request: inout URLRequest, payload: String, date: Date = Date()) throws {
        guard let url = request.url, let host = url.host, let parts = URLComponents(url:url,resolvingAgainstBaseURL:false),
              !region.isEmpty, region.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }),
              !access.isEmpty, !access.contains("\n"), !access.contains("\r") else { throw CloudError.address }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT:0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let timestamp = formatter.string(from:date)
        let day = String(timestamp.prefix(8))
        let scope = "\(day)/\(region)/s3/aws4_request"
        let target = host.lowercased() + (url.port.map { ":\($0)" } ?? "")
        let headers = "host:\(target)\nx-amz-content-sha256:\(payload)\nx-amz-date:\(timestamp)\n"
        let names = "host;x-amz-content-sha256;x-amz-date"
        let canonical = [request.httpMethod ?? "GET",parts.percentEncodedPath,
                         parts.percentEncodedQuery ?? "",headers,names,payload].joined(separator:"\n")
        let string = "AWS4-HMAC-SHA256\n\(timestamp)\n\(scope)\n\(CloudHash.hex(canonical))"
        let key = [day,region,"s3","aws4_request"].reduce(Data(("AWS4" + secret).utf8)) { hmac($1,key:$0) }
        let signature = CloudHash.hex(hmac(string,key:key))
        request.setValue(payload,forHTTPHeaderField:"x-amz-content-sha256")
        request.setValue(timestamp,forHTTPHeaderField:"x-amz-date")
        request.setValue("AWS4-HMAC-SHA256 Credential=\(access)/\(scope), SignedHeaders=\(names), Signature=\(signature)",forHTTPHeaderField:"Authorization")
    }
}

struct ServerDrive: CloudMusicProvider {
    let account: CloudAccount

    func request(_ path: String, method: String = "GET", query: [String:String] = [:],
                         payload: String = CloudHash.hex("")) async throws -> URLRequest {
        let auth = try await CloudAuthManager.shared.credentials(account)
        if ["PUT","POST","DELETE"].contains(method) && (!auth.write || !(account.backup || account.sync)) { throw CloudError.permission }
        let url = try account.endpoint()
        let components = path.split(separator:"/",omittingEmptySubsequences:false).map(String.init)
        guard components.allSatisfy({ $0.isEmpty || $0.safeLeaf }) else { throw CloudError.address }
        let base = url.absoluteString + (url.absoluteString.hasSuffix("/") ? "" : "/")
        let key = components.map(\.cloudEncoded).joined(separator:"/")
        var request = try CloudHTTP.make(base + key,query)
        request.httpMethod = method
        if account.kind == .s3 {
            try S3Signer(access:auth.login,secret:auth.secret,region:account.region).sign(&request,payload:payload)
        } else {
            guard !auth.login.contains(":") else { throw CloudError.login }
            let basic = Data((auth.login + ":" + auth.secret).utf8).base64EncodedString()
            request.setValue("Basic " + basic,forHTTPHeaderField:"Authorization")
        }
        return request
    }

    func page(_ path: String, cursor: String?) async throws -> CloudPage {
        let isS3 = account.kind == .s3
        var query: [String:String] = [:]
        if isS3 {
            query = ["list-type":"2","delimiter":"/","prefix":path,"max-keys":"500"]
            query["continuation-token"] = cursor
        }
        var req = try await request(isS3 ? "" : path,method:isS3 ? "GET" : "PROPFIND",query:query)
        if !isS3 {
            req.setValue("1",forHTTPHeaderField:"Depth")
            req.setValue("application/xml; charset=utf-8",forHTTPHeaderField:"Content-Type")
            req.httpBody = Data("""
            <d:propfind xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns"><d:prop>
            <d:resourcetype/><d:getcontentlength/><d:getetag/><d:getlastmodified/><oc:fileid/>
            </d:prop></d:propfind>
            """.utf8)
        }
        return try ServerXML.parse(try await CloudHTTP.data(req), base:account.endpoint(), path:path, s3:isS3)
    }

    func source(_ file: CloudFile, refresh: Bool) async throws -> CloudSource {
        var req = try await request(file.path)
        if file.revision.hasPrefix("\"") { req.setValue(file.revision,forHTTPHeaderField:"If-Match") }
        return .http(req)
    }

    func upload(_ url: URL, name: String) async throws {
        guard name.safeLeaf else { throw CloudError.address }
        if account.kind == .s3, let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize, size > 64 << 20 {
            return try await multipart(url,name:name,size:Int64(size))
        }
        let payload = account.kind == .s3 ? try CloudHash.digest(url) : ""
        var req = try await request(name,method:"PUT",payload:payload)
        req.setValue("application/octet-stream",forHTTPHeaderField:"Content-Type")
        req.setValue("*",forHTTPHeaderField:"If-None-Match")
        try await CloudHTTP.upload(url,to:req)
    }
}

/// Depth-1 responses use server-supplied URLs. Only accept direct children of the
/// selected directory. Never use an href as the destination of a signed request.
final class ServerXML: NSObject, XMLParserDelegate {
    private let base: URL
    private let path: String
    private let s3: Bool
    private var page = CloudPage(items:[])
    private var fields: [String:String] = [:]
    private var text = ""
    private var entry: String?
    private var isFolder = false
    private var validRoot = false
    private var depth = 0

    private init(base: URL, path: String, s3: Bool) {
        self.base = base
        self.path = path
        self.s3 = s3
    }

    static func parse(_ data: Data, base: URL, path: String, s3: Bool) throws -> CloudPage {
        guard !data.contains(0), data.range(of:Data("<!DOCTYPE".utf8)) == nil else { throw CloudError.corrupt }
        let parser = XMLParser(data:data)
        let delegate = ServerXML(base:base,path:path,s3:s3)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse(), delegate.validRoot else { throw CloudError.corrupt }
        return delegate.page
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String:String]) {
        depth += 1
        if depth == 1 { validRoot = name == (s3 ? "ListBucketResult" : "multistatus") }
        if depth > 64 { parser.abortParsing() }
        text = ""
        if depth == 2 && (s3 ? ["Contents","CommonPrefixes"].contains(name) : name == "response") {
            entry = name
            fields = [:]
            isFolder = name == "CommonPrefixes"
        }
        if name == "collection" { isFolder = true }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
        if text.utf8.count > 65536 { parser.abortParsing() }
    }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        defer { depth -= 1; text = "" }
        if name == "NextContinuationToken" { page.cursor = text }
        guard let item = entry else { return }
        if !text.isEmpty { fields[name] = text }
        guard depth == 2, name == item else { return }
        entry = nil
        let child: String
        if s3 {
            guard let key = fields[isFolder ? "Prefix" : "Key"] else { return }
            child = key
        } else {
            let prefix = base.path + (base.path.hasSuffix("/") ? "" : "/")
            let parent = base.appendingPathComponent(path,isDirectory:true)
            guard let raw = fields["href"]?.trimmingCharacters(in:.whitespacesAndNewlines),
                  let url = URL(string:raw,relativeTo:parent)?.absoluteURL, url.scheme == base.scheme,
                  url.host == base.host, url.port == base.port, url.path.hasPrefix(prefix) else { return }
            child = String(url.path.dropFirst(prefix.count)) + (isFolder && !url.path.hasSuffix("/") ? "/" : "")
        }
        guard child.hasPrefix(path) else { return }
        var nameOnly = String(child.dropFirst(path.count))
        if isFolder && nameOnly.hasSuffix("/") { nameOnly.removeLast() }
        guard nameOnly.safeLeaf else { return }
        let rev = fields["ETag"] ?? fields["getetag"] ?? fields["getlastmodified"] ?? fields["LastModified"] ?? ""
        let size = Int64(fields["Size"] ?? fields["getcontentlength"] ?? "")
        let stable = fields["fileid"] ?? child
        page.items.append(CloudFile(id:stable,name:nameOnly,revision:rev,bytes:size,directory:isFolder,locator:child))
    }
}
