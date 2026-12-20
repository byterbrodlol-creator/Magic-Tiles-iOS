import Foundation

@main struct TelegramMusicResultsTests {
    static func testCollections() {
        typealias Results = TelegramMusicResults
        typealias JSON = Results.JSON

        let response: JSON = ["@type":"inlineQueryResults","inline_query_id":"42","results":[
            ["@type":"inlineQueryResultArticle","id":"a","title":"Последний альбом (Album)","description":"Noize MC"],
            ["@type":"inlineQueryResultArticle","id":"b","title":"Song","description":"Artist: Noize MC\nAlbum: Последний альбом"],
            ["@type":"inlineQueryResultArticle","id":"c","title":"Song (Album)","description":"Artist: Noize MC\nAlbum: Record"],
            ["@type":"inlineQueryResultAudio","id":"d","audio":["title":"Song (Album)","performer":"Noize MC"]]
        ]]
        let items = Results.inlineItems(response)
        precondition(items.count == 4)
        precondition(items.compactMap(Results.inlineAlbum) == [
            .init(title:"Последний альбом", artist:"Noize MC", count:nil, date:nil)
        ])
        precondition(Results.waveSuggestion(items[0]) == nil)

        let id = "0aBcDeXe1234567890abCD"
        let albumURL = "https://open.spotify.com/album/" + id
        let playlistURL = "https://open.spotify.com/playlist/" + id
        let album = SpotifyCollectionLink.parse(albumURL)!
        let playlist = SpotifyCollectionLink.parse(" \(playlistURL)?si=abc&utm_source=copy-link&pi=sample\n")!
        precondition(playlist.kind == .playlist && playlist.id == id && playlist.url.absoluteString == playlistURL)
        precondition(album.kind == .album && album != playlist)
        precondition(SpotifyCollectionLink.parse("spotify:album:" + id) == album)
        precondition(SpotifyCollectionLink.parse("spotify:playlist:" + id) == playlist)
        precondition(SpotifyCollectionLink.parse("https://open.spotify.com/intl-de/album/\(id)/#t=7") == album)
        precondition(SpotifyCollectionLink.parse("open.spotify.com/playlist/" + id) == playlist)
        for invalid in [
            "https://open.spotify.com.bad.test/album/" + id, "https://open.spotify.com@bad.test/album/" + id,
            "https://user@open.spotify.com/album/" + id, "https://open.spotify.com:443/album/" + id,
            "http://open.spotify.com/album/" + id, "https://open.spotify.com/track/" + id, "spotify:artist:" + id,
            "https://open.spotify.com/album%2F" + id, "spotify:album::" + id,
            albumURL + "/track", albumURL + "0", String(albumURL.dropLast()), albumURL + " other",
            "https://open.spotify.com/album/0aBcDeXe1234567890abC!"
        ] {
            precondition(SpotifyCollectionLink.parse(invalid) == nil)
        }

        let photo: JSON = ["sizes":[["photo":["id":77, "size":16000]],["photo":["id":78, "size":5000000]]]]
        let albumMessage: JSON = ["content":["@type":"messagePhoto", "photo":photo,
            "caption":["text":"💿 Album: Последний альбом\n👤 Artist: Noize MC\n🎧 Total tracks: 20"]]]
        precondition(Results.collectionCard(albumMessage, link:album) ==
            .init(kind:.album, title:"Последний альбом", artist:"Noize MC", count:20, coverFileID:77))
        precondition(Results.collectionCard(albumMessage, link:playlist) == nil)
        let selection = Results.inlineAlbum(items[0])!
        for outgoing in [true, false] {
            var message = albumMessage
            message["is_outgoing"] = outgoing
            let matched = Results.collectionCard(message, album:selection)
            precondition(matched?.count == 20 && matched?.coverFileID == 77)
        }
        func matches(_ name: String, _ artist: String, _ count: Int) -> Bool {
            Results.collectionCard(albumMessage, album:.init(title:name, artist:artist, count:count, date:nil)) != nil
        }
        precondition(matches("Последний Альбом", "NOIZE MC", 20))
        precondition(!matches("Other", "Noize MC", 20))
        precondition(!matches("Последний альбом", "Another artist", 20))
        precondition(!matches("Последний альбом", "Noize MC", 21))
        let empty: JSON = ["content":["@type":"messageText", "text":[
            "text":"Album: Последний альбом\nArtist: Noize MC\nTotal tracks: 0"]]]
        precondition(Results.collectionCard(empty, album:selection) == nil)
        func playlistMessage(_ value: String, previewURL: String? = nil, count: String = "1") -> JSON {
            var content: JSON = ["@type":"messageText","text":["text":"💿 Playlist: \(value)\n📅 Date: Unknown\n🎧 Total tracks: \(count)"]]
            if let previewURL {
                content["link_preview"] = ["url":previewURL, "title":"Вл",
                    "type":["@type":"linkPreviewTypeEmbeddedAudioPlayer", "thumbnail":photo]] as JSON
            }
            return ["content":content]
        }
        let card = playlistMessage(playlistURL, previewURL:playlistURL + "?si=abc")
        precondition(Results.collectionCard(card, link:playlist) ==
            .init(kind:.playlist, title:"Вл", artist:nil, count:1, coverFileID:77))
        precondition(Results.collectionCard(card, link:album) == nil)
        let fallback = Results.collectionCard(playlistMessage(playlistURL), link:playlist)
        precondition(fallback != nil && fallback?.title.contains("https://") == false)
        precondition(Results.collectionCard(playlistMessage("Вл"), link:playlist)?.title == "Вл")
        precondition(Results.collectionCard(playlistMessage("Вл", count:"0"), link:playlist) == nil)
        precondition(Results.collectionCard(playlistMessage("Вл", count:"Unknown"), link:playlist) == nil)
        precondition(Results.collectionCard(playlistMessage(albumURL), link:playlist) == nil)
        precondition(Results.collectionCard(playlistMessage(playlistURL, previewURL:albumURL), link:playlist) == nil)
        precondition(Results.collectionCard(playlistMessage(playlistURL.replacingOccurrences(of:"Xe", with:"xe")), link:playlist) == nil)

        func keyboard(_ labels: [String]) -> JSON {
            let rows: [[JSON]] = labels.enumerated().map { index, label in
                [["text":label, "type":["@type":"inlineKeyboardButtonTypeCallback",
                    "data":Data([UInt8(index)]).base64EncodedString()]]]
            }
            return ["chat_id":9, "id":55, "reply_markup":["@type":"replyMarkupInlineKeyboard", "rows":rows]]
        }
        let long = keyboard((0..<80).map { "Track \($0)" } + ["GET ALL ⬇️", "Download ZIP", "❌"])
        precondition(Results.albumButton(long, getAll:true)?.data == Data([80]).base64EncodedString())
        precondition(Results.choices(long).count == 60 && Results.choices(long).last?.label == "GET ALL ⬇️")
        let ambiguous = keyboard(["GET ALL"] + (0..<80).map { "Track \($0)" } + ["GET ALL ⬇️"])
        precondition(Results.albumButton(ambiguous, getAll:true) == nil)
        precondition(Results.albumButton(keyboard(["📥 Get all"]), getAll:true) != nil)
        precondition(Results.albumButton(keyboard(["Get All ↓"]), getAll:true) != nil)
        precondition(Results.albumButton(keyboard(["Get All ZIP", "Get All 💎", "Download...", "Get All (Premium)"]), getAll:true) == nil)
    }

