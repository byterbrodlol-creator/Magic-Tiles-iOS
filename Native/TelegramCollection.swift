import Foundation

/// The inline result ID is scoped to a Telegram query. Only a verified
/// album identity (or a canonical Spotify ID) persists in the library.
enum TelegramCollectionSource: Equatable {
    case inline(TelegramInlineMusicItem, TelegramMusicResults.AlbumSelection)
    case spotify(SpotifyCollectionLink)

    func card(_ row: TelegramMusicResults.JSON) -> TelegramMusicResults.CollectionCard? {
        switch self {
        case .inline(_, let album): return TelegramMusicResults.collectionCard(row, album: album)
        case .spotify(let link): return TelegramMusicResults.collectionCard(row, link: link)
        }
    }

    func key(for card: TelegramMusicResults.CollectionCard) -> String {
        switch self {
        case .inline(_, let album):
            let parts = [album.artist, album.title, album.date ?? ""].map(TelegramMusicResults.normalized)
            return "telegram:album:" + parts.joined(separator: ":") + ":\(card.count)"
        case .spotify(let link): return "spotify:\(link.kind.rawValue):\(link.id)"
        }
    }
}

struct TelegramCollectionOffer: Equatable {
    typealias Results = TelegramMusicResults
    let source: TelegramCollectionSource
    let bot: Int64
    let requestID: Int64
    let cardID: Int64
    let card: Results.CollectionCard
    let choice: TelegramMusicChoice

    var key: String { source.key(for: card) }
    var chat: Int64 { choice.chatID }
    var parents: Set<Int64> { [requestID, cardID, choice.messageID] }

    /// A preview can acquire artwork or a display name after the original
    /// URL-only response. The collection ID and keyboard must remain identical.
    func isSameAction(as fresh: Self) -> Bool {
        guard source == fresh.source, bot == fresh.bot, requestID == fresh.requestID,
              cardID == fresh.cardID, choice == fresh.choice, card.kind == fresh.card.kind,
              card.count == fresh.card.count else { return false }
        if case .spotify(let link) = source, card.title == "Spotify · \(link.id.suffix(6))" {
            return true
        }
        return card.title == fresh.card.title && card.artist == fresh.card.artist
    }

    /// The selected inline result itself can be edited into a photo with
    /// the album's keyboard. A pasted URL instead gets a new incoming reply.
    static func find(in rows: [Results.JSON], source: TelegramCollectionSource,
                     chat: Int64, bot: Int64, sent: Int64, getAll: Bool = true) -> Self? {
        let eligible = rows.filter { row in
            if case .inline = source, Results.int(row["id"]) == sent {
                return Results.int(row["chat_id"]) == chat && row["is_outgoing"] as? Bool == true
                    && Results.int(row["via_bot_user_id"]) == bot && !(row["sending_state"] is Results.JSON)
            }
            return Results.accepts(row, chatID: chat, senderID: bot, after: sent)
        }
        for row in eligible {
            guard let id = Results.int(row["id"]),
                  !Results.albumReplyHasConflictingParent(row, chat: chat, allowedParents: [sent]),
                  let card = source.card(row) else { continue }
            for candidate in eligible {
                guard let mid = Results.int(candidate["id"]), mid >= id,
                      !Results.albumReplyHasConflictingParent(candidate, chat: chat, allowedParents: [sent, id]),
                      mid == id || Results.albumLineage(candidate, chat: chat, allowedParents: [id]),
                      let choice = Results.albumButton(candidate, getAll: getAll) else { continue }
                return Self(source: source, bot: bot, requestID: sent, cardID: id, card: card, choice: choice)
            }
        }
        return nil
    }

    /// Only accept files received after this particular callback. TDLib can
    /// deliver updates out of order or repeat the same message in history.
    func batch(_ rows: [Results.JSON], after baseline: Int64) -> (tracks: [TelegramMusicTrack], finished: Bool) {
        var received: [Int64: TelegramMusicTrack] = [:]
        var finished = false
        for row in rows {
            guard Results.accepts(row, chatID: chat, senderID: bot, after: baseline),
                  !Results.albumReplyHasConflictingParent(row, chat: chat, allowedParents: parents) else { continue }
            if let track = Results.track(row) {
                received[track.messageID] = track
            } else if let body = Results.text(row), Results.normalized(body) == "finished",
                      Results.albumLineage(row, chat: chat, allowedParents: parents) {
                finished = true
            }
        }
        let audio = received.values.sorted { $0.messageID < $1.messageID }
        return (Array(audio.prefix(card.count)), finished || audio.count >= card.count)
    }
}

struct TelegramCollectionRow: Identifiable {
    enum State: Equatable { case waiting, downloading(Double), saved, failed }
    let id: Int
    var title: String
    var artist: String
    var cover: Data?
    var state: State = .waiting
    var fingerprint: String?
    var messageID: Int64? = nil

    enum PresentationID: Hashable { case message(Int64), position(Int) }
    var presentationID: PresentationID { messageID.map(PresentationID.message) ?? .position(id) }
}

extension TelegramCollectionRow {
    /// Include file progress between completed tracks, but do not reach 100%
    /// until all expected tracks have been saved into the library.
    static func transferFraction(_ rows: [Self], saved: Int, total: Int?) -> Double? {
        guard let total, total > 0 else { return nil }
        if saved >= total { return 1 }
        let current = rows.compactMap { row -> Double? in
            guard case .downloading(let fraction) = row.state, fraction.isFinite else { return nil }
            return min(1, max(0, fraction))
        }.max() ?? 0
        return min(1.0.nextDown, (Double(max(0, saved)) + current) / Double(total))
    }
}
