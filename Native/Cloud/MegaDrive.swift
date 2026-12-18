import Foundation

enum MegaConfiguration {
    static var available: Bool {
        #if canImport(CloudMega)
        return true
        #else
        return false
        #endif
    }

    // The pinned SDK ignores the legacy app key. Keep a project-owned override
    // for compatibility, but use an empty key rather than borrowing someone else's.
    static var appKey: String {
        (Bundle.main.object(forInfoDictionaryKey:"CloudMegaAppKey") as? String)?
            .trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
    }

    static func login(_ account: CloudAccount, email: String, password: String, code: String, write: Bool) async throws {
        #if canImport(CloudMega)
        try await MegaSessions.shared.login(account,email:email,password:password,code:code,write:write)
        #else
        throw CloudError.configuration
        #endif
    }
    static func logout(_ id: UUID) async {
        #if canImport(CloudMega)
        await MegaSessions.shared.logout(id)
        #endif
    }
}

#if canImport(CloudMega)
import CloudMega

private final class MegaTransferCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var operation: CMOperation?
    private var stopped = false
    func install(_ operation: CMOperation) {
        lock.lock()
        self.operation = operation
        let cancelNow = stopped
        lock.unlock()
        if cancelNow { operation.cancel() }
    }
    func cancel() {
        lock.lock()
        stopped = true
        let current = operation
        lock.unlock()
        current?.cancel()
    }
}

/// One SDK instance per account. Only dumpSession is persisted.
private actor MegaSessions {
    static let shared = MegaSessions()
    private var drives: [UUID:CMDrive] = [:]
    private var restoring: [UUID:Task<CMDrive,Error>] = [:]

    private func open(session: String? = nil, email: String = "", password: String = "", code: String = "") async throws -> (CMDrive,String) {
        guard let drive = CMDrive(key:MegaConfiguration.appKey) else { throw CloudError.configuration }
        let token: String? = await withCheckedContinuation { result in
            drive.open(session:session,email:email,password:password,code:code) { result.resume(returning:$0) }
        }
        try Task.checkCancellation()
        guard let token else { throw CloudError.login }
        return (drive, token)
    }
    func login(_ account: CloudAccount, email: String, password: String, code: String, write: Bool) async throws {
        let (drive,token) = try await open(email:email,password:password,code:code)
        try await CloudAuthManager.shared.store(CloudCredentials(secret:token,write:write),account)
        logout(account.id)
        drives[account.id] = drive
    }
    func logout(_ id: UUID) {
        restoring.removeValue(forKey:id)?.cancel()
        drives.removeValue(forKey:id)?.logout()
    }
    func drive(_ account: CloudAccount) async throws -> CMDrive {
        if let drive = drives[account.id] { return drive }
        if let pending = restoring[account.id] { return try await pending.value }
        let task = Task {
            let session = try await CloudAuthManager.shared.credentials(account)
            let (drive,_) = try await open(session:session.secret)
            drives[account.id] = drive
            return drive
        }
        restoring[account.id] = task
        defer { restoring[account.id] = nil }
        return try await task.value
    }
}

struct MegaDrive: CloudMusicProvider {
    let account: CloudAccount
    func page(_ path: String, cursor: String?) async throws -> CloudPage {
        let drive = try await MegaSessions.shared.drive(account)
        guard let nodes = drive.list(parent:path) else { throw CloudError.missing }
        return CloudPage(items:nodes.compactMap { node in
            guard let id = node["id"] as? String, let name = node["name"] as? String, name.safeLeaf else { return nil }
            return CloudFile(id:id,name:name,revision:node["version"] as? String ?? "",
                             bytes:(node["bytes"] as? NSNumber)?.int64Value,directory:node["folder"] as? Bool == true)
        })
    }
    func source(_ file: CloudFile, refresh: Bool) async throws -> CloudSource {
        let drive = try await MegaSessions.shared.drive(account)
        guard let handle = UInt64(file.id) else { throw CloudError.missing }
        return .sdk { offset, count in
            let stop = MegaTransferCancellation()
            return try await withTaskCancellationHandler(operation: {
                let bytes: Data? = await withCheckedContinuation { result in
                    stop.install(drive.read(node:handle,offset:offset,count:count) { result.resume(returning:$0) })
                }
                try Task.checkCancellation()
                guard let bytes, bytes.count == count else { throw CloudError.corrupt }
                return bytes
            },onCancel:{ stop.cancel() })
        }
    }
    func upload(_ url: URL, name: String) async throws {
        let auth = try await CloudAuthManager.shared.credentials(account)
        guard (account.backup || account.sync), auth.write, name.safeLeaf else { throw CloudError.permission }
        let drive = try await MegaSessions.shared.drive(account)
        let stop = MegaTransferCancellation()
        let success: Bool = await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { result in
                stop.install(drive.write(path:url.path,name:name) { result.resume(returning:$0) })
            }
        },onCancel:{ stop.cancel() })
        try Task.checkCancellation()
        if !success { throw CloudError.missing }
    }
}
#endif
