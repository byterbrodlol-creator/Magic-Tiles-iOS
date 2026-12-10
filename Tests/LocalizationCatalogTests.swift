import Foundation

@main
struct LocalizationCatalogTests {
    static func main() {
        let catalog = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

        func bundle(_ language: String) -> Bundle {
            guard let bundle = Bundle(url: catalog.appendingPathComponent("\(language).lproj")) else {
                fatalError("Missing localization bundle: \(language)")
            }
            return bundle
        }

        let english = bundle("en")
        let russian = bundle("ru")
        precondition(english.localizedString(forKey: "Play", value: nil, table: nil) == "Play")
        precondition(russian.localizedString(forKey: "Play", value: nil, table: nil) == "Играть")

        func tracks(_ count: Int64, in bundle: Bundle, locale: String) -> String {
            let rule = bundle.localizedString(forKey: "%lld tracks", value: nil, table: nil)
            return String(format: rule, locale: Locale(identifier: locale), arguments: [count])
        }
        for (count, expected) in [(0, "0 треков"), (1, "1 трек"), (2, "2 трека"), (5, "5 треков"), (11, "11 треков"), (21, "21 трек")] {
            precondition(tracks(Int64(count), in: russian, locale: "ru_RU") == expected, expected)
        }
        precondition(tracks(1, in: english, locale: "en_US") == "1 track")
        precondition(tracks(2, in: english, locale: "en_US") == "2 tracks")
    }
}
