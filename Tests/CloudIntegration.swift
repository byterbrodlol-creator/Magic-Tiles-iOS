import SwiftUI
import Combine
import AVFoundation
import CryptoKit

private struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}
private func check(_ condition: Bool, _ label: String, line: Int = #line) throws {
    if !condition { throw Failure("L\(line) " + label) }
}
private func mustFail(_ label: String, operation: () async throws -> Void) async throws {
    do { try await operation() }
    catch { return }
    throw Failure(label + " unexpectedly succeeded")
}

private struct FixtureInfo: Decodable {
    let port: Int
    let size: Int64
    let hash: String
}
private struct TestDrive: CloudMusicProvider {
    var account: CloudAccount
    let fixture: FixtureInfo
    var path = "media"
    var total = 10003
    var checksum: String?
    var version = "v1"
    func page(_ path: String, cursor: String?) async throws -> CloudPage {
        if path == "inaccessible" { throw CloudError.permission }
        let start = Int(cursor ?? "") ?? 0, end = min(total,start + 233)
        let items = (start..<end).map { i in
            CloudFile(id:"id-\(i)", name:"Song \(i).wav", revision:version,bytes:fixture.size,sha256:checksum)
        }
        return CloudPage(items:items,cursor:end < total ? String(end) : nil)
    }
    func source(_ file: CloudFile, refresh: Bool) async throws -> CloudSource {
        if path == "short-sdk" { return .sdk { _,_ in Data([1]) } }
        guard let url = URL(string:"http://127.0.0.1:\(fixture.port)/\(path)") else { throw Failure("fixture URL") }
        var request = URLRequest(url:url)
        request.setValue(refresh ? "Bearer refreshed" : "Bearer expired",forHTTPHeaderField:"Authorization")
        return .http(request)
    }
    func upload(_ url: URL, name: String) async throws { throw CloudError.permission }
}

private actor TokenCounter {
    var count = 0
    func exchange(_ token: String, _ write: Bool) async throws -> CloudCredentials {
        count += 1
        try await Task.sleep(nanoseconds:50_000_000)
        return CloudCredentials(secret:"new-" + token,refresh:token,expires:Date().addingTimeInterval(3600),write:write)
    }
}

@main @MainActor struct CloudIntegration: App {
    @StateObject private var game = Game()
    @State private var started = false
    @State private var log = ""
    var body: some Scene {
        WindowGroup {
            NavigationStack {
                CloudPageView(title:"CLOUD",accent:ThemeStyle.current.accent) {
                    CloudSettings(game:game,accent:ThemeStyle.current.accent)
                }
            }.task {
                if started { return }
                started = true
                do { try await run(); mark("PASS cloud integration") }
                catch { mark("FAIL \(error)") }
            }
        }
    }

