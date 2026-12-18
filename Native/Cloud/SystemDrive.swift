import Foundation

/// A slot is a collection of scoped bookmarks. It cannot change the device Apple ID.
struct SystemDrive: CloudMusicProvider {
    let account: CloudAccount

    static func bookmark(_ url: URL, account: CloudAccount, id: UUID) async throws -> CloudFolder {
        guard url.startAccessingSecurityScopedResource() else { throw CloudError.permission }
        defer { url.stopAccessingSecurityScopedResource() }
        var error: NSError?
        var bookmark: Result<Data,Error>?
        NSFileCoordinator().coordinate(readingItemAt:url,options:.withoutChanges,error:&error) { selected in
            bookmark = Result { try selected.bookmarkData(options:.minimalBookmark,includingResourceValuesForKeys:nil,relativeTo:nil) }
        }
        if let error { throw error }
        guard let bookmark else { throw CloudError.login }
        try CloudVault(account,folder:id).save(try bookmark.get())
        return CloudFolder(id:id,path:id.uuidString,title:url.lastPathComponent)
    }

    static func access<T>(_ folder: CloudFolder, account: CloudAccount, path: String, writing: Bool = false,
                          _ body: (URL) throws -> T) throws -> T {
        guard account.kind.system, account.enabled, account.folders.contains(folder) else { throw CloudError.permission }
        var stale = false
        let root = try URL(resolvingBookmarkData:CloudVault(account,folder:folder.id).read(),options:.withoutUI,relativeTo:nil,bookmarkDataIsStale:&stale)
        guard !stale, root.startAccessingSecurityScopedResource() else { throw CloudError.login }
        defer { root.stopAccessingSecurityScopedResource() }
        let components = path.split(separator:"/").map(String.init)
        guard components.first == folder.id.uuidString, components.dropFirst().allSatisfy(\.safeLeaf) else { throw CloudError.address }
        let selected = components.dropFirst().reduce(root) { $0.appendingPathComponent($1) }
        let base = root.resolvingSymlinksInPath().standardizedFileURL
        let actual = selected.resolvingSymlinksInPath().standardizedFileURL
        guard actual == base || actual.path.hasPrefix(base.path + "/") else { throw CloudError.address }
        var error: NSError?
        var result: Result<T,Error>?
        let coordinator = NSFileCoordinator()
        if writing {
            coordinator.coordinate(writingItemAt:selected,options:[],error:&error) { url in
                result = Result { try body(url) }
            }
        } else {
            coordinator.coordinate(readingItemAt:selected,options:.withoutChanges,error:&error) { url in
                result = Result { try body(url) }
            }
        }
        if let error { throw error }
        guard let result else { throw CloudError.missing }
        return try result.get()
    }

    private func folder(_ path: String) throws -> CloudFolder {
        guard account.enabled, let folder = account.folders.first(where:{ $0.id.uuidString == path.split(separator:"/").first.map(String.init) }) else {
            throw CloudError.missing
        }
        return folder
    }

    func page(_ path: String, cursor: String?) async throws -> CloudPage {
        try Self.access(folder(path),account:account,path:path) { directory in
            let keys: Set<URLResourceKey> = [.isDirectoryKey,.fileSizeKey,.contentModificationDateKey,.isSymbolicLinkKey,.isRegularFileKey]
            let urls = try FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:Array(keys),options:[.skipsHiddenFiles,.skipsPackageDescendants])
            var files = [CloudFile]()
            for url in urls {
                try Task.checkCancellation()
                let values = try url.resourceValues(forKeys:keys)
                guard values.isSymbolicLink != true, values.isDirectory == true || values.isRegularFile == true,
                      url.lastPathComponent.safeLeaf else { continue }
                let key = path + "/" + url.lastPathComponent
                let size = values.fileSize.map(Int64.init)
                let revision = "\(values.contentModificationDate?.timeIntervalSince1970 ?? 0):\(size ?? -1)"
                files.append(CloudFile(id:key,name:url.lastPathComponent,revision:revision,bytes:size,directory:values.isDirectory == true))
            }
            return CloudPage(items:files)
        }
    }

    func source(_ file: CloudFile, refresh: Bool) async throws -> CloudSource {
        .scoped(try folder(file.path),file.path)
    }

    func upload(_ url: URL, name: String) async throws {
        guard account.enabled, (account.backup || account.sync), name.safeLeaf, let folder = account.folders.first else { throw CloudError.permission }
        try Self.access(folder,account:account,path:folder.path + "/" + name,writing:true) { destination in
            let manager = FileManager.default
            let tmp = destination.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString)
            defer { try? manager.removeItem(at:tmp) }
            try manager.copyItem(at:url,to:tmp)
            try manager.moveItem(at:tmp,to:destination)
        }
    }
}

extension CloudAccount {
    func provider() throws -> any CloudMusicProvider {
        guard enabled else { throw CloudError.login }
        switch kind {
        case .iCloud,.files: return SystemDrive(account:self)
        case .s3,.dav,.nextcloud: return ServerDrive(account:self)
        case .mega:
            #if canImport(CloudMega)
            return MegaDrive(account:self)
            #else
            throw CloudError.configuration
            #endif
        case .retiredOneDrive: throw CloudError.unsupported
        case .google,.yandex,.dropbox: return RESTDrive(account:self)
        }
    }
}
