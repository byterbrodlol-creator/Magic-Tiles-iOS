import Foundation
import CryptoKit

/// Upload files sequentially. Even a full library export never needs a Data of the whole archive.
struct CloudUploadPart {
    let offset: Int64
    let size: Int64
    let bytes: Data
    var next: Int64 { offset + Int64(bytes.count) }
    var contentRange: String { "bytes \(offset)-\(next - 1)/\(size)" }
    var final: Bool { next == size }

    static func send(_ file: URL, size: Int64, chunk: Int,
                     receive: (CloudUploadPart) async throws -> Void) async throws {
        guard size > 0, chunk > 0, size <= SpectrumArchive.maxSize else { throw CloudError.tooLarge }
        let input = try FileHandle(forReadingFrom:file)
        defer { try? input.close() }
        var offset: Int64 = 0
        while offset < size {
            try Task.checkCancellation()
            let count = min(chunk,Int(size - offset))
            guard let data = try input.read(upToCount:count), data.count == count else { throw CloudError.corrupt }
            let part = CloudUploadPart(offset:offset,size:size,bytes:data)
            try await receive(part)
            offset = part.next
        }
    }

    /// Reject a premature 2xx or an unexpected resume offset. A backup may only
    /// be advertised as complete once the provider acknowledges the final byte.
    func check(_ response: HTTPURLResponse, body: Data, google: Bool) throws {
        if final {
            guard response.statusCode == 200 || response.statusCode == 201 else { throw CloudError.http(response.statusCode) }
            return
        }
        if google {
            guard response.statusCode == 308 else { throw CloudError.http(response.statusCode) }
            guard response.value(forHTTPHeaderField:"Range") == "bytes=0-\(next - 1)" else { throw CloudError.conflict }
        } else {
            guard response.statusCode == 202 else { throw CloudError.http(response.statusCode) }
            guard let json = try JSONSerialization.jsonObject(with:body) as? [String:Any],
                  let ranges = json["nextExpectedRanges"] as? [String],
                  ranges.first?.split(separator:"-").first.flatMap({ Int64($0) }) == next else { throw CloudError.conflict }
        }
    }
}

extension RESTDrive {
    /// Google and Graph return per-upload URLs. Bearer credentials stay on the
    /// session creation request. 5 MiB aligns with both 256 KiB and 320 KiB.
    func uploadRanges(_ url: URL, size: Int64, to target: URLRequest) async throws {
        try await CloudUploadPart.send(url,size:size,chunk:5 << 20) { part in
            var request = target
            request.httpMethod = "PUT"
            request.setValue("application/octet-stream",forHTTPHeaderField:"Content-Type")
            request.setValue(part.contentRange,forHTTPHeaderField:"Content-Range")
            let (body,response) = try await CloudHTTP.session.upload(for:request,from:part.bytes)
            guard let http = response as? HTTPURLResponse else { throw CloudError.corrupt }
            try part.check(http,body:body,google:account.kind == .google)
        }
    }

    func uploadDropbox(_ url: URL, name: String, size: Int64) async throws {
        func send(_ method: String, _ arguments: [String:Any], _ payload: Data = Data()) async throws -> Data {
            let auth = try await CloudAuthManager.shared.credentials(account)
            guard auth.write else { throw CloudError.permission }
            var req = try CloudHTTP.make("https://content.dropboxapi.com/2/files/upload_session/" + method)
            req.httpMethod = "POST"
            let data = try JSONSerialization.data(withJSONObject:arguments)
            req.setValue(String(decoding:data,as:UTF8.self),forHTTPHeaderField:"Dropbox-API-Arg")
            req.setValue("Bearer " + auth.secret,forHTTPHeaderField:"Authorization")
            req.setValue("application/octet-stream",forHTTPHeaderField:"Content-Type")
            let (body,response) = try await CloudHTTP.session.upload(for:req,from:payload)
            _ = try CloudHTTP.checked(response)
            return body
        }
        let start = try await send("start",["close":false])
        guard let response = try JSONSerialization.jsonObject(with:start) as? [String:Any],
              let session = response["session_id"] as? String, !session.isEmpty else { throw CloudError.corrupt }
        try await CloudUploadPart.send(url,size:size,chunk:8 << 20) { part in
            let cursor: [String:Any] = ["session_id":session,"offset":part.offset]
            _ = try await send("append_v2",["cursor":cursor,"close":part.final],part.bytes)
        }
        let cursor: [String:Any] = ["session_id":session,"offset":size]
        _ = try await send("finish",["cursor":cursor,"commit":["path":"/" + name,"mode":"add"]])
    }
}