    private func mark(_ line: String) {
        log += line + "\n"
        let url = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("result.txt")
        try? log.write(to:url,atomically:true,encoding:.utf8)
    }
    private func run() async throws {
        let data = try Data(contentsOf:Bundle.main.bundleURL.appendingPathComponent("cloud.json"))
        let fixture = try JSONDecoder().decode(FixtureInfo.self,from:data)
        let root = CloudFolder(path:"",title:"Music")
        let slot = CloudAccount(kind:.dropbox,name:"First",folders:[root])
        let provider = TestDrive(account:slot,fixture:fixture)
        let file = CloudFile(id:"track1",name:"Song.wav",revision:"one",bytes:fixture.size,sha256:fixture.hash)
        let remote = CloudTrack(account:slot.id,folder:root.id,file:file)
        let bytes = try Data(contentsOf:Bundle.main.bundleURL.appendingPathComponent("cloud.wav"))
        try check(CloudHash.hex(SHA256.hash(data:bytes)) == fixture.hash,"reference audio")
        mark("Checking packaged Google Drive callback configuration")
        let googleClient = "1234-Example.apps.googleusercontent.com"
        let googleScheme = "com.googleusercontent.apps.1234-Example"
        let registered: [[String:Any]] = [["CFBundleURLSchemes":["existing"]], ["CFBundleURLSchemes":[googleScheme]]]
        let redirect = try CloudOAuth.nativeRedirect(kind:.google,client:googleClient,urlTypes:registered)
        try check(redirect == googleScheme + ":/oauthredirect","Google iOS callback")
        try await mustFail("unregistered Google iOS callback") {
            _ = try CloudOAuth.nativeRedirect(kind:.google,client:googleClient,urlTypes:[])
        }
        try await mustFail("mismatched Google iOS callback") {
            _ = try CloudOAuth.nativeRedirect(kind:.google,client:googleClient,urlTypes:[["CFBundleURLSchemes":["com.googleusercontent.apps.other"]]])
        }
        let nativeClients: [(CloudKind,String,String)] = [
            (.dropbox,"example-dropbox","magictiles-dropbox"),
            (.yandex,"example-yandex","magictiles-yandex")
        ]
        for (kind, client, scheme) in nativeClients {
            let native = try CloudOAuth.nativeRedirect(kind:kind,client:client,urlTypes:[["CFBundleURLSchemes":[scheme]]])
            try check(native == scheme + "://auth","configured native cloud callback")
            try await mustFail("missing native cloud callback") {
                _ = try CloudOAuth.nativeRedirect(kind:kind,client:client,urlTypes:registered)
            }
        }
        let legacy = try JSONDecoder().decode(CloudKind.self,from:Data("\"OneDrive\"".utf8))
        try check(legacy == .retiredOneDrive && !legacy.oauth && !CloudKind.allCases.contains(legacy),
                  "legacy OneDrive identifier is readable but not listed")
        try check(CloudKind.allCases.contains(.files) && CloudKind.allCases.contains(.yandex),
                  "Files and Yandex remain in the provider picker")
        try await mustFail("retired provider cannot connect") {
            _ = try CloudAccount(kind:legacy,name:"Legacy").provider()
        }
        mark("Checking independent Keychain sessions and refresh")
        try await auth(slot)
        mark("Checking 10,003 tracks with paginated incremental scans")
        try await indexing(provider)
        mark("Checking partial folder access, metadata revisions and playlist identity")
        try await revisions(provider)
        mark("Checking DAV, S3, track identity, settings and redirects")
        try models(remote)
        mark("Checking seek ranges, 401/403/416/429, HTTP 5xx, network loss and cancellation")
        try await ranges(provider,remote,bytes)
        mark("Checking partial cache, AVURLAsset seek and verified offline playback")
        try await cache(provider,remote,bytes)
        mark("Checking portable backup, migration, corruption, merge, deletion conflicts and restore")
        try await backups(slot,bytes)
        mark("Checking CLOUD CACHE, cancellation, ADAPTIVE, PHONON and playable transitions")
        try await gameplay(provider,remote)
    }

    private func yandexGrants() throws {
        func decode(_ json: [String:Any], _ status: Int, refresh: Bool = false, write: Bool = false) throws {
            let bytes = try JSONSerialization.data(withJSONObject:json)
            _ = try YandexTokenResponse.decode(bytes,status:status,refresh:refresh,write:write)
        }
        func expect(_ error: CloudError, _ operation: () throws -> Void) throws {
            do { try operation() }
            catch let failure as CloudError {
                try check(failure == error,"wrong Yandex token recovery")
                return
            }
            throw Failure("Yandex token response unexpectedly accepted")
        }
        try decode(["access_token":"fixture"],200)
        try decode(["scope":"cloud_api:disk.write cloud_api:disk.read"],200,write:true)
        try expect(.login) { try decode(["scope":"login:info"],200) }
        try expect(.permission) { try decode(["scope":"cloud_api:disk.read"],200,write:true) }
        try expect(.login) { try decode(["error":"invalid_client"],400,refresh:true) }
        try expect(.configuration) { try decode(["error":"invalid_client"],400) }
        try expect(.login) { try decode(["error":"invalid_grant"],400,refresh:true) }
        try expect(.http(503)) { try decode([:],503,refresh:true) }
    }

