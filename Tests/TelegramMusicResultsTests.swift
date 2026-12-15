import Foundation

@main struct TelegramMusicResultsTests {
    static func main() {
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
        print("Telegram music parser fixtures passed")
    }
}