/// Keep XML parsing deliberately small. A 200 response may itself contain a
/// failed CompleteMultipartUpload. Never treat its HTTP status alone as success.
final class S3UploadResult: NSObject, XMLParserDelegate {
    private var depth = 0
    private var root = ""
    private var id = ""
    private var current = ""
    static func parse(_ data: Data, complete: Bool) throws -> String {
        guard data.count <= 1 << 20, !data.contains(0), data.range(of:Data("<!DOCTYPE".utf8)) == nil else { throw CloudError.corrupt }
        let parser = XMLParser(data:data)
        let delegate = S3UploadResult()
        parser.delegate = delegate
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), delegate.root == (complete ? "CompleteMultipartUploadResult":"InitiateMultipartUploadResult"),
              complete || !delegate.id.isEmpty else { throw CloudError.corrupt }
        return delegate.id
    }
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String:String]) {
        depth += 1
        if depth == 1 { root = name }
        if depth > 4 || name == "Error" { parser.abortParsing() }
        current = name
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if depth == 2 && current == "UploadId" { id += string }
    }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        current = ""
        depth -= 1
    }
}

extension ServerDrive {
    func multipart(_ url: URL, name: String, size: Int64) async throws {
        let start = try await request(name,method:"POST",query:["uploads":""])
        let id = try S3UploadResult.parse(try await CloudHTTP.data(start,limit:1 << 20),complete:false)
        let query = ["uploadId":id]
        do {
            var number = 0
            var xml = "<CompleteMultipartUpload>"
            // At most 8192 parts at the archive size cap. All non-final parts are equal.
            try await CloudUploadPart.send(url,size:size,chunk:32 << 20) { part in
                number += 1
                let digest = CloudHash.hex(SHA256.hash(data:part.bytes))
                var req = try await request(name,method:"PUT",query:["partNumber":String(number),"uploadId":id],payload:digest)
                req.setValue("application/octet-stream",forHTTPHeaderField:"Content-Type")
                let (_,response) = try await CloudHTTP.session.upload(for:req,from:part.bytes)
                guard let etag = try CloudHTTP.checked(response).value(forHTTPHeaderField:"ETag"), !etag.isEmpty,
                      etag.utf8.count <= 1024, etag.rangeOfCharacter(from:.init(charactersIn:"<>&")) == nil else { throw CloudError.corrupt }
                xml += "<Part><PartNumber>\(number)</PartNumber><ETag>\(etag)</ETag></Part>"
            }
            xml += "</CompleteMultipartUpload>"
            let data = Data(xml.utf8)
            var finish = try await request(name,method:"POST",query:query,payload:CloudHash.hex(SHA256.hash(data:data)))
            finish.setValue("application/xml",forHTTPHeaderField:"Content-Type")
            finish.httpBody = data
            finish.timeoutInterval = 180
            _ = try S3UploadResult.parse(try await CloudHTTP.data(finish,limit:1 << 20),complete:true)
        } catch {
            // Release only the uncommitted parts of the session just created by this operation.
            let drive = self
            await Task.detached {
                if let abort = try? await drive.request(name,method:"DELETE",query:query) {
                    _ = try? await CloudHTTP.data(abort,limit:1 << 20)
                }
            }.value
            throw error
        }
    }
}