    private func auth(_ slot: CloudAccount) async throws {
        try yandexGrants()
        let count = TokenCounter()
        let auth = CloudAuthManager { _,token,write in try await count.exchange(token,write) }
        let other = CloudAccount(kind:slot.kind,name:"Second")
        try await auth.store(.init(secret:"one",refresh:"a",expires:.distantPast,write:true,subject:"first-drive"),slot)
        try await auth.store(.init(secret:"two",refresh:"b",expires:.distantFuture),other)
        async let a = auth.credentials(slot)
        async let b = auth.credentials(slot)
        let values = try await [a,b]
        try check(values.allSatisfy { $0.secret == "new-a" && $0.write },"refresh")
        try check(await count.count == 1,"coalesced refresh")
        try check(try await auth.credentials(slot).subject == "first-drive","refresh lost the slot identity")
        try await mustFail("account substitution during write escalation") {
            try await auth.store(.init(secret:"unrelated",write:true,subject:"other-drive"),slot)
        }
        try check(try await auth.credentials(slot).secret == "new-a","rejected login replaced active credentials")
        try check(try await auth.credentials(other).secret == "two","independent session")
        var wrong = slot
        wrong.kind = .google
        try await mustFail("cross-provider credential") { _ = try await auth.credentials(wrong) }
        let namespace = CloudVault(slot,folder:other.id)
        try namespace.save(Data([10,11]))
        defer { namespace.remove() }
        try check(try await auth.credentials(other).secret == "two","bookmark namespace")
        var unsafe = CloudAccount(kind:.dav,name:"Server")
        unsafe.address = "https://name:secret@example.net/dav/"
        try check(unsafe.portable().address.isEmpty,"secret endpoint export")
        await auth.clear(slot)
        try await mustFail("removed credential") { _ = try await auth.credentials(slot) }
        try check(try await auth.credentials(other).secret == "two","disconnect isolation")
        try await auth.store(.init(secret:"expired",expires:.distantPast),other)
        try await mustFail("expired session") { _ = try await auth.credentials(other) }
        await auth.clear(other)
        try await googleReconnect(auth)
    }

    private func googleReconnect(_ auth: CloudAuthManager) async throws {
        let slot = CloudAccount(kind:.google,name:"Google reconnect fixture")
        try await auth.store(.init(secret:"original",refresh:"grant-one",subject:"account-a"),slot)
        try await auth.store(.init(secret:"replacement",expires:.distantPast,subject:"account-a"),slot)
        try check(try await auth.credentials(slot).secret == "new-grant-one","Google reconnect preserves renewable session")
        try await mustFail("Google reconnect must not cross accounts") {
            try await auth.store(.init(secret:"unrelated",subject:"account-b"),slot)
        }
        try await auth.store(.init(secret:"elevated",write:true,subject:"account-a"),slot)
        try check(try await auth.credentials(slot).refresh == nil,"never reuse a read-only refresh token as writable")
        try await auth.store(.init(secret:"renewed",refresh:"grant-two",write:true,subject:"account-a"),slot)
        try await auth.store(.init(secret:"rotation",refresh:"grant-three",write:true,subject:"account-a"),slot)
        try check(try await auth.credentials(slot).refresh == "grant-three","new Google refresh token wins")
        await auth.clear(slot)
    }

    private func indexing(_ drive: TestDrive) async throws {
        var tracks = [SavedTrack](), batches = 0
        _ = try await CloudLibraryIndex.shared.scan(drive,previous:[],excluded:[],checkpoint:nil) { delta in
            tracks += delta.updates
            if !delta.updates.isEmpty { batches += 1 }
        }
        try check(tracks.count == drive.total && batches > 20,"large scan")
        try check(ProgressCloudSync.entries(tracks).isEmpty,"unplayed cloud library bloats iCloud progress")
        try check(Set(tracks.map(\.id)).count == drive.total,"stable IDs")
        let id = tracks[0].id
        tracks[0].favorite = true
        var changes = [SavedTrack]()
        _ = try await CloudLibraryIndex.shared.scan(drive,previous:tracks,excluded:[],checkpoint:nil) { changes += $0.updates }
        try check(changes.isEmpty,"identical scan produced changes")
        var smaller = drive
        smaller.total -= 1
        tracks[0].cloud?.file.name = "renamed.wav"
        _ = try await CloudLibraryIndex.shared.scan(smaller,previous:tracks,excluded:[],checkpoint:nil) { changes += $0.updates }
        try check(changes.count == 2 && changes.first?.id == id && changes.first?.favorite == true,"rename retains favorite")
        try check(changes.last?.cloud?.missing == true,"missing song retained")
    }

