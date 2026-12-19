import Foundation

@main struct OnlineMusicCatalogTests {
    static func main() throws {
        let payload = Data(#"{"data":[{"id":"abc1","title":"Free","user":{"name":"Artist"},"is_downloadable":true},{"id":"abc2","title":"Gated","user":{"name":"Artist"},"is_downloadable":true,"download_conditions":{"x":1},"is_stream_gated":true},{"id":"../bad","title":"Bad","user":{"name":"Artist"}}]}"#.utf8)
        let tracks = try OnlineMusicCatalog.decode(payload, source: .audius)
        precondition(tracks.count == 2)
        precondition(tracks[0].canDownload && tracks[0].canStream)
        precondition(!tracks[1].canDownload && !tracks[1].canStream)
        precondition(OnlineMusicCatalog.audioURL(tracks[1], download: true) == nil)
        // A provider metadata addition must not discard an entire recommendation page.
        let mixedArtwork = Data(#"{"data":[{"id":"a","title":"With art","user":{"name":"Artist"},"artwork":{"480x480":"https://assets.audius.co/m.jpg","150x150":"https://assets.audius.co/s.jpg","mirrors":["https://mirror.example"]}},{"id":"b","title":"Broken thumbnail","user":{"name":"Artist"},"artwork":{"480x480":[0],"mirrors":[]}},{"id":"c","title":"No thumbnail","user":{"name":"Artist"},"artwork":null}]}"#.utf8)
        let extended = try OnlineMusicCatalog.decode(mixedArtwork, source: .audius)
        precondition(extended.map(\.remoteID) == ["a", "b", "c"])
        precondition(extended[0].artwork?.lastPathComponent == "m.jpg")
        precondition(extended[1].artwork == nil && extended[2].artwork == nil)
        let saavn = Data(#"{"data":{"results":[{"id":"a1","name":"Song","url":"https://www.jiosaavn.com/song/test/a1","artists":{"primary":[{"name":"Artist"}]}},{"id":"a2","name":"Bad","url":"https://jiosaavn.com.evil.example/song/a2"}]}}"#.utf8)
        let results = try OnlineMusicCatalog.decode(saavn, source: .saavn)
        precondition(results.count == 1 && !results[0].canDownload && !results[0].canStream)
        precondition(OnlineMusicCatalog.externalSearch("A & B", youtube: true)?.query?.contains("%26") == true)
        precondition(OnlineMusicCatalog.externalSearch("  ", youtube: false) == nil)
        let soundCloud = OnlineMusicCatalog.externalSearch(String(repeating: "x", count: 200), youtube: false)
        precondition(soundCloud?.host == "soundcloud.com")
        precondition(soundCloud.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.first?.value?.count == 160)
        precondition(OnlineMusicCatalog.audioURL(tracks[0], download: true)?.path.hasSuffix("/download") == true)
        precondition(OnlineMusicCatalog.audioURL(results[0], download: false) == nil)
        print("Online music catalog tests passed")
    }
}