    static func main() {
        testCollections()
        let message: [String:Any] = [
            "chat_id": Int64(9), "id": Int64(21), "is_outgoing":false,
            "sender_id":["@type":"messageSenderUser","user_id":9],
            "content":["@type":"messageAudio","audio":[
                "title":"Test song","performer":"Test artist","duration":180,
                "file_name":"test.mp3","audio":["id":42,"size":12345]
            ]],
            "reply_markup":["@type":"replyMarkupInlineKeyboard","rows":[[
                ["text":"Track","type":["@type":"inlineKeyboardButtonTypeCallback","data":"dGVzdA=="]],
                ["text":"Ignore URL","type":["@type":"inlineKeyboardButtonTypeUrl","url":"https://example.org"]]
            ]]]
        ]
        precondition(TelegramMusicResults.accepts(message,chatID:9,senderID:9,after:20))
        precondition(!TelegramMusicResults.accepts(message,chatID:8,senderID:9,after:20))
        precondition(!TelegramMusicResults.accepts(message,chatID:9,senderID:8,after:20))
        precondition(!TelegramMusicResults.accepts(message,chatID:9,senderID:9,after:21))
        var outgoing = message; outgoing["is_outgoing"] = true
        precondition(!TelegramMusicResults.accepts(outgoing,chatID:9,senderID:9,after:20))
        precondition(TelegramMusicResults.track(message)?.fileID == 42)
        precondition(TelegramMusicResults.track(message)?.title == "Test song")
        precondition(TelegramMusicResults.choices(message).map(\.label) == ["Track"])
        var malformed = message; malformed["content"] = ["@type":"messageText","text":["text":"not audio"]]
        precondition(TelegramMusicResults.track(malformed) == nil)
        var gated=message
        gated["content"]=["@type":"messageText","text":["text":"Only Channel Subscribers can use the Bot!"]]
        gated["reply_markup"]=["@type":"replyMarkupInlineKeyboard","rows":[
            [["text":"🤖 Join Updates Channel","type":["@type":"inlineKeyboardButtonTypeUrl","url":"https://t.me/ExampleUpdates"]]],
            [["text":"✅","type":["@type":"inlineKeyboardButtonTypeCallback","data":"dGVzdA=="]]]
        ]]
        precondition(TelegramMusicResults.requiresSubscription(gated))
        precondition(TelegramMusicResults.gate(gated)?.confirmation?.messageID == 21)
        precondition(TelegramChannelLink.parse("https://t.me/ExampleUpdates") == .publicName("ExampleUpdates"))
        precondition(TelegramChannelLink.parse("https://t.me/+abc_123") == .invite("https://t.me/+abc_123"))
        precondition(TelegramChannelLink.parse("https://t.me.evil.org/ExampleUpdates") == nil)
        precondition(TelegramChannelLink.parse("https://t.me/ExampleUpdates?start=other") == nil)
        precondition(!TelegramMusicResults.providerReady(gated))
        precondition(TelegramMusicResults.providerReady(message))
        var welcome = gated
        welcome["content"] = ["@type":"messageText","text":["text":"Welcome to @DeezLoad2bot\nSend me a song title or artist to search.\nClick /help for more information."]]
        precondition(!TelegramMusicResults.requiresSubscription(welcome))
        precondition(TelegramMusicResults.providerReady(welcome))
        var denied = welcome
        denied["content"] = ["@type":"messageText","text":["text":"Only channel subscribers can use the Bot! Send me a song title after joining."]]
        precondition(TelegramMusicResults.requiresSubscription(denied))
        precondition(!TelegramMusicResults.providerReady(denied))
        var noAudio = malformed
        noAudio.removeValue(forKey:"reply_markup")
        precondition(!TelegramMusicResults.providerReady(noAudio))
        precondition(TelegramMusicResults.isMember(["status":["@type":"chatMemberStatusMember"]]))
        precondition(!TelegramMusicResults.isMember(["status":["@type":"chatMemberStatusLeft"]]))
        let codeProgress=(0...6).map { TelegramConnectionProgress.login(codeRequested:true,codeCount:$0,codeLength:6,passwordRequested:false,passwordCount:0,authorized:false) }
        precondition(zip(codeProgress,codeProgress.dropFirst()).allSatisfy{$0.0 < $0.1})
        let passwordProgress=TelegramConnectionProgress.login(codeRequested:true,codeCount:6,codeLength:6,passwordRequested:true,passwordCount:8,authorized:false)
        precondition(passwordProgress > codeProgress[6] && passwordProgress < 1)
        precondition(TelegramConnectionProgress.overall(login:1,joined:false,verified:false) == 1.0/3.0)
        precondition(TelegramConnectionProgress.overall(login:1,joined:true,verified:false) == 2.0/3.0)
        precondition(TelegramConnectionProgress.overall(login:1,joined:true,verified:true) == 1)
        precondition(TelegramLoginInput.validCredentials(id:"999999",hash:String(repeating:"a",count:32)))
        precondition(!TelegramLoginInput.validCredentials(id:"17349",hash:String(repeating:"a",count:32)))
        precondition(!TelegramLoginInput.validCredentials(id:"999999",hash:"invalid"))
        precondition(TelegramLoginInput.phone("+1 (202) 555-0100") == "+12025550100")
        let settings = TelegramMusicResults.mutedSettings(["use_default_mute_for":true,"mute_for":0,"show_preview":false,"sound_id":"123"])
        precondition(settings["use_default_mute_for"] as? Bool == false)
        precondition(settings["mute_for"] as? Int32 == Int32.max)
        precondition(settings["show_preview"] as? Bool == false)
        precondition(settings["sound_id"] as? String == "123")
        let albumResult = TelegramInlineMusicItem(queryID: 1, resultID: "release", title: "Record",
            detail: "Artist: Singer\nTotal tracks: 12")
        precondition(TelegramMusicResults.inlineAlbum(albumResult)?.count == 12)
        precondition(TelegramMusicResults.waveSuggestion(albumResult) == nil)
        let singleResult = TelegramInlineMusicItem(queryID: 1, resultID: "song", title: "Song",
            detail: "Artist: Singer\nAlbum: Record")
        precondition(TelegramMusicResults.inlineAlbum(singleResult) == nil)
        let albumCard: [String:Any] = [
            "chat_id": 9, "id": 55, "is_outgoing": false,
            "sender_id": ["@type":"messageSenderUser", "user_id":9],
            "content": ["@type":"messagePhoto", "caption":[
                "text":"Album: Последний альбом\nArtist: Noize MC\nDate: 2015-01-01\nTotal tracks: 20"]],
            "reply_to": ["@type":"messageReplyToMessage", "chat_id":9, "message_id":54],
            "reply_markup": ["@type":"replyMarkupInlineKeyboard", "rows":[[
                ["text":"GET ALL ⬇️","type":["@type":"inlineKeyboardButtonTypeCallback","data":"ZnJlZQ=="]],
                ["text":"Download ZIP 🧳","type":["@type":"inlineKeyboardButtonTypeCallback","data":"cGFpZA=="]]
            ]]]
        ]
        precondition(TelegramMusicResults.exactAlbumCard(albumCard,title:"Последний альбом",artist:"Noize MC",total:20))
        precondition(!TelegramMusicResults.exactAlbumCard(albumCard,title:"Последний альбом",artist:"Another artist",total:20))
        precondition(!TelegramMusicResults.exactAlbumCard(albumCard,title:"Последний альбом",artist:"Noize MC",total:21))
        precondition(TelegramMusicResults.albumLineage(albumCard, chat:9, allowedParents:[54]))
        precondition(TelegramMusicResults.albumReplyHasConflictingParent(albumCard, chat:9, allowedParents:[53]))
        precondition(!TelegramMusicResults.albumLineage(albumCard, chat:10, allowedParents:[54]))
        precondition(TelegramMusicResults.albumButton(albumCard,getAll:true)?.data == "ZnJlZQ==")
        var paidOnly = albumCard
        paidOnly["reply_markup"] = ["@type":"replyMarkupInlineKeyboard","rows":[[
            ["text":"Download ZIP 🧳","type":["@type":"inlineKeyboardButtonTypeCallback","data":"cGFpZA=="]]
        ]]]
        precondition(TelegramMusicResults.albumButton(paidOnly,getAll:true) == nil)
        precondition(TelegramMusicResults.choices(paidOnly).isEmpty)
        var photoCard = albumCard
        photoCard["content"] = ["@type":"messagePhoto", "caption":[
            "text":"💿 Album: Последний альбом\n👤 Artist: Noize MC\n📅 Date: 2015-01-01\n🎧 Total tracks: 20"],
            "photo":["sizes":[["photo":["id":77,"size":15000]]]]]
        precondition(TelegramMusicResults.exactAlbumCard(photoCard,title:"Последний альбом",artist:"Noize MC",total:20))
        precondition(TelegramMusicResults.artistAlbumCover(photoCard) == 77)
        let expected = [TelegramMusicResults.AlbumTrack(title:"Test song", artist:"Test artist", duration:180)]
        precondition(TelegramMusicResults.albumTrackIndex(TelegramMusicResults.track(message)!, expected) == 0)
        precondition(TelegramMusicResults.albumTrackIndex(TelegramMusicResults.track(message)!, expected + expected) == nil)
        precondition(TelegramMusicResults.albumTrackIndex(TelegramMusicResults.track(message)!,
            [.init(title:"Test song", artist:"Test artist", duration:250)]) == nil)
        let list = ["content": ["@type":"messageText","text":["text":"0:03:35 | Noize MC - Бэктон #1\n0:04:34 | Noize MC - Ты не считаешь\n0:03:51 | Noize MC - Красный октябрь"]]]
        precondition(TelegramMusicResults.recognizableAlbumList(list, expected:[
            .init(title:"Бэктон #1", artist:"Noize MC", duration:215),
            .init(title:"Ты не считаешь", artist:"Noize MC", duration:274),
            .init(title:"Красный октябрь", artist:"Noize MC", duration:231)]))
        let exactTargets: [TelegramMusicResults.AlbumTrack] = [
            .init(title:"Бэктон #1", artist:"Noize MC", duration:215),
            .init(title:"Ты не считаешь", artist:"Noize MC", duration:274),
            .init(title:"Красный октябрь", artist:"Noize MC", duration:231)]
        var keyboardOnly = albumCard
        keyboardOnly.removeValue(forKey: "reply_to")
        keyboardOnly["content"] = ["@type":"messagePhoto", "caption":["text":"Track list"]]
        let titles = ["0:03:35 | Noize MC - Бэктон #1", "0:04:34 | Noize MC - Ты не считаешь",
                      "0:03:51 | Noize MC - Красный октябрь", "GET ALL ⬇️", "Download ZIP 🗃", "BACK"]
        let buttons: [[[String: Any]]] = titles.enumerated().map { index, title in
            [["text": title, "type": ["@type":"inlineKeyboardButtonTypeCallback",
                "data":Data([UInt8(index)]).base64EncodedString()]]]
        }
        keyboardOnly["reply_markup"] = ["@type":"replyMarkupInlineKeyboard", "rows": buttons]
        precondition(TelegramMusicResults.exactAlbumKeyboard(keyboardOnly, chat:9, bot:9, request:54, card:55,
            title:"Последний альбом", artist:"Noize MC", total:20, expected:exactTargets)?.data == Data([3]).base64EncodedString())
        var separateKeyboard = albumCard
        separateKeyboard["id"] = 56
        separateKeyboard.removeValue(forKey:"reply_to")
        separateKeyboard["content"] = list["content"]
        precondition(TelegramMusicResults.exactAlbumKeyboard(separateKeyboard, chat:9, bot:9, request:54, card:55,
            title:"Последний альбом", artist:"Noize MC", total:20, expected:exactTargets)?.data == "ZnJlZQ==")
        precondition(TelegramMusicResults.exactAlbumKeyboard(separateKeyboard, chat:9, bot:8, request:54, card:55,
            title:"Последний альбом", artist:"Noize MC", total:20, expected:exactTargets) == nil)
        precondition(TelegramMusicResults.exactAlbumKeyboard(separateKeyboard, chat:9, bot:9, request:56, card:57,
            title:"Последний альбом", artist:"Noize MC", total:20, expected:exactTargets) == nil)
        separateKeyboard["reply_to"] = ["@type":"messageReplyToMessage", "chat_id":9, "message_id":51]
        precondition(TelegramMusicResults.exactAlbumKeyboard(separateKeyboard, chat:9, bot:9, request:54, card:55,
            title:"Последний альбом", artist:"Noize MC", total:20, expected:exactTargets) == nil)
        let baseSong = TelegramMusicResults.AlbumTrack(title:"Track (feat. Guest)", artist:"Noize MC", duration:200)
        precondition(TelegramMusicResults.albumIdentity("Track", "Noize MC", 204, baseSong))
        precondition(!TelegramMusicResults.albumIdentity("Track (feat. Someone)", "Noize MC", 204, baseSong))
        precondition(!TelegramMusicResults.albumIdentity("Track (Live)", "Noize MC", 204, baseSong))
        let inlineResponse: [String:Any] = ["@type":"inlineQueryResults","inline_query_id":"9223372036854775806","results":[
            ["@type":"inlineQueryResultArticle","id":"a","title":"Fixture title","description":"Artist: Fixture\nAlbum: Fixture album","thumbnail":["file":["id":77,"size":0]]],
            ["@type":"inlineQueryResultAudio","id":"b","audio":["title":"Audio fixture","performer":"Fixture artist"]],
            ["@type":"inlineQueryResultArticle","id":"a","title":"Duplicate"],
            ["@type":"inlineQueryResultPhoto","id":"c","title":"Not music"]
        ]]
        let inline = TelegramMusicResults.inlineItems(inlineResponse)
        precondition(inline.count == 2)
        precondition(inline.first?.queryID == Int64.max - 1)
        precondition(inline.first?.coverFileID == 77)
        precondition(inline.first?.title == "Fixture title")
        precondition(inline.first?.detail.contains("Album:") == true)
        precondition(inline.last?.detail == "Fixture artist")
        precondition(TelegramMusicResults.inlineItems(["@type":"error","code":400]).isEmpty)
        let selection = TelegramInlineMusicItem(queryID:1,resultID:"track",title:"Test SONG",detail:"Artist: Test artist\nAlbum: Fixture")
        precondition(TelegramMusicResults.matches(TelegramMusicResults.track(message)!,selection:selection))
        let other = TelegramInlineMusicItem(queryID:1,resultID:"other",title:"Test song",detail:"Artist: Wrong artist")
        precondition(!TelegramMusicResults.matches(TelegramMusicResults.track(message)!,selection:other))
        precondition(TelegramMusicResults.metadataValue("🎧 Track: Test song\n👤 Artist: Test artist",key:"Track") == "Test song")
        var photo = message
        photo["content"] = ["@type":"messagePhoto","caption":["text":"🎧 Track: Test song\n👤 Artist: Test artist"],"photo":["sizes":[["photo":["id":77,"size":1000]]]]]
        precondition(TelegramMusicResults.photoCover(photo,selection:selection) == 77)
        precondition(TelegramMusicResults.photoCover(photo,selection:other) == nil)
        func withThumbnail(fileID: Int, bytes: Int) -> [String: Any] {
            var result = message
            var content = message["content"] as! [String: Any]
            var audio = content["audio"] as! [String: Any]
            audio["album_cover_thumbnail"] = ["file": ["id": fileID, "expected_size": bytes]]
            content["audio"] = audio
            result["content"] = content
            return result
        }
        precondition(TelegramMusicResults.audioCover(withThumbnail(fileID: 73, bytes: 42_000)) == 73)
        precondition(TelegramMusicResults.audioCover(withThumbnail(fileID: 73, bytes: 0)) == nil)
        precondition(TelegramMusicResults.audioCover(withThumbnail(fileID: 73, bytes: 4 * 1024 * 1024 + 1)) == nil)
        precondition(TelegramMusicResults.audioCover(withThumbnail(fileID: -1, bytes: 42_000)) == nil)
        precondition(TelegramMusicResults.audioCover(photo) == nil)
        let verifiedAudio = TelegramMusicResults.track(message)!
        let verifiedBot: Int64 = 123
        var replyPhoto = photo
        replyPhoto["id"] = verifiedAudio.messageID + 10
        replyPhoto["is_outgoing"] = false
        replyPhoto["sender_id"] = ["@type":"messageSenderUser", "user_id":verifiedBot] as [String:Any]
        replyPhoto["reply_to"] = ["@type":"messageReplyToMessage", "chat_id":verifiedAudio.chatID,
                                  "message_id":verifiedAudio.messageID] as [String:Any]
        precondition(TelegramMusicResults.wavePhotoCover(replyPhoto, track: verifiedAudio, botID: verifiedBot) == 77)
        precondition(TelegramMusicResults.wavePhotoCover(replyPhoto, track: verifiedAudio, botID: 567) == nil)
        var wrongPhoto = replyPhoto
        wrongPhoto["reply_to"] = ["@type":"messageReplyToMessage", "chat_id":verifiedAudio.chatID,
                                  "message_id":verifiedAudio.messageID + 1] as [String:Any]
        precondition(TelegramMusicResults.wavePhotoCover(wrongPhoto, track: verifiedAudio, botID: verifiedBot) == nil)
        wrongPhoto = replyPhoto
        var wrongContent = photo["content"] as! [String: Any]
        wrongContent["caption"] = ["text":"Track: Test song\nArtist: Wrong artist"]
        wrongPhoto["content"] = wrongContent
        precondition(TelegramMusicResults.wavePhotoCover(wrongPhoto, track: verifiedAudio, botID: verifiedBot) == nil)
        var originalInline = message
        originalInline["is_outgoing"] = true
        originalInline["content"] = ["@type":"messageText","text":["text":"Loading..."]]
        precondition(TelegramMusicResults.selectedOutgoingTrack(originalInline,chatID:9,messageID:21) == nil)
        var editedInline = originalInline
        editedInline["content"] = message["content"]
        precondition(TelegramMusicResults.selectedOutgoingTrack(editedInline,chatID:9,messageID:21)?.fileID == 42)
        precondition(TelegramMusicResults.selectedOutgoingTrack(editedInline,chatID:9,messageID:22) == nil)
        precondition(TelegramMusicResults.selectedOutgoingTrack(editedInline,chatID:10,messageID:21) == nil)
        precondition(TelegramMusicResults.selectedOutgoingTrack(message,chatID:9,messageID:21) == nil)
        editedInline["sending_state"] = ["@type":"messageSendingStatePending"]
        precondition(TelegramMusicResults.selectedOutgoingTrack(editedInline,chatID:9,messageID:21) == nil)
        // A one-row first getChatHistory response is not EOF. TDLib can
        // repeat the boundary row; never return it twice or retry forever.
        precondition(TelegramMusicResults.nextHistoryCursor([message], current: 0, chat: 9) == 21)
        precondition(TelegramMusicResults.nextHistoryCursor([message], current: 21, chat: 9) == nil)
        var older = message; older["id"] = Int64(17)
        precondition(TelegramMusicResults.nextHistoryCursor([message, older], current: 21, chat: 9) == 17)
        precondition(TelegramMusicResults.nextHistoryCursor([older], current: 21, chat: 10) == nil)
        let a = TelegramMusicTrack(chatID:9, messageID:20, fileID:40, title:"Luz", artist:"Mar", duration:5, size:99)
        let b = TelegramMusicTrack(chatID:9, messageID:21, fileID:41, title:"Noche", artist:"Rio", duration:5, size:99)
        precondition(TelegramMusicResults.waveHistoryOrder([a,b,a], terms:["rio"]).map(\.id) == [b.id,a.id])
        precondition(TelegramMusicResults.waveHistoryOrder([a,b,a], terms:["unknown"]).map(\.id) == [a.id,b.id])

        precondition(TelegramMusicResults.completeWaveSize(15, exact:nil, ceiling:16))
        precondition(!TelegramMusicResults.completeWaveSize(16, exact:nil, ceiling:16))
        precondition(TelegramMusicResults.completeWaveSize(16, exact:16, ceiling:16))
        precondition(!TelegramMusicResults.completeWaveSize(8, exact:9, ceiling:16))
        precondition(!TelegramMusicResults.completeWaveSize(17, exact:17, ceiling:16))

        var stable = a; stable.remoteUniqueID = "file-identity"
        var refreshed = TelegramMusicTrack(chatID:9, messageID:20, fileID:71, title:"Luz", artist:"Mar",
                                           duration:5, size:99, remoteUniqueID:"file-identity")
        precondition(stable.isSameRecording(as: refreshed))
        refreshed.remoteUniqueID = "replaced"
        precondition(!stable.isSameRecording(as: refreshed))
        precondition(!a.isSameRecording(as: refreshed))
        precondition(TelegramMusicResults.audioExtension(filename:"cache", mime:"audio/mpeg") == "mp3")
        precondition(TelegramMusicResults.audioExtension(filename:"record.FLAC") == "flac")
        precondition(TelegramMusicResults.audioExtension(filename:"file.bin", mime:"text/html") == nil)

        // Wave uses only verified song metadata and the exact selected message.
        let discovered = inline.compactMap(TelegramMusicResults.waveSuggestion)
        precondition(discovered.map(\.artist) == ["Fixture", "Fixture artist"])
        precondition(TelegramMusicResults.waveQuery("   \n\t   ") == nil)
        let requested = WaveTelegramSuggestion(artist: "Test artist", title: "Test song", duration: nil)
        func option(_ title: String, _ seconds: Double?) -> TelegramInlineMusicItem {
            .init(queryID: 1, resultID: UUID().uuidString, title: title, detail: "",
                  audioPerformer: "Test artist", audioDuration: seconds)
        }
        let target = WaveTelegramSuggestion(artist: "Test artist", title: "Test song", duration: 220)
        let close = option("Test song", 221)
        let variants = [option("Test song", nil), option("Test song", 210), option("Test song remix", 220), close]
        precondition(TelegramMusicResults.bestWaveItem(variants, target: target) == close)
        precondition(TelegramMusicResults.bestWaveItem([option("Test song", 233)], target: target) == nil)
        let releaseOption = TelegramInlineMusicItem(queryID: 1, resultID: "album", title: "Test song",
            detail: "Artist: Test artist\nAlbum: Test album", audioDuration: 223)
        precondition(TelegramMusicResults.bestArtistImportItem(variants + [releaseOption], target: target,
                                                              album: "Test album") == releaseOption)
        precondition(TelegramMusicResults.bestArtistImportItem([close, close], target: target,
                                                              album: nil) == close)
        precondition(TelegramMusicResults.bestArtistImportItem([option("Test song remix", 220)], target: target,
                                                              album: nil) == nil)
        var waveAudio: [String:Any] = ["chat_id": 191, "id": 222, "is_outgoing": true, "via_bot_user_id": 21,
            "content": ["@type":"messageAudio", "audio":["title":"Test song", "performer":"Test artist",
                "duration":220, "audio":["id":77,"size":128]]]]
        precondition(TelegramMusicResults.waveReply(waveAudio, chatID: 191, botID: 21, sentID: 222,
                                                    permitUnthreaded: false, target: requested) != nil)
        precondition(TelegramMusicResults.waveReply(waveAudio, chatID: 191, botID: 22, sentID: 222,
                                                    permitUnthreaded: false, target: requested) == nil)
        waveAudio["is_outgoing"] = false
        waveAudio["sender_id"] = ["@type":"messageSenderUser", "user_id":21]
        waveAudio["id"] = 223
        waveAudio["reply_to"] = ["@type":"messageReplyToMessage", "chat_id":191, "message_id":219]
        precondition(TelegramMusicResults.waveReply(waveAudio, chatID: 191, botID: 21, sentID: 222,
                                                    permitUnthreaded: true, target: requested) == nil)
        waveAudio["reply_to"] = ["@type":"messageReplyToMessage", "chat_id":191, "message_id":222]
        precondition(TelegramMusicResults.waveReply(waveAudio, chatID: 191, botID: 21, sentID: 222,
                                                    permitUnthreaded: false, target: requested) != nil)
        waveAudio["reply_to"] = ["@type":"messageReplyToMessage", "chat_id":0, "message_id":222]
        precondition(TelegramMusicResults.waveReply(waveAudio, chatID: 191, botID: 21, sentID: 222,
                                                    permitUnthreaded: false, target: requested) != nil)
        waveAudio["reply_to"] = ["@type":"messageReplyToMessage", "chat_id":192, "message_id":222]
        precondition(TelegramMusicResults.waveReply(waveAudio, chatID: 191, botID: 21, sentID: 222,
                                                    permitUnthreaded: true, target: requested) == nil)
        waveAudio["reply_to"] = nil
        precondition(TelegramMusicResults.waveReply(waveAudio, chatID: 191, botID: 21, sentID: 222,
                                                    permitUnthreaded: false, target: requested) == nil)
        precondition(TelegramMusicResults.waveReply(waveAudio, chatID: 191, botID: 21, sentID: 222,
                                                    permitUnthreaded: true, target: requested) != nil)
        print("Telegram music parser, edited outgoing inline results, cover correlation and connection progress fixtures passed")
    }
}
