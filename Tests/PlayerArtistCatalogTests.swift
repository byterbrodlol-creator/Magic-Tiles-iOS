import Foundation

@main struct PlayerArtistCatalogTests {
    static func main() throws {
        let response = Data("""
        {"results":[
          {"wrapperType":"collection","collectionId":100,"trackCount":6},
          {"wrapperType":"track","kind":"song","artistId":7,"artistName":"Artist","trackId":1,"trackName":"One","previewUrl":"https://audio-ssl.itunes.apple.com/itunes-assets/example.m4a","trackViewUrl":"https://music.apple.com/us/album/album/100?i=1"},
          {"wrapperType":"track","kind":"song","artistId":7,"trackId":2,"trackName":"Broken row"},
          {"wrapperType":"track","kind":"music-video","artistId":7,"artistName":"Artist","trackId":3,"trackName":"Video"},
          {"wrapperType":"track","kind":"song","artistId":7,"artistName":"Artist","trackId":1,"trackName":"Duplicate"},
          {"wrapperType":"track","kind":"song","artistId":7,"artistName":"Artist","trackId":4,"trackName":"Two","previewUrl":"https://bad.example/example.m4a","trackViewUrl":"https://music.apple.com/us/album/album/100?i=4"},
          {"wrapperType":"track","kind":"song","artistId":7,"artistName":"Artist","trackId":5,"trackName":"No store link","previewUrl":"https://audio-ssl.itunes.apple.com/itunes-assets/example.m4a"}
        ]}
        """.utf8)
        let songs = try JSONDecoder().decode(PlayerArtistCatalog.AlbumResponse.self, from: response).songs
        precondition(songs.map(\.id) == [1,4,5])
        precondition(songs[0].promotionalPreview?.host == "audio-ssl.itunes.apple.com")
        precondition(songs[0].promotionStoreURL?.host == "itunes.apple.com")
        precondition(songs[0].promotionStoreURL?.query?.contains("app=itunes") == true)
        precondition(songs[1].promotionalPreview == nil && songs[2].promotionalPreview == nil)
        print("Artist album partial catalogue and Apple preview rules passed")
    }
}
