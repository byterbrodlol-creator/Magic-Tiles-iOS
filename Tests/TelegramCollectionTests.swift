import Foundation

@main struct TelegramCollectionTests {
    typealias JSON = TelegramMusicResults.JSON
    typealias Offer = TelegramCollectionOffer

    static func message(_ id: Int, _ content: JSON, parent: Int? = nil,
                        sender: Int = 42, buttons: [String] = []) -> JSON {
        var row: JSON = ["chat_id":9, "id":id, "is_outgoing":false, "content":content,
                         "sender_id":["@type":"messageSenderUser", "user_id":sender]]
        if let parent {
            row["reply_to"] = ["@type":"messageReplyToMessage", "chat_id":9, "message_id":parent]
        }
        if !buttons.isEmpty {
            let keys: [JSON] = buttons.map { label in
                ["text":label, "type":["@type":"inlineKeyboardButtonTypeCallback",
                                       "data":Data(label.utf8).base64EncodedString()]]
            }
            row["reply_markup"] = ["@type":"replyMarkupInlineKeyboard", "rows":[keys]]
        }
        return row
    }

    static func main() {
        let item = TelegramInlineMusicItem(queryID:1, resultID:"result", title:"Последний альбом (Album)", detail:"Noize MC")
        let inline = TelegramCollectionSource.inline(item, TelegramMusicResults.inlineAlbum(item)!)
        let album = TelegramCollectionSource.spotify(SpotifyCollectionLink.parse("spotify:album:0aBcDeXe1234567890abCD")!)
        let playlistURL = "https://open.spotify.com/playlist/0aBcDeXe1234567890abCD"
        let playlist = TelegramCollectionSource.spotify(SpotifyCollectionLink.parse(playlistURL + "?si=abc")!)
        func find(_ rows: [JSON], _ source: TelegramCollectionSource) -> Offer? {
            Offer.find(in:rows, source:source, chat:9, bot:42, sent:100)
        }
        let albumPhoto: JSON = ["@type":"messagePhoto", "photo":["sizes":[["photo":["id":77,"size":15000]]]],
            "caption":["text":"💿 Album: Последний альбом\n👤 Artist: Noize MC\n🎧 Total tracks: 20"]]
        let buttons = ["GET ALL ⬇️", "Download ZIP", "❌"]

        // An edited inline message belongs to the account, not to the bot.
        var outgoing = message(100, albumPhoto, sender:7, buttons:buttons)
        outgoing["is_outgoing"] = true
        outgoing["via_bot_user_id"] = 42
        let result = find([outgoing], inline)!
        precondition(result.card.count == 20 && result.card.coverFileID == 77)
        precondition(result.choice.messageID == 100 && result.choice.label == "GET ALL ⬇️")
        precondition(find([outgoing], album) == nil)
        for (field, value) in [("via_bot_user_id", 43), ("id", 101), ("chat_id", 7)] {
            var other = outgoing
            other[field] = value
            precondition(find([other], inline) == nil)
        }
        outgoing["sending_state"] = ["@type":"messageSendingStatePending"]
        precondition(find([outgoing], inline) == nil)

        let card = message(101, albumPhoto, parent:100, buttons:buttons)
        let offer = find([card], album)!
        precondition(offer.key == "spotify:album:0aBcDeXe1234567890abCD" && offer.card.kind == .album)
        precondition(find([message(101, albumPhoto, sender:43, buttons:buttons)], album) == nil)
        precondition(find([message(101, albumPhoto, parent:97, buttons:buttons)], album) == nil)
        precondition(find([message(101, albumPhoto, buttons:["Download ZIP", "❌"])], album) == nil)
        let body: JSON = ["@type":"messageText","text":["text":"Playlist: \(playlistURL)\nTotal tracks: 1"]]
        let single = find([message(101, body, buttons:buttons)], playlist)!
        precondition(single.card.count == 1 && single.key == "spotify:playlist:0aBcDeXe1234567890abCD")
        precondition(find([card], playlist) == nil)
        var hydrated = body
        hydrated["link_preview"] = ["url": playlistURL, "title": "Shared playlist"]
        let updated = find([message(101, hydrated, buttons: buttons)], playlist)!
        precondition(single.isSameAction(as: updated))
        precondition(!single.isSameAction(as: offer))
        precondition(!single.isSameAction(as: find([message(102, body, buttons: buttons)], playlist)!))

        let separate = message(101, albumPhoto, parent:100)
        let list: JSON = ["@type":"messageText","text":["text":"Track list"]]
        let keyboard = message(102, list, parent:101, buttons:buttons)
        let linked = find([separate, keyboard], album)!
        precondition(linked.cardID == 101 && linked.choice.messageID == 102 && linked.parents == [100, 101, 102])
        precondition(find([separate, message(102, list, buttons:buttons)], album) == nil)
        precondition(find([separate, message(102, list, parent:97, buttons:buttons)], album) == nil)
        precondition(find([separate, message(102, list, parent:101, sender:43, buttons:buttons)], album) == nil)

        func audio(_ id: Int, parent: Int? = nil, sender: Int = 42) -> JSON {
            let content: JSON = ["@type":"messageAudio", "audio":[
                "title":"Track \(id)", "performer":"Noize MC", "audio":["id":id + 100, "size":16000]] as JSON]
            return message(id, content, parent:parent, sender:sender)
        }
        let finished: JSON = ["@type":"messageText","text":["text":"Finished."]]
        let rows = [audio(106, parent:102), audio(104), audio(104), audio(103), audio(107, sender:43),
                    audio(105, parent:101), audio(108, parent:97), message(109, finished), message(110, finished, parent:97)]
        let partial = linked.batch(rows, after:103)
        precondition(partial.tracks.map(\.messageID) == [104, 105, 106] && !partial.finished)
        let final = linked.batch(rows + [message(111, finished, parent:101)], after:103)
        precondition(final.tracks == partial.tracks && final.finished)
        let one = single.batch([audio(104)], after:103)
        precondition(one.tracks.count == 1 && one.finished)
        func fraction(_ state: TelegramCollectionRow.State, saved: Int = 1, total: Int? = 3) -> Double? {
            TelegramCollectionRow.transferFraction([
                TelegramCollectionRow(id: 1, title: "Test", artist: "", cover: nil, state: state)
            ], saved: saved, total: total)
        }
        precondition(fraction(.waiting) == 1.0 / 3)
        precondition(fraction(.downloading(0.5)) == 0.5)
        precondition(fraction(.downloading(.nan)) == 1.0 / 3)
        precondition(fraction(.downloading(1), saved: 2)! < 1)
        precondition(fraction(.saved, saved: 3) == 1)
        precondition(fraction(.downloading(0.5), total: nil) == nil)
        precondition(fraction(.downloading(0.5), total: 0) == nil)
        let bottom = TelegramCollectionRow(id: 1, title: "Test", artist: "", cover: nil, messageID: 108)
        let shifted = TelegramCollectionRow(id: 2, title: "Test", artist: "", cover: nil, messageID: 108)
        precondition(bottom.presentationID == shifted.presentationID && bottom.id != shifted.id)
        verifyTrackSelection()
        verifyProgress()
        print("Telegram collection offers, ordered batches, selective downloads and continuous transfer progress passed")
    }

