import Foundation

/// A per-account directory over existing playlist IDs. Reimporting an album
/// updates the same playlist without moving it or duplicating its tracks.
struct PlaylistFolders: Codable {
    struct Folder: Codable, Identifiable {
        var id = UUID()
        var name: String
        var parent: UUID?
    }
    var folders: [Folder] = []
    var locations: [UUID: UUID] = [:]
    // Older per-account directories have no pins key.
    private(set) var pins: [UUID]? = nil

    static func storageKey(owner: String?) -> String {
        "MT.playlistFolders." + (owner.map { "account." + $0 } ?? "local")
    }

    mutating func togglePin(_ id: UUID) {
        if pins?.contains(id) == true { pins?.removeAll { $0 == id } }
        else { pins = (pins ?? []) + [id] }
    }

    mutating func retainPlaylists(_ valid: Set<UUID>) {
        locations = locations.filter { valid.contains($0.key) }
        pins?.removeAll { !valid.contains($0) }
    }

    func folder(_ id: UUID?) -> Folder? { folders.first { $0.id == id } }
    func ancestors(_ id: UUID?) -> [Folder] {
        var seen = Set<UUID>()
        var result: [Folder] = []
        var cursor = id
        while let node = folder(cursor), seen.insert(node.id).inserted {
            result.append(node)
            cursor = node.parent
        }
        return result.reversed()
    }
    func allows(_ id: UUID, in target: UUID?) -> Bool {
        target == nil || (folder(target) != nil && !ancestors(target).contains { $0.id == id })
    }
    mutating func move(_ id: UUID, into parent: UUID?) {
        guard allows(id, in: parent) else { return }
        if let i = folders.firstIndex(where: { $0.id == id }) {
            folders[i].parent = parent
        } else {
            locations[id] = parent
        }
    }
    mutating func removeFolder(_ id: UUID) {
        guard let node = folder(id) else { return }
        folders.removeAll { $0.id == id }
        for i in folders.indices where folders[i].parent == id { folders[i].parent = node.parent }
        for key in Array(locations.keys) where locations[key] == id { locations[key] = node.parent }
    }
}
