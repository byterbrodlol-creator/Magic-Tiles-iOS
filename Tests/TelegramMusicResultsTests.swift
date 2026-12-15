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
        precondition(TelegramMusicResults.isMember(["status":["@type":"chatMemberStatusMember"]]))
        precondition(!TelegramMusicResults.isMember(["status":["@type":"chatMemberStatusLeft"]]))
        let codeProgress=(0...6).map { TelegramConnectionProgress.login(codeRequested:true,codeCount:$0,codeLength:6,passwordRequested:false,passwordCount:0,authorized:false) }
        precondition(zip(codeProgress,codeProgress.dropFirst()).allSatisfy{$0.0 < $0.1})
        let passwordProgress=TelegramConnectionProgress.login(codeRequested:true,codeCount:6,codeLength:6,passwordRequested:true,passwordCount:8,authorized:false)
        precondition(passwordProgress > codeProgress[6] && passwordProgress < 1)
        precondition(TelegramConnectionProgress.overall(login:1,joined:false,verified:false) == 1.0/3.0)
        precondition(TelegramConnectionProgress.overall(login:1,joined:true,verified:false) == 2.0/3.0)
        precondition(TelegramConnectionProgress.overall(login:1,joined:true,verified:true) == 1)
        precondition(TelegramLoginInput.phone("+1 (202) 555-0100") == "+12025550100")
        precondition(TelegramLoginInput.phone("1234567890") == nil)
        precondition(TelegramLoginInput.phone("+1abc2025550100") == nil)
        precondition(TelegramLoginInput.errorIdentifier("API_ID_INVALID") == "API_ID_INVALID")
        precondition(TelegramLoginInput.errorIdentifier("private account detail") == nil)
        print("Telegram music parser, connection progress and login fixtures passed")
    }
}
