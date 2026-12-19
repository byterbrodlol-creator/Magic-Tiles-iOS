import Foundation

@main enum PlaylistFoldersTests {
    static func main() throws {
        let a = PlaylistFolders.Folder(name: "A", parent: nil)
        let b = PlaylistFolders.Folder(name: "B", parent: a.id)
        let c = PlaylistFolders.Folder(name: "C", parent: b.id)
        var tree = PlaylistFolders(folders: [a,b,c])
        let list = UUID()
        tree.move(list, into: b.id)
        tree.move(a.id, into: c.id)
        tree.move(b.id, into: b.id)
        precondition(tree.ancestors(c.id).map(\.name) == ["A","B","C"])
        let data = try JSONEncoder().encode(tree)
        tree = try JSONDecoder().decode(PlaylistFolders.self, from: data)
        precondition(tree.locations[list] == b.id)
        tree.removeFolder(b.id)
        precondition(tree.locations[list] == a.id && tree.folder(c.id)?.parent == a.id)
        tree.removeFolder(a.id)
        precondition(tree.locations.isEmpty && tree.folder(c.id)?.parent == nil)
        tree.move(list, into: UUID())
        precondition(tree.locations.isEmpty)
    }
}
