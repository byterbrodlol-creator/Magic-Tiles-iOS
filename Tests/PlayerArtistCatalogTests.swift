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
        let canonical = PlayerArtistCatalog.DeezerAlbum(id:428168987,title:"Последний альбом",
            artist:.init(name:"Noize MC"),nb_tracks:20,release_date:"2015-01-01")
        let unrelated = PlayerArtistCatalog.DeezerAlbum(id:12,title:"Последний альбом",
            artist:.init(name:"Other artist"),nb_tracks:20,release_date:"2015-01-01")
        let duplicateEdition = PlayerArtistCatalog.DeezerAlbum(id:33,title:"Последний альбом",
            artist:.init(name:"Noize MC"),nb_tracks:20,release_date:"2018-01-01")
        let choose = PlayerArtistCatalog.selectDeezerAlbum
        precondition(choose([canonical,unrelated], "Последний альбом", "Noize MC", 20, nil)?.id == 428168987)
        precondition(choose([canonical,duplicateEdition], "Последний альбом", "Noize MC", 20, nil) == nil)
        precondition(choose([canonical,duplicateEdition], "Последний альбом", "Noize MC", 20, "2015-01-01")?.id == 428168987)
        precondition(choose([canonical], "Последний альбом", "Noize MC", 21, nil) == nil)
        precondition(PlayerArtistCatalog.trustedDeezerArtwork(URL(string:"https://cdn-images.dzcdn.net/example.jpg")) != nil)
        precondition(PlayerArtistCatalog.trustedDeezerArtwork(URL(string:"https://evil-dzcdn.net/example.jpg")) == nil)
        precondition(PlayerArtistCatalog.trustedArtwork(URL(string:"https://evil-mzstatic.com/example.jpg")) == nil)
        print("Artist album partial catalogue and Apple preview rules passed")
    }
}
