import Foundation
import SwiftUI
import UIKit
import CoreText

enum InterfaceLanguage: String, CaseIterable, Identifiable {
    case system, en, ru

    static let storageKey = "MT.interfaceLanguage"
    var id: String { rawValue }

    var label: LocalizedStringKey {
        switch self {
        case .system: return "System default"
        case .en: return "English"
        case .ru: return "Русский"
        }
    }

    var locale: Locale {
        let language = L10n.language(for: self)
        guard self == .system else { return Locale(identifier: language) }
        let preferred = Locale.preferredLanguages.first ?? "en"
        return L10n.baseLanguage(preferred) == language ? Locale(identifier: preferred) : Locale(identifier: language)
    }
}

enum L10n {
    private static let bundles: [String: Bundle] = Dictionary(
        uniqueKeysWithValues: Bundle.main.localizations.compactMap { language in
            guard let path = Bundle.main.path(forResource: language, ofType: "lproj"),
                  let bundle = Bundle(path: path) else { return nil }
            return (language, bundle)
        }
    )

    static var selection: InterfaceLanguage {
        let value = UserDefaults.standard.string(forKey: InterfaceLanguage.storageKey) ?? ""
        return InterfaceLanguage(rawValue: value) ?? .system
    }

    static var locale: Locale { selection.locale }

    static func baseLanguage(_ identifier: String) -> String {
        Locale(identifier: identifier).languageCode ?? "en"
    }

    static func language(
        for selection: InterfaceLanguage,
        preferred: [String] = Locale.preferredLanguages
    ) -> String {
        if selection != .system { return selection.rawValue }
        let supported = Set(InterfaceLanguage.allCases.filter { $0 != .system }.map(\.rawValue))
        return preferred.map(baseLanguage).first(where: supported.contains) ?? "en"
    }

    static func text(_ key: String, locale: Locale = L10n.locale) -> String {
        let fallback = bundles["en"]?.localizedString(forKey: key, value: nil, table: nil) ?? key
        return bundles[baseLanguage(locale.identifier)]?.localizedString(forKey: key, value: fallback, table: nil) ?? fallback
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        let locale = L10n.locale
        return String(format: text(key, locale: locale), locale: locale, arguments: arguments)
    }

    static func count(_ key: String, _ count: Int) -> String {
        format(key, Int64(count))
    }

    // Existing status strings remain English in the model. Translate at presentation,
    // including statuses produced before the user changed languages.
    static func notice(_ value: String) -> String {
        if value.isEmpty { return value }
        let translated = text(value)
        if translated != value { return translated }
        for prefix in noticePrefixes where value.hasPrefix(prefix) {
            return text(prefix) + notice(String(value.dropFirst(prefix.count)))
        }
        if value.hasPrefix("Checking "), value.hasSuffix(" chart…") {
            let mode = String(value.dropFirst("Checking ".count).dropLast(" chart…".count))
            return format("Checking %@ chart…", text(mode))
        }
        if value.hasPrefix("Vion imported · "), let separator = value.range(of: " · ", options: .backwards),
           separator.lowerBound > value.index(value.startIndex, offsetBy: "Vion imported".count) {
            let title = value[value.index(value.startIndex, offsetBy: "Vion imported · ".count)..<separator.lowerBound]
            return text("Vion imported · ") + String(title) + " · " + text(String(value[separator.upperBound...]))
        }
        let segments = value.components(separatedBy: " · ")
        if segments.count == 2 && (segments.first == "ENDLESS" || segments.contains(where: { $0.hasSuffix(" tiles") })) {
            return segments.map(notice).joined(separator: " · ")
        }
        let parts = value.split(separator: " ", maxSplits: 1)
        if parts.count == 2, let count = Int(parts[0]), parts[1] == "tiles" {
            return self.count("%lld tiles", count)
        }
        return value
    }

    private static let noticePrefixes = [
        "Could not import selected files: ", "Vion import failed: ",
        "Audio import failed: ", "Could not start match. Retrying: ",
        "Original lyrics kept. Local synchronization unavailable: ", "Original lyrics kept. ",
        "Searching cover · ", "Cover found · ", "Searching lyrics · ",
        "Synced lyrics found · ", "Original lyrics found · ",
        "Timed lyrics found for another recording. Review before replacing. "
    ]

    static func artist(_ track: SavedTrack) -> String {
        if let artist = track.userArtist { return artist.isEmpty ? text("Unknown artist") : artist }
        if let artist = track.metadata?.artist, !artist.isEmpty { return artist }
        return text("Unknown artist")
    }

    static func bytes(_ size: Int) -> String {
        let magnitude = Double(size)
        let units: [(Double, String)] = [
            (1_000_000_000, "%@ GB"), (1_000_000, "%@ MB"), (1_000, "%@ kB"), (1, "%@ B")
        ]
        let unit = units.first { magnitude >= $0.0 } ?? (1, "%@ B")
        let number = (magnitude / unit.0).formatted(.number.precision(.fractionLength(0...1)).locale(locale))
        return format(unit.1, number)
    }

    static func part(_ role: MPRole) -> String {
        let instruments = role.stems.map { stem in
            text(stem == "other" ? "Other instruments" : stem.capitalized)
        }.joined(separator: " + ")
        return role.part.map { format("%@ · Part %@", instruments, $0) } ?? instruments
    }

    static func theme(_ key: String) -> String {
        let title = ThemeStyle.title(key)
        return ThemeStyle.builtInThemes.contains(key) ? text(title) : title
    }

    private static let cyrillicFonts: Set<String> = Set(
        ["AvenirNext-Heavy", "AvenirNext-HeavyItalic"].filter { name in
            guard UIFont(name: name, size: 12) != nil else { return false }
            let font = CTFontCreateWithName(name as CFString, 12, nil)
            let characters = CTFontCopyCharacterSet(font) as CharacterSet
            return "АБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯабвгдеёжзийклмнопрстуфхцчшщъыьэюя"
                .unicodeScalars.allSatisfy { characters.contains($0) }
        }
    )

    static func font(_ name: String, size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        if baseLanguage(locale.identifier) != "ru" || cyrillicFonts.contains(name) {
            return .custom(name, size: size, relativeTo: style)
        }
        let fallback = Font.system(size: size, weight: .heavy)
        return name.hasSuffix("Italic") ? fallback.italic() : fallback
    }
}
