import Foundation

@main struct OnlineMusicCatalogTests {
    static func main() throws {
        let payload = Data(#"{"data":[{"id":"abc1","title":"Free","user":{"name":"Artist"},"is_downloadable":true},{"id":"abc2","title":"Gated","user":{"name":"Artist"},"is_downloadable":true,"download_conditions":{"x":1},"is_stream_gated":true},{"id":"../bad","title":"Bad","user":{"name":"Artist"}}]}"#.utf8)
        let tracks = try OnlineMusicCatalog.decode(payload, source: .audius)
        precondition(tracks.count == 2)
        precondition(tracks[0].canDownload && tracks[0].canStream)
        precondition(!tracks[1].canDownload && !tracks[1].canStream)
        precondition(OnlineMusicCatalog.audioURL(tracks[1], download: true) == nil)
        let saavn = Data(#"{"data":{"results":[{"id":"a1","name":"Song","url":"https://www.jiosaavn.com/song/test/a1","artists":{"primary":[{"name":"Artist"}]}},{"id":"a2","name":"Bad","url":"https://jiosaavn.com.evil.example/song/a2"}]}}"#.utf8)
        let results = try OnlineMusicCatalog.decode(saavn, source: .saavn)
        precondition(results.count == 1 && !results[0].canDownload && !results[0].canStream)
        precondition(OnlineMusicCatalog.externalSearch("A & B", youtube: true)?.query?.contains("%26") == true)
        print("Online music catalog tests passed")
    }
}
