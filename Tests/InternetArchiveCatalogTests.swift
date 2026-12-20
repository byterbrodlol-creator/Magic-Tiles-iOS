import Foundation

@main struct InternetArchiveCatalogTests {
    static func main() throws {
        try checkMotionArtwork()
        let listing = Data(#"{"response":{"numFound":27,"docs":[{"identifier":"nice-album","title":["Album"],"creator":["Synth Artist"]},{"identifier":"nice-album"},{"identifier":"../bad"}]}}"#.utf8)
        let page = try InternetArchiveCatalog.parseSearch(listing, page: 1)
        precondition(page.releases.map(\.id) == ["nice-album"] && page.next == 2)
        let release = page.releases[0]
        let payload = Data(#"""
        {
          "metadata":{"mediatype":"audio","creator":["Synth Artist"],"album":"Night Set","licenseurl":"http://creativecommons.org/licenses/by/4.0/"},
          "files":[
            {"name":"tracks/02 Moon.flac","length":77.5,"track":"2/3","artist":"Synth Artist","title":"Moon","source":"original","size":"6253000"},
            {"name":"tracks/02 Moon.mp3","original":"tracks/02 Moon.flac","source":"derivative","length":"1:17"},
            {"name":"tracks/01 Space.mp3","length":"3:05.2","track":"1","title":"Space","source":"original","size":321654},
            {"name":"tracks/04 hidden.wav","private":"true","source":"original"},
            {"name":"../private.mp3","source":"original"},
            {"name":"tracks/03 Earth.m4a","length":"1:25","licenseurl":"https://creativecommons.org/licenses/by-nc-nd/4.0/"},
            {"name":"tracks/04 Large.wav","length":"130","size":"107000000"},
            {"name":"album.zip","source":"original"}
          ]
        }
        """#.utf8)
        let tracks = try InternetArchiveCatalog.parseRecordings(payload, release: release)
        precondition(tracks.count == 4 && tracks[0].title == "Space" && tracks[0].duration == 185.2)
        precondition(tracks[1].format == "flac" && tracks[1].duration == 77.5)
        precondition(tracks[1].canImport && tracks[1].license?.scheme == "https")
        precondition(tracks[1].media?.absoluteString.contains("tracks/02%20Moon.flac") == true)
        precondition(!tracks[2].canImport && tracks[2].canStream)
        precondition(!tracks[3].canImport && tracks[3].canStream)
        precondition(Set(tracks.map(\.id)).count == 4)
        precondition(InternetArchiveCatalog.parseDuration("1:60") == nil)
        precondition(InternetArchiveCatalog.parseDuration("NaN") == nil)
        precondition(InternetArchiveCatalog.fileURL(release: "nice-album", name: "/bad.mp3") == nil)
        precondition(InternetArchiveCatalog.fileURL(release: "..", name: "ok.mp3") == nil)
        precondition(InternetArchiveCatalog.rights("https://creativecommons.org.evil.invalid/licenses/by/4.0/").importing == false)
        let unknown = Data(#"{"metadata":{"mediatype":"audio"},"files":[{"name":"song.mp3"}]}"#.utf8)
        let unlicensed = try InternetArchiveCatalog.parseRecordings(unknown, release: release)
        precondition(unlicensed.count == 1 && !unlicensed[0].canStream && !unlicensed[0].canImport)
        let locked = Data(#"{"metadata":{"mediatype":"audio","access-restricted-item":"true"},"files":[{"name":"song.mp3"}]}"#.utf8)
        let lockedTracks = try InternetArchiveCatalog.parseRecordings(locked, release: release)
        precondition(lockedTracks.isEmpty)
        let query = InternetArchiveCatalog.searchURL("abc *) OR (\"*:*\")", page: 2)!
        let params = URLComponents(url: query, resolvingAgainstBaseURL: false)!.queryItems!
        let q = params.first(where: { $0.name == "q" })!.value!
        precondition(!q.contains("*:*") && q.contains("creator:(") && q.contains("album:(") && q.contains("collection:netlabels") && q.contains("subject:news"))
        precondition(params.filter { $0.name == "fl[]" }.count == 3 && params.contains(where: { $0.name == "page" && $0.value == "2" }))
        let candidates = [
            InternetArchiveLyrics.Match(trackName: "Space (Live)", artistName: "Synth Artist", albumName: nil, duration: 185, syncedLyrics: "[00:01]wrong"),
            InternetArchiveLyrics.Match(trackName: "Space", artistName: "Synth Artist", albumName: "Night Set", duration: 190, syncedLyrics: "[00:01]wrong duration"),
            InternetArchiveLyrics.Match(trackName: "Space", artistName: "Synth Artist", albumName: "Night Set", duration: 185.2, syncedLyrics: "[00:01]correct")
        ]
        precondition(InternetArchiveLyrics.match(candidates, track: tracks[0], duration: 185.2) == "[00:01]correct")
        precondition(InternetArchiveLyrics.match(Array(candidates.prefix(2)), track: tracks[0], duration: 185.2) == nil)
        print("Internet Archive query, rights, multi-file, pagination and LRC tests passed")
    }

    static func checkMotionArtwork() throws {
        let album = ArchiveRelease(id: "winter", title: "Winter (Live)", artist: "Con Te")
        let json = #"""
        {"metadata":{"mediatype":"audio","creator":"Con Te","album":"Winter (Live)","licenseurl":"https://creativecommons.org/publicdomain/zero/1.0/"},
         "files":[{"name":"01 Snow.flac","title":"Snow","source":"original"},
                  {"name":"cover.1x1.mp4","size":"5678","source":"original"},
                  {"name":"artwork 3x4.mov","size":"8910","source":"original"},
                  {"name":"concert.mp4","size":"1234","source":"original"},
                  {"name":"cover.mov","size":"882","source":"original","private":"true"},
                  {"name":"front.mov","size":"874","source":"original","licenseurl":"https://creativecommons.org/licenses/by-nd/4.0/"}]}
        """#
        func read(_ data: String) throws -> MotionArtworkRelease? {
            try InternetArchiveCatalog.motionRelease(from: Data(data.utf8), release: album)
        }
        let match = try read(json)!
        precondition(match.files.map(\.lastPathComponent) == ["cover.1x1.mp4", "artwork 3x4.mov"])
        precondition(match.matches(MotionArtworkQuery(artist: " Con  Te ", album: "winter (LIVE)", title: "Snow")!))
        precondition(!match.matches(MotionArtworkQuery(artist: "Con Te", album: "Winter", title: "Snow")!))
        precondition(!match.matches(MotionArtworkQuery(artist: "Other", album: "Winter (Live)", title: "Snow")!))
        precondition(!match.matches(MotionArtworkQuery(artist: "Con Te", album: "Winter (Live)", title: "Snow (Edit)")!))
        precondition(MotionArtworkQuery(artist: "Con Te", album: nil, title: "Snow") == nil)
        for (old, new) in [("publicdomain/zero", "licenses/by"), ("Winter (Live)", "Winter (Deluxe)"),
                           ("creativecommons.org", "creativecommons.org.example"), ("01 Snow.flac", "../Snow.flac"),
                           (#""mediatype":"audio""#, #""mediatype":"audio","access-restricted-item":"true""#)] {
            let rejected = try read(json.replacingOccurrences(of: old, with: new))
            precondition(rejected == nil)
        }
        print("Motion artwork exact album, track, artist, source, rights and variant checks passed")
    }
}
