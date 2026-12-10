import Foundation

// Coordinates security-scoped imports off the main queue. The session owns UI and queue state.
enum AudioImportFiles {
    // Existing selections take precedence over a fingerprint duplicate.
    static func destination(existing:SavedTrack?,duplicate:SavedTrack?,source:URL)->(UUID,String) {
        let id=existing?.id ?? duplicate?.id ?? UUID()
        let filename=existing?.filename ?? duplicate?.filename ?? (id.uuidString+(source.pathExtension.isEmpty ? "":"."+source.pathExtension))
        return (id,filename)
    }

    static func copySelected(_ urls:[URL])->(imported:[(URL,String)],failures:[String]) {
        var errors:[String]=[]
        var copied:[(URL,String)]=[]
        for url in urls {
            let access=url.startAccessingSecurityScopedResource()
            defer {if access{url.stopAccessingSecurityScopedResource()}}
            let dst=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension)
            do{
                var coordinationError:NSError?
                var copyError:Error?
                NSFileCoordinator().coordinate(readingItemAt:url,options:[],error:&coordinationError){readable in
                    do{try FileManager.default.copyItem(at:readable,to:dst)}catch{copyError=error}
                }
                if let error=coordinationError{throw error}
                if let error=copyError{throw error}
                copied.append((dst,url.deletingPathExtension().lastPathComponent))
            }catch{try? FileManager.default.removeItem(at:dst);errors.append(url.lastPathComponent)}
        }
        return (copied,errors)
    }
}