    static func verifyTrackSelection() {
        var rows = [101, 105, 107, 112].enumerated().map { index, id in
            TelegramCollectionRow(id: index, title: "Test", artist: "", messageID: Int64(id))
        }
        let scope = TelegramCollectionScope.selected([112, 105])
        precondition(scope.total(available: 13) == 2)
        precondition(scope.pending(rows) == [1, 3])
        precondition(scope.pending(rows, retryIndex: 2).isEmpty)
        precondition(TelegramCollectionScope.selected([]).pending(rows).isEmpty)
        rows[1].state = .saved
        rows[3].state = .failed
        precondition(scope.pending(rows) == [3])
        precondition(scope.pending(rows, retryIndex: 1).isEmpty)
        precondition(scope.pending(rows, retryIndex: 3) == [3])
        precondition(TelegramCollectionScope.all.pending(rows) == [0, 2, 3])
        rows.swapAt(0, 3)
        precondition(scope.pending(rows) == [0])
        rows[0].messageID = nil
        precondition(scope.pending(rows).isEmpty)

        typealias Song = TelegramMusicResults.AlbumTrack
        let first = Song(title: "Intro", artist: "A", duration: 45)
        let second = Song(title: "Moon", artist: "B", duration: 180)
        let third = Song(title: "Coda", artist: "C", duration: 210)
        let album = [first, second, third]
        precondition(TelegramMusicResults.albumSelection([third, first], in: album) == Set([0, 2]))
        precondition(TelegramMusicResults.albumSelection([], in: album) == nil)
        precondition(TelegramMusicResults.albumSelection([third], in: album + [third]) == nil)
        precondition(TelegramMusicResults.albumSelection([first, first], in: album) == nil)
        precondition(TelegramMusicResults.albumSelection([second], in: [first, third]) == nil)
    }

    static func verifyProgress() {
        typealias Row = TelegramCollectionRow
        var previous = 0.0
        let samples: [(Int64, Int64)] = [(1, 4), (2, 4), (1, 4), (4, 12), (0, 0), (12, 12)]
        for (received, expected) in samples {
            let value = Row.progress(received: received, expected: expected, previous: previous)
            precondition(value >= previous && value <= 1)
            previous = value
        }
        precondition(previous == 1)
        var rows = [Row(id: 0, title: "A", artist: "", state: .downloading(previous))]
        let importing = Row.transferFraction(rows, saved: 0, total: 13)
        rows[0].state = .saved
        rows.append(Row(id: 1, title: "B", artist: "", state: .downloading(0)))
        precondition(importing == 1.0 / 13)
        precondition(Row.transferFraction(rows, saved: 1, total: 13) == importing)
    }
}
