import Foundation

@main struct PlayerArtistCatalogTests {
    static func main() throws {
        testRelatedArtists()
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
        precondition(choose([canonical,unrelated], "Последний альбом", "Noize MC", nil, nil)?.id == 428168987)
        precondition(choose([canonical,duplicateEdition], "Последний альбом", "Noize MC", 20, nil) == nil)
        precondition(choose([canonical,duplicateEdition], "Последний альбом", "Noize MC", 20, "2015-01-01")?.id == 428168987)
        precondition(choose([canonical], "Последний альбом", "Noize MC", 21, nil) == nil)
        precondition(PlayerArtistCatalog.trustedDeezerArtwork(URL(string:"https://cdn-images.dzcdn.net/example.jpg")) != nil)
        precondition(PlayerArtistCatalog.trustedDeezerArtwork(URL(string:"https://evil-dzcdn.net/example.jpg")) == nil)
        precondition(PlayerArtistCatalog.trustedArtwork(URL(string:"https://evil-mzstatic.com/example.jpg")) == nil)
        print("Artist catalogue, preview URL rules, and exact related artist/photo matching passed")
    }

    private static func testRelatedArtists() {
        typealias Artist = PlayerArtistCatalog.RelatedArtist
        let photo = URL(string: "https://cdn-images.dzcdn.net/images/artist/237515ab8769461773470b5df923427e/250x250-000000-80-0-0.jpg")
        let current = Artist(id: 148130, name: "Noize MC", picture_medium: nil)
        let first = Artist(id: 1523, name: "Anacondaz", picture_medium: photo)
        let second = Artist(id: 1524, name: "Монеточка", picture_medium: nil)
        let unrelated = Artist(id: 339, name: "Noize MC tribute", picture_medium: nil)
        let collision = Artist(id: 549, name: "NOIZE MC", picture_medium: nil)
        let duplicate = Artist(id: 300, name: "anacondaz", picture_medium: nil)
        precondition(PlayerArtistCatalog.exactRelatedSeed([unrelated, current], name: "Noize MC") == 148130)
        precondition(PlayerArtistCatalog.exactRelatedSeed([current, collision], name: "Noize MC") == nil)
        precondition(PlayerArtistCatalog.exactRelatedSeed([unrelated], name: "Noize MC") == nil)
        let related = PlayerArtistCatalog.filterRelated([first, current, duplicate, first, second],
                                                        excluding: current.id, name: current.name)
        precondition(related.map(\.id) == [first.id, second.id])
        precondition(related[0].portrait == photo && related[1].portrait == nil)
        let gallery = (1000..<1025).map { Artist(id: Int64($0), name: "Artist \($0)", picture_medium: nil) }
        precondition(PlayerArtistCatalog.filterRelated(gallery, excluding: current.id, name: current.name).count == 8)
        let reject = PlayerArtistCatalog.trustedArtistPortrait
        for url in [
            "http://cdn-images.dzcdn.net/images/artist/237515ab8769461773470b5df923427e/250x250-000000-80-0-0.jpg",
            "https://cdn-images.dzcdn.net/images/cover/237515ab8769461773470b5df923427e/250x250-000000-80-0-0.jpg",
            "https://cdn-images.dzcdn.net/images/artist//250x250-000000-80-0-0.jpg",
            "https://cdn-images.dzcdn.net.bad.net/images/artist/237515ab8769461773470b5df923427e/250x250-000000-80-0-0.jpg"
        ] { precondition(reject(URL(string: url)) == nil) }
        precondition(PlayerArtistCatalog.exactArtistArticle("Cream (band)", for: "Cream"))
        precondition(!PlayerArtistCatalog.exactArtistArticle("Cream (album)", for: "Cream"))
        precondition(!PlayerArtistCatalog.exactArtistArticle("Ice Cream", for: "Cream"))
        precondition(PlayerArtistCatalog.identifiesArtist("Cream were a British rock band formed in 1966."))
        precondition(PlayerArtistCatalog.identifiesArtist("Anacondaz — российская рэп-рок-группа."))
        precondition(!PlayerArtistCatalog.identifiesArtist("Cream is a 1991 single by singer Prince."))
        precondition(!PlayerArtistCatalog.identifiesArtist("Cream is an album by American rock band Example."))
    }
}