    private func revisions(_ drive: TestDrive) async throws {
        var test = drive
        test.total = 1
        test.checksum = drive.fixture.hash
        let revoked = CloudFolder(path:"inaccessible",title:"Revoked")
        test.account.folders.insert(revoked,at:0)
        var rows = [SavedTrack]()
        try await mustFail("unavailable root") {
            _ = try await CloudLibraryIndex.shared.scan(test,previous:[],excluded:[],checkpoint:nil) { rows += $0.updates }
        }
        try check(rows.count == 1,"good root was lost")
        test.account.folders.removeFirst()
        var imported = rows[0]
        let provisional = imported.fingerprint
        imported.favorite = true
        var verified = imported
        verified.cloud?.digest = drive.fixture.hash
        verified.fingerprint = drive.fixture.hash
        verified.duration = 24
        verified.best = 4321
        try check(ProgressCloudSync.entries([verified]).first?.0 == verified.fingerprint,"verified progress")
        var changed = [SavedTrack]()
        test.version = "metadata-only"
        _ = try await CloudLibraryIndex.shared.scan(test,previous:[verified],excluded:[],checkpoint:nil) { changed += $0.updates }
        let library = SongLibrary(tracks:[verified],playlists:[],saveTracks:{ _ in },savePlaylists:{ _ in })
        library.applyCloud(changed)
        try check(changed.count == 1 && library.tracks[0].best == 4321 &&
                  library.tracks[0].filename == verified.filename && library.tracks[0].fingerprint == verified.fingerprint,
                  "metadata revision invalidated gameplay or offline data")
        changed = []
        test.checksum = CloudHash.hex("different recording")
        _ = try await CloudLibraryIndex.shared.scan(test,previous:library.tracks,excluded:[],checkpoint:nil) { changed += $0.updates }
        library.applyCloud(changed)
        try check(library.tracks[0].best == 0 && library.tracks[0].fingerprint != verified.fingerprint,"changed audio reused scores")
        let oldMap = EditableMap(fingerprint:verified.fingerprint,mode:"Normal",duration:24,notes:[])
        let revised = CloudSnapshot(tracks:library.tracks,playlists:[],maps:["old":oldMap])
        let portable = revised.portable(statistics:true)
        try portable.validate()
        try check(portable.maps?.isEmpty == true && revised.maps?.count == 1,"detached chart blocks backup")
        let initial = CloudSnapshot(tracks:[imported],playlists:[])
        let stamps = try CloudSyncManager.stamp(initial,previous:[:],device:UUID())
        var left = initial
        left.playlists = [SongPlaylist(name:"Before playback",fingerprints:[provisional])]
        left.changes = try CloudSyncManager.stamp(left,previous:stamps,device:UUID())
        var right = CloudSnapshot(tracks:[verified],playlists:[])
        right.changes = try CloudSyncManager.stamp(right,previous:stamps,device:UUID())
        let result = try CloudSyncManager.merge(local:left,remote:right)
        try check(result.state.playlists.first?.fingerprints == [verified.fingerprint],"playlist lost on verification")
        let reverse = try CloudSyncManager.merge(local:right,remote:left)
        try check(reverse.state.playlists.first?.fingerprints == [verified.fingerprint],"incoming provisional playlist")
    }

    private func models(_ remote: CloudTrack) throws {
        var other = remote
        other.account = UUID()
        try check(CloudTrackResolver.identical(remote,other),"duplicate content")
        other.file.sha256 = CloudHash.hex("remix")
        try check(!CloudTrackResolver.identical(remote,other),"remix collision")
        let base = try CloudHTTP.make("https://storage.example/dav/").url!
        let xml = """
        <d:multistatus xmlns:d="DAV:"><d:response><d:href>/dav/</d:href></d:response>
        <d:response><d:href>/dav/song%20one.mp3</d:href><d:getcontentlength>50</d:getcontentlength></d:response>
        <d:response><d:href>https://unrelated.example/dav/song.mp3</d:href></d:response>
        <d:response><d:href>/dav/%2e%2e/bad.mp3</d:href></d:response></d:multistatus>
        """
        let dav = try ServerXML.parse(Data(xml.utf8),base:base,path:"",s3:false)
        try check(dav.items.count == 1 && dav.items[0].name == "song one.mp3","DAV origin and path")
        let list = "<ListBucketResult><Contents><Key>A/1.aac</Key><Size>5</Size></Contents><NextContinuationToken>+=</NextContinuationToken></ListBucketResult>"
        let s3 = try ServerXML.parse(Data(list.utf8),base:base,path:"A/",s3:true)
        try check(s3.items.first?.bytes == 5 && s3.cursor == "+=","S3 continuation")
        try check(CloudProgress(phase:.caching,bytes:5,total:nil).fraction == nil,"unknown progress")
        try check(CloudProgress(phase:.caching,bytes:5,total:10).fraction == 0.5,"actual progress")
        var req = try CloudHTTP.make("https://bucket.example.org/Music/test.mp3")
        try S3Signer(access:"fixture",secret:"fixture",region:"auto").sign(&req,payload:CloudHash.hex(""),date:Date(timeIntervalSince1970:0))
        try check(req.value(forHTTPHeaderField:"Authorization")?.hasSuffix("5cfd33fe94040ddbb1e6651f6792d4cfe768c21be8be24175399dc224a0c7977") == true,"SigV4")
        let defaults = UserDefaults(suiteName:"spectrum.integration")!
        defaults.set("sensitive",forKey:"MT.oauthToken")
        defaults.set(true,forKey:"MT.flash")
        try check(!String(decoding:try JSONEncoder().encode(CloudPreferences.capture(defaults)),as:UTF8.self).contains("sensitive"),"secrets in backup")
    }

