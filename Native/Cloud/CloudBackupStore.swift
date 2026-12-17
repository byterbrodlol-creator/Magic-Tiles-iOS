import Foundation

struct CloudVersion: Identifiable {
    let name: String
    var local: URL?
    var file: CloudFile?
    var account: CloudAccount?
    var id: String { (account?.id.uuidString ?? "local") + (file?.id ?? name) }
    var device: UUID? {
        let parts = name.split(separator:"_")
        guard name.hasPrefix("SpectrumSync_"), parts.count == 4 else { return nil }
        return UUID(uuidString:String(parts[1]))
    }
}

struct CloudSyncResult {
    var state: CloudSnapshot
    var staged: [StagedSpectrum] = []
    var winners: [UUID:URL] = [:]
    var modified = false
    var consumed: [String] = []
    var failures: [UUID:String] = [:]
}

actor CloudBackupStore {
    static let shared = CloudBackupStore()
    private let disk = FileManager.default
    private let device: UUID
    private let uploadKey = "MT.cloud.uploaded.v1"

    init() {
        let key = "MT.cloud.replica.v1"
        device = UserDefaults.standard.string(forKey:key).flatMap(UUID.init(uuidString:)) ?? UUID()
        UserDefaults.standard.set(device.uuidString,forKey:key)
    }
    private func folder() throws -> URL {
        let root = try disk.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        let dir = root.appendingPathComponent("SpectrumBackups",isDirectory:true)
        try disk.createDirectory(at:dir,withIntermediateDirectories:true)
        return dir
    }
    private func name(_ prefix: String) -> String {
        prefix + "_" + String(Int64(Date().timeIntervalSince1970 * 1000)) + "_" + UUID().uuidString + ".spectrum"
    }
    func write(_ state: CloudSnapshot, prefix: String, audio: Bool, statistics: Bool) throws -> URL {
        let dir = try folder()
        let url = dir.appendingPathComponent(name(prefix))
        try SpectrumArchive.create(state:state,folder:SongLibrary.trackFolder(),destination:url,audio:audio,statistics:statistics)
        if prefix == "SpectrumAuto" {
            let older = try disk.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil)
                .filter { $0.lastPathComponent.hasPrefix("SpectrumAuto_") }.sorted { $0.lastPathComponent > $1.lastPathComponent }
            for previous in older.dropFirst(10) { try? disk.removeItem(at:previous) }
        }
        return url
    }
    func localVersions() throws -> [CloudVersion] {
        try disk.contentsOfDirectory(at:folder(),includingPropertiesForKeys:[.contentModificationDateKey])
            .filter { $0.pathExtension == "spectrum" }
            .map { CloudVersion(name:$0.lastPathComponent,local:$0) }.sorted { $0.name > $1.name }
    }

    private func remote(_ account: CloudAccount, sync: Bool) async throws -> [CloudVersion] {
        let provider = try account.provider()
        let path: String
        if account.kind.system {
            guard let first = account.folders.first else { throw CloudError.permission }
            path = first.path
        } else { path = account.root }
        var cursor: String?
        var visited = Set<String>(), found = [CloudVersion]()
        repeat {
            try Task.checkCancellation()
            let page = try await provider.page(path,cursor:cursor)
            for file in page.items where !file.directory && file.ext == "spectrum" && file.name.hasPrefix("Spectrum") {
                let item = CloudVersion(name:file.name,file:file,account:account)
                if (item.device != nil) == sync { found.append(item) }
            }
            cursor = page.cursor
            if let cursor, !visited.insert(cursor).inserted { throw CloudError.corrupt }
        } while cursor != nil
        return found.sorted { $0.name > $1.name }
    }
    func versions(_ account: CloudAccount) async throws -> [CloudVersion] {
        try await remote(account,sync:false)
    }

    func stage(_ version: CloudVersion) async throws -> StagedSpectrum {
        if let source = version.local {
            let access = source.startAccessingSecurityScopedResource()
            defer { if access { source.stopAccessingSecurityScopedResource() } }
            var result: Result<StagedSpectrum,Error>?
            var error: NSError?
            NSFileCoordinator().coordinate(readingItemAt:source,options:.withoutChanges,error:&error) { url in
                result = Result { try SpectrumArchive.stage(url) }
            }
            if let error { throw error }
            guard let result else { throw CloudError.missing }
            return try result.get()
        }
        guard let file = version.file, let slot = version.account else { throw CloudError.missing }
        let url = try await CloudFileTransfer.download(file,provider:slot.provider(),limit:SpectrumArchive.maxSize)
        defer { try? disk.removeItem(at:url) }
        return try SpectrumArchive.stage(url)
    }

    /// Bound parallel uploads regardless of the number of enabled slots.
    func upload(_ url: URL, to accounts: [CloudAccount]) async -> [UUID:String] {
        var failures = [UUID:String]()
        await withTaskGroup(of:(UUID,String?).self) { group in
            var iterator = accounts.makeIterator()
            func submit(_ account: CloudAccount) {
                group.addTask {
                    do {
                        try Task.checkCancellation()
                        try await account.provider().upload(url,name:url.lastPathComponent)
                        return (account.id,nil)
                    } catch { return (account.id,(error as? CloudError)?.key ?? "Cloud request failed") }
                }
            }
            for _ in 0..<2 { if let item = iterator.next() { submit(item) } }
            while let (id,reason) = await group.next() {
                failures[id] = reason
                if let item = iterator.next() { submit(item) }
            }
        }
        return failures
    }

    func restore(_ version: CloudVersion, local: CloudSnapshot, options: CloudRestoreOptions,
                 commit: @MainActor (CloudRestorePlan) throws -> Void) async throws {
        let staged = try await stage(version)
        defer { staged.discard() }
        var plan = CloudRestorePlan.plan(staged.manifest.state,local:local.withLinkedMaps(),options:options)
        try plan.state.validate()
        if options.replace { _ = try write(local,prefix:"SpectrumSafety",audio:true,statistics:true) }
        let transaction = try CloudRestoreTransaction()
        do {
            try transaction.install(staged,plan:&plan,folder:SongLibrary.trackFolder())
            try Task.checkCancellation()
            try await commit(plan)
            transaction.finish()
        } catch { try transaction.rollback(); throw error }
    }

    private func collect(_ local: CloudSnapshot, accounts: [CloudAccount]) async throws -> CloudSyncResult {
        let ledger: [String:CloudStamp] = LocalProgressStore.read(CloudSyncManager.key,fallback:[:])
        var result = CloudSyncResult(state:local)
        result.state.changes = try CloudSyncManager.stamp(local,previous:ledger,device:device)
        var latest: [UUID:CloudVersion] = [:]
        do {
            for account in accounts {
                let versions: [CloudVersion]
                do { versions = try await remote(account,sync:true) }
                catch {
                    try Task.checkCancellation()
                    result.failures[account.id] = (error as? CloudError)?.key ?? "Cloud request failed"
                    continue
                }
                for version in versions {
                    guard let id = version.device, id != device, version.name > (latest[id]?.name ?? "") else { continue }
                    latest[id] = version
                }
            }
            let consumed = UserDefaults.standard.stringArray(forKey:"MT.cloud.lastSyncFiles") ?? []
            for item in latest.values.sorted(by:{ $0.name < $1.name }) where !consumed.contains(item.name) {
                let staged = try await stage(item)
                result.staged.append(staged)
                guard staged.manifest.syncDevice == item.device else { throw CloudError.corrupt }
                let merge = try CloudSyncManager.merge(local:result.state,remote:staged.manifest.state)
                for id in merge.remoteSongs { result.winners[id] = staged.directory }
                if merge.changed { result.modified = true }
                result.state = merge.state
            }
            result.consumed = latest.values.map(\.name)
            return result
        } catch { result.staged.forEach { $0.discard() }; throw error }
    }

    func synchronize(_ local: CloudSnapshot, accounts: [CloudAccount],
                     commit: @MainActor (CloudRestorePlan) throws -> Void) async throws -> [UUID:String] {
        let result = try await collect(local.withLinkedMaps(),accounts:accounts)
        defer { result.staged.forEach { $0.discard() } }
        var plan = CloudRestorePlan(state:result.state,mapping:[:],folders:[.library,.art,.maps,.settings,.playback,.accounts,.playlists,.favorites],replace:false)
        if result.modified {
            if result.state.playback?.modified == local.playback?.modified { plan.folders.remove(.playback) }
            if result.state.accounts == local.accounts { plan.folders.remove(.accounts) }
            if result.state.preferences == local.preferences && result.state.themes == local.themes {
                plan.folders.remove(.settings)
            }
            let transaction = try CloudRestoreTransaction()
            do {
                for stage in result.staged {
                    plan.mapping = Dictionary(uniqueKeysWithValues:result.winners.filter { $0.value == stage.directory }.keys.map { ($0,$0) })
                    plan.replace = true
                    try transaction.install(stage,plan:&plan,folder:SongLibrary.trackFolder(),checkLocalAudio:false)
                }
                plan.replace = false
                try Task.checkCancellation()
                try await commit(plan)
                transaction.finish()
            } catch { try transaction.rollback(); throw error }
        }
        if result.modified {
            // Queue reconciliation and removal from playlists may change dependent records.
            plan.state.changes = try CloudSyncManager.stamp(plan.state,previous:plan.state.changes ?? [:],device:device)
        }
        let stamps = plan.state.changes ?? [:]
        LocalProgressStore.write(stamps,key:CloudSyncManager.key)
        UserDefaults.standard.set(result.consumed,forKey:"MT.cloud.lastSyncFiles")
        let digest = try CloudSyncManager.digest(stamps)
        var sent = UserDefaults.standard.dictionary(forKey:uploadKey) as? [String:String] ?? [:]
        let needed = accounts.filter { result.failures[$0.id] == nil && sent[$0.id.uuidString] != digest }
        guard !needed.isEmpty else { return result.failures }
        let name = name("SpectrumSync_" + device.uuidString)
        let temp = disk.temporaryDirectory.appendingPathComponent(name)
        defer { try? disk.removeItem(at:temp) }
        try SpectrumArchive.create(state:plan.state,folder:SongLibrary.trackFolder(),destination:temp,
                                   audio:false,statistics:false,syncDevice:device)
        var failures = await upload(temp,to:needed)
        failures.merge(result.failures) { _,error in error }
        for account in needed where failures[account.id] == nil { sent[account.id.uuidString] = digest }
        UserDefaults.standard.set(sent,forKey:uploadKey)
        return failures
    }
}
