import Foundation

// Only structured TDLib audio and explicit callback choices are accepted.
// Text from a bot is not interpreted as a file, URL, command, or executable code.
struct TelegramMusicTrack: Identifiable, Equatable {
    let chatID: Int64
    let messageID: Int64
    let fileID: Int32
    let title: String
    let artist: String
    let duration: Int
    let size: Int64
    var id: String { "\(chatID):\(messageID):\(fileID)" }
}

struct TelegramMusicChoice: Identifiable, Equatable {
    let chatID: Int64
    let messageID: Int64
    let label: String
    let data: String
    var id: String { "\(chatID):\(messageID):\(label):\(data)" }
}

enum TelegramMusicResults {
    typealias JSON = [String: Any]
    static func int(_ value: Any?) -> Int64? {
        if let n = value as? NSNumber { return n.int64Value }
        if let s = value as? String { return Int64(s) }
        return nil
    }
    static func type(_ json: JSON?) -> String { json?["@type"] as? String ?? "" }
    static func accepts(_ message: JSON, chatID: Int64, senderID: Int64, after baseline: Int64) -> Bool {
        guard int(message["chat_id"]) == chatID,
              let id = int(message["id"]), id > baseline,
              message["is_outgoing"] as? Bool == false,
              let sender = message["sender_id"] as? JSON,
              type(sender) == "messageSenderUser",
              int(sender["user_id"]) == senderID else { return false }
        return true
    }
    static func track(_ message: JSON) -> TelegramMusicTrack? {
        guard let chat = int(message["chat_id"]), let id = int(message["id"]),
              let content = message["content"] as? JSON, type(content) == "messageAudio",
              let audio = content["audio"] as? JSON, let file = audio["audio"] as? JSON,
              let rawID = int(file["id"]), let fileID = Int32(exactly: rawID), fileID > 0 else { return nil }
        let name = (audio["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let filename = audio["file_name"] as? String ?? "Audio"
        return .init(chatID: chat, messageID: id, fileID: fileID,
                     title: String((name.isEmpty ? (filename as NSString).deletingPathExtension : name).prefix(250)),
                     artist: String((audio["performer"] as? String ?? "").prefix(250)),
                     duration: Int(max(0, min(86400, int(audio["duration"]) ?? 0))),
                     size: max(int(file["size"]) ?? 0, int(file["expected_size"]) ?? 0))
    }
    static func choices(_ message: JSON) -> [TelegramMusicChoice] {
        guard let chat = int(message["chat_id"]), let id = int(message["id"]),
              let markup = message["reply_markup"] as? JSON, type(markup) == "replyMarkupInlineKeyboard",
              let rows = markup["rows"] as? [[JSON]] else { return [] }
        var seen = Set<String>()
        return rows.flatMap { $0 }.compactMap { button -> TelegramMusicChoice? in
            guard let kind = button["type"] as? JSON, type(kind) == "inlineKeyboardButtonTypeCallback",
                  let data = kind["data"] as? String, !data.isEmpty, data.utf8.count <= 256,
                  Data(base64Encoded: data) != nil,
                  let label = button["text"] as? String, !label.isEmpty else { return nil }
            let value = TelegramMusicChoice(chatID: chat, messageID: id, label: String(label.prefix(200)), data: data)
            return seen.insert(value.id).inserted ? value : nil
        }.prefix(60).map { $0 }
    }
    static func text(_ message: JSON) -> String? {
        guard let content = message["content"] as? JSON, type(content) == "messageText",
              let formatted = content["text"] as? JSON, let text = formatted["text"] as? String else { return nil }
        return String(text.prefix(600))
    }
}