    private func ranges(_ drive: TestDrive, _ remote: CloudTrack, _ reference: Data) async throws {
        for path in ["media","auth","429","500","503","lost","416","whole","invalid","slow"] {
            var service = drive
            service.path = path
            let fetcher = AudioRangeFetcher(file:remote.file,provider:service)
            let range = HTTPByteRange(start:1049000,end:1060000)
            if path == "invalid" {
                try await mustFail("malformed Content-Range") { _ = try await fetcher.fetch(range) }
                continue
            }
            if path == "slow" {
                let task = Task { try await fetcher.fetch(range) }
                try await Task.sleep(nanoseconds:120_000_000)
                task.cancel()
                try await mustFail("network cancellation") { _ = try await task.value }
                continue
            }
            switch try await fetcher.fetch(range) {
            case .whole(let url):
                defer { try? FileManager.default.removeItem(at:url) }
                try check(["416","whole"].contains(path) && (try? Data(contentsOf:url)) == reference,"fallback \(path)")
            case .bytes(let data,let size):
                try check(size == reference.count && data == reference.subdata(in:1049000..<1060001),"range \(path)")
            }
        }
    }

    private func cache(_ drive: TestDrive, _ ref: CloudTrack, _ bytes: Data) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let cache = CloudAudioCache(root:folder)
        var reader: CloudAudioReader? = try await CloudAudioReader.open(ref,account:drive.account,cache:cache,
            transport:AudioRangeFetcher(file:ref.file,provider:drive))
        guard let first = reader else { throw Failure("reader") }
        let size = try await first.prime()
        try check(try await cache.usage().temporary < size,"required full download")
        let seek = try await first.read(offset:size - 99,count:99)
        try check(seek == bytes.suffix(99),"seek to uncached end")
        let engine = try CloudStreamingEngine(reader:first,length:size,local:nil)
        mark("Checking AVURLAsset duration and seek")
        let duration = try await engine.asset.load(.duration)
        try check(abs(duration.seconds - 24) < 0.02,"AVURLAsset duration")
        let item = AVPlayerItem(asset:engine.asset)
        let player = AVPlayer(playerItem:item)
        let success = await player.seek(to:CMTime(seconds:17,preferredTimescale:600),toleranceBefore:.zero,toleranceAfter:.zero)
        try check(success,"AVPlayer seek")
        player.pause()
        player.replaceCurrentItem(with:nil)
        engine.cancel()
        reader = nil
        let resumed = try await CloudAudioReader.open(ref,account:drive.account,cache:cache,
            transport:AudioRangeFetcher(file:ref.file,provider:drive))
        let local = try await resumed.materialize()
        try check(local.audio.bytes == size && local.audio.digest == drive.fixture.hash,"verified file")
        try await cache.trim(limit:0)
        try check(try await cache.verified(ref) != nil,"active eviction")
        try await cache.pin(ref,enabled:true)
        try check(try await cache.usage().pinned >= size,"pinned accounting")
        let offline = try await CloudAudioReader.open(ref,account:nil,cache:cache)
        try check(try await offline.materialize().audio.digest == drive.fixture.hash,"offline pin")
        let samples = try AudioWaveform.samples(local.audio.url,key:local.audio.digest,envelope:.rms)
        try check(!samples.isEmpty && (samples.max() ?? 0) > 0.2,"real waveform")
        var listed = SavedTrack(id:ref.stableID,title:"Listed",filename:ref.filename,fingerprint:ref.key,duration:24)
        listed.cloud = ref
        listed.cloud?.missing = true
        try check(await cache.detachedPins(in:[listed]).isEmpty,"missing pin still listed")
        try check(try await cache.unpinDetached([ref.key],in:[listed]).isEmpty,"live pin accidentally removed")
        try check(await cache.detachedPins(in:[]) == [ref.key],"orphan pin")
        try check(try await cache.unpinDetached([ref.key],in:[]) == [ref.key],"explicit detached unpin")
        try await verifyEviction(cache,ref)
        mark("Checking compressed offline audio")
        try await offlineQuality(drive,ref,bytes)

    }

    private func offlineQuality(_ drive: TestDrive, _ original: CloudTrack, _ bytes: Data) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let cache = CloudAudioCache(root:folder)
        var ref = original
        ref.file.id = UUID().uuidString
        let stub = AudioRangeFetcher(file:ref.file,provider:drive)
        var broken = drive
        broken.path = "short-sdk"
        let badTransport = AudioRangeFetcher(file:ref.file,provider:broken)
        let badReader = try await CloudAudioReader.open(ref,account:drive.account,cache:cache,
                                                        streamingOnly:true,transport:badTransport)
        try await mustFail("incomplete SDK range does not qualify as a streaming source") { _ = try await badReader.prime() }
        let expected = CloudOfflineAudio.estimatedBytes(seconds:24,kbps:128)
        try check(expected == 397_952,"AAC estimate")
        try check(CloudOfflineAudio.estimatedBytes(seconds:.infinity,kbps:128) == nil,"invalid duration")
        do {
            let input = try await CloudAudioReader.open(ref,account:drive.account,cache:cache,transport:stub)
            let local = try await input.materialize()
            try await cache.pin(ref,enabled:true)
            mark("Encoding bounded PCM reads to AAC")
            let temp = try await CloudOfflineAudio.transcode(local,kbps:128)
            defer { try? FileManager.default.removeItem(at:temp) }
            try await mustFail("do not replace original with larger derivative") {
                _ = try await cache.installCompact(temp,track:ref,smallerThan:1)
            }
            try check(await cache.pinned(ref),"old pin survives failed conversion")
            try check(try await cache.verified(ref)?.digest == drive.fixture.hash,"failure preserves original")
            let corrupt = folder.appendingPathComponent("invalid.m4a")
            try Data(repeating:0x55,count:2048).write(to:corrupt)
            try await mustFail("reject undecodable compact file before switching pins") {
                _ = try await cache.installCompact(corrupt,track:ref,smallerThan:local.audio.bytes)
            }
            try FileManager.default.removeItem(at:corrupt)
            try check(try await cache.verified(ref)?.digest == drive.fixture.hash,"invalid compact preserves playable original")
            mark("Installing validated AAC copy")
            let size = try await cache.installCompact(temp,track:ref,smallerThan:local.audio.bytes)
            let copy = try await cache.compactAudio(ref)
            try check(copy?.audio.bytes == size && size < local.audio.bytes,"only derivative is smaller")
            try check(copy?.audio.digest == "","derived audio has no original fingerprint")
            if let copy {
                mark("Checking AAC playback duration")
                let duration = try await AVURLAsset(url:copy.audio.url).load(.duration)
                try check(abs(duration.seconds - 24) < 0.1,"AAC copy has the same playback duration")
            } else { throw Failure("compact copy missing") }
            try await cache.keepCloudOnly(ref)
            try check(try await cache.verified(ref) != nil,"active originals keep their lease")
            try check(try await cache.compactAudio(ref) == nil,"cloud-only does not open a stale copy")
        }
        mark("Checking cloud-only playback after removing the AAC copy")
        let streaming = try await CloudAudioReader.open(ref,account:drive.account,cache:cache,
                                                        streamingOnly:true,transport:stub)
        try check(try await streaming.prime() == bytes.count,"cloud-only prime")
        try check(try await streaming.read(offset:Int64(bytes.count - 32),count:32) == bytes.suffix(32),"cloud-only range seek")
        try await mustFail("cloud-only forbids materialization") { _ = try await streaming.materialize() }
        for _ in 0..<40 {
            if try await cache.usage() == CloudAudioCache.Usage() { break }
            try await Task.sleep(nanoseconds:25_000_000)
        }
        try check(try await cache.usage() == CloudAudioCache.Usage(),"cloud-only leaves no permanent audio bytes")
    }

    private func verifyEviction(_ cache: CloudAudioCache, _ ref: CloudTrack) async throws {
        var other = ref
        other.file.id = "evict"
        var lease: CloudLease? = try await cache.acquire(other)
        try check(lease != nil,"lease")
        _ = try await cache.store(Data([1,2,3]),index:0,total:3,track:other)
        lease = nil
        try await Task.sleep(nanoseconds:50_000_000)
        try await cache.trim(limit:0)
        try check(try await cache.read(other,index:0,total:3) == nil,"evict inactive")
    }

    private func backups(_ slot: CloudAccount, _ bytes: Data) async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:root,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:root) }
        let id = UUID()
        var song = SavedTrack(id:id,title:"Fixture",filename:id.uuidString + ".wav",
                              fingerprint:CloudHash.hex(SHA256.hash(data:bytes)),duration:24)
        song.favorite = true
        song.best = 2600
        song.userLyrics = "[00:01.00]Test"
        try bytes.write(to:root.appendingPathComponent(song.filename))
        let playlist = SongPlaylist(name:"Sample",fingerprints:[song.fingerprint])
        var state = CloudSnapshot(tracks:[song],playlists:[playlist],accounts:[slot],history:[])
        var uploaded = Data()
        try await CloudUploadPart.send(root.appendingPathComponent(song.filename),size:Int64(bytes.count),chunk:256 << 10) { part in
            try check(part.offset == uploaded.count,"upload position")
            uploaded.append(part.bytes)
            let response = HTTPURLResponse(url:URL(string:"https://example.org")!,statusCode:part.final ? 201 : 308,
                httpVersion:nil,headerFields:["Range":"bytes=0-\(part.next - 1)"])!
            try part.check(response,body:Data(),google:true)
        }
        try check(uploaded == bytes,"multipart upload")
        try await mustFail("S3 embedded error") {
            _ = try S3UploadResult.parse(Data("<Error><Code>InternalError</Code></Error>".utf8),complete:true)
        }
        let source = root.appendingPathComponent("copy.spectrum")
        try SpectrumArchive.create(state:state,folder:root,destination:source,audio:true,statistics:false)
        let stage = try SpectrumArchive.stage(source)
        defer { stage.discard() }
        let restored = stage.manifest.state
        try check(restored.tracks.first?.best == 0 && restored.history == nil,"statistics opt out")
        try check(restored.accounts?.first?.enabled == false,"account authorization not transferred")
        let empty = CloudSnapshot(tracks:[],playlists:[])
        var plan = CloudRestorePlan.plan(restored,local:empty,options:.init())
        try check(plan.state.tracks.first?.favorite == true && plan.state.playlists.first?.fingerprints == [song.fingerprint],"playlist restoration")
        let dest = root.appendingPathComponent("restored")
        try fm.createDirectory(at:dest,withIntermediateDirectories:false)
        let transaction = try CloudRestoreTransaction()
        try transaction.install(stage,plan:&plan,folder:dest)
        let extracted = dest.appendingPathComponent(song.filename)
        try check(try Data(contentsOf:extracted) == bytes,"full restore")
        try transaction.rollback()
        try check(!fm.fileExists(atPath:extracted.path),"rollback")
        let alternateID = UUID()
        let alternate = SavedTrack(id:alternateID,title:"Reimport",filename:alternateID.uuidString + ".wav",
                                   fingerprint:song.fingerprint,duration:24)
        try bytes.write(to:dest.appendingPathComponent(alternate.filename))
        let metadataOnly = root.appendingPathComponent("metadata.spectrum")
        try SpectrumArchive.create(state:state,folder:root,destination:metadataOnly,audio:false,statistics:false)
        let metadata = try SpectrumArchive.stage(metadataOnly)
        defer { metadata.discard() }
        var replace = CloudRestorePlan.plan(metadata.manifest.state,local:.init(tracks:[alternate],playlists:[]),
                                            options:.init(replace:true))
        try check(replace.mapping[song.id] == alternateID && replace.state.tracks.first?.filename == alternate.filename,
                  "existing local audio lost during metadata-only replacement")
        let relink = try CloudRestoreTransaction()
        try relink.install(metadata,plan:&replace,folder:dest)
        try check(replace.state.tracks.first?.unavailable == false,"verified replacement audio not found")
        relink.finish()
        var legacy = stage.manifest
        legacy.version = 1
        try legacy.migrate()
        try check(legacy.version == 2 && legacy.state.playback != nil,"migration")
        var bad = try Data(contentsOf:source)
        bad[bad.count-1] ^= 0x80
        let corrupt = root.appendingPathComponent("bad.spectrum")
        try bad.write(to:corrupt)
        try await mustFail("blob checksum") { _ = try SpectrumArchive.stage(corrupt) }
        try bad.prefix(50).write(to:corrupt)
        try await mustFail("truncation") { _ = try SpectrumArchive.stage(corrupt) }
        var traversal = state
        traversal.tracks[0].filename = "../escape"
        try await mustFail("path traversal") { try traversal.validate() }
        let base = try CloudSyncManager.stamp(state,previous:[:],device:UUID())
        var removed = empty
        removed.changes = try CloudSyncManager.stamp(empty,previous:base,device:UUID())
        state.tracks[0].userTitle = "Concurrent edit"
        state.changes = try CloudSyncManager.stamp(state,previous:base,device:UUID())
        let merged = try CloudSyncManager.merge(local:state,remote:removed)
        try check(merged.state.tracks.isEmpty && merged.state.playlists.isEmpty,"delete vs edit")
        var stale = state
        stale.tracks[0].userArtist = "Offline edit"
        stale.changes = try CloudSyncManager.stamp(stale,previous:state.changes!,device:UUID())
        let delayed = try CloudSyncManager.merge(local:merged.state,remote:stale)
        try check(delayed.state.tracks.isEmpty,"late offline edits cannot resurrect a song")
        var mismatch = state
        mismatch.tracks[0].title = "Unrecorded change"
        try await mustFail("inconsistent ledger") { _ = try CloudSyncManager.merge(local:merged.state,remote:mismatch) }
        let again = try CloudSyncManager.merge(local:merged.state,remote:state)
        try check(!again.changed && again.state.tracks.isEmpty,"tombstone idempotence")
    }

    private func gameplay(_ drive: TestDrive, _ ref: CloudTrack) async throws {
        let reader = try await CloudAudioReader.open(ref,account:drive.account,
            transport:AudioRangeFetcher(file:ref.file,provider:drive))
        let local = try await reader.materialize()
        try check(local.audio.digest == drive.fixture.hash,"cache before analysis")
        var song = SavedTrack(id:UUID(),title:"Rhythm",filename:ref.filename,fingerprint:ref.key,duration:0)
        song.cloud = ref
        game.songLibrary.tracks = [song]
        game.select(song)
        try check(game.loading && game.cloudPreparation.running && game.canCancelAnalysis,"cache state")
        game.cancelAnalysis()
        try await waitForGame()
        try check(game.cloudPreparation.retry == song.id && game.selectedTrackID == nil,"cancel and retry")
        var engines = [ChartEngine]()
        let capture = game.$analysisEngine.compactMap { $0 }.sink { engines.append($0) }
        game.playOrRetry()
        try await waitForGame()
        try check(game.chartPlayable && game.currentFingerprint == drive.fixture.hash,"adaptive ready \(game.status)")
        game.setChartEngine(.phonon)
        try await waitForGame()
        try check(game.chartPlayable && game.chartEngine == .phonon,"phonon ready \(game.status)")
        try check(engines.contains(.adaptive) && engines.contains(.phonon),"engine transitions")
        capture.cancel()
        let playback = OfflinePlayback()
        playback.attach(game)
        try check(!playback.playing && !playback.loading,"browse is passive")
        playback.resume()
        for _ in 0..<120 where !playback.playing && playback.error == nil { try await Task.sleep(nanoseconds:50_000_000) }
        try check(playback.playing && playback.error == nil,"offline AVPlayer")
        playback.seek(5)
        playback.pause()
        playback.cycleRepeat()
        let reopened = OfflinePlayback()
        reopened.attach(game)
        try check(reopened.queue.current == song.id && reopened.queue.repeatMode == .all,
                  "new player restores the queue and repeat mode")
        try check(!reopened.playing && !reopened.loading,"restoring a queue must not autoplay")
        playback.stop()
        let localID = UUID()
        let item = SavedTrack(id:localID,title:"Restored local",filename:localID.uuidString + ".wav",
                              fingerprint:drive.fixture.hash,duration:24)
        let path = try SongLibrary.trackFolder().appendingPathComponent(item.filename)
        try FileManager.default.copyItem(at:local.audio.url,to:path)
        defer { try? FileManager.default.removeItem(at:path) }
        game.songLibrary.tracks = [item]
        var bookmark = CloudPlaybackState()
        bookmark.queue.reconcile([item.id])
        bookmark.queue.select(item.id)
        bookmark.position = 5
        bookmark.modified = Date(timeIntervalSince1970:30)
        CloudPlaybackHistory.shared.restore(bookmark)
        let paused = OfflinePlayback()
        paused.attach(game)
        for _ in 0..<120 where paused.loading { try await Task.sleep(nanoseconds:50_000_000) }
        try check(paused.error == nil && !paused.playing && !paused.loading && paused.clock.time == 5,
                  "paused local restore")
        try check(CloudPlaybackHistory.shared.value.modified == bookmark.modified,"passive restore produced a sync edit")
    }
    private func waitForGame() async throws {
        for _ in 0..<1200 where game.loading { try await Task.sleep(nanoseconds:50_000_000) }
        try check(!game.loading,"game preparation timeout")
    }
}
