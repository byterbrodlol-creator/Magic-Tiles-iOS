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
        let onboardingKeys = [
            "onboard.language",
            "onboard.language.detail",
            "onboard.system.detail",
            "onboard.welcome",
            "onboard.welcome.detail",
            "onboard.account",
            "onboard.account.detail",
            "onboard.account.open",
            "onboard.account.guest",
            "onboard.account.signed",
            "onboard.profile",
            "onboard.profile.detail",
            "onboard.profile.open",
            "onboard.profile.guest",
            "onboard.engine",
            "onboard.engine.detail",
            "onboard.engine.adaptive",
            "onboard.engine.phonon",
            "onboard.appearance",
            "onboard.appearance.detail",
            "onboard.appearance.preview",
            "onboard.style",
            "onboard.theme",
            "onboard.ready",
            "onboard.ready.detail",
            "onboard.quick",
            "onboard.quick.detail",
            "onboard.finish",
            "onboard.skip",
            "onboard.next",
            "onboard.back",
            "onboard.help",
            "onboard.help.detail",
            "onboard.replay",
            "onboard.replayTips",
            "onboard.gotIt",
            "onboard.dismissTips",
            "onboard.guide",
            "onboard.module.song",
            "onboard.tip.import",
            "onboard.tip.import.detail",
            "onboard.tip.files",
            "onboard.tip.files.detail",
            "onboard.tip.analysis",
            "onboard.tip.analysis.detail",
            "onboard.tip.results",
            "onboard.tip.results.detail",
            "onboard.tip.edit",
            "onboard.tip.edit.detail",
            "onboard.tip.source",
            "onboard.tip.source.detail",
            "onboard.tip.find",
            "onboard.tip.find.detail",
            "onboard.tip.recognize",
            "onboard.tip.recognize.detail",
            "onboard.tip.save",
            "onboard.tip.save.detail",
            "onboard.tip.lyricmode",
            "onboard.tip.lyricmode.detail",
            "onboard.tip.difficulty",
            "onboard.tip.difficulty.detail",
            "onboard.tip.play",
            "onboard.tip.play.detail",
            "onboard.module.studio",
            "onboard.tip.studio",
            "onboard.tip.studio.detail",
            "onboard.tip.tools",
            "onboard.tip.tools.detail",
            "onboard.tip.map",
            "onboard.tip.map.detail",
            "onboard.tip.chartSave",
            "onboard.tip.chartSave.detail",
            "onboard.tip.lrc",
            "onboard.tip.lrc.detail",
            "onboard.tip.vion",
            "onboard.tip.vion.detail",
            "onboard.module.multi",
            "onboard.tip.multi",
            "onboard.tip.multi.detail",
            "onboard.tip.room",
            "onboard.tip.room.detail",
            "onboard.tip.modes",
            "onboard.tip.modes.detail",
            "onboard.tip.matchsong",
            "onboard.tip.matchsong.detail",
            "onboard.tip.share",
            "onboard.tip.share.detail",
            "onboard.tip.ready",
            "onboard.tip.ready.detail",
            "onboard.module.appearance",
            "onboard.tip.appearance",
            "onboard.tip.appearance.detail",
            "onboard.tip.themeStudio",
            "onboard.tip.themeStudio.detail",
            "onboard.tip.beat",
            "onboard.tip.beat.detail",
            "onboard.tip.highlights",
            "onboard.tip.highlights.detail",
            "onboard.module.profile",
            "onboard.tip.profile",
            "onboard.tip.profile.detail",
            "onboard.tip.security",
            "onboard.tip.security.detail",
            "onboard.tip.friends",
            "onboard.tip.friends.detail",
            "onboard.module.advanced",
            "onboard.tip.audio",
            "onboard.tip.audio.detail",
            "onboard.tip.library",
            "onboard.tip.library.detail",
            "onboard.tip.performance",
            "onboard.tip.performance.detail",
            "onboard.tip.cloud",
            "onboard.tip.cloud.detail",
            "onboard.tip.language",
            "onboard.tip.language.detail"
        ]
        for key in onboardingKeys {
            precondition(english.localizedString(forKey: key, value: nil, table: nil) != key, key)
            precondition(russian.localizedString(forKey: key, value: nil, table: nil) != key, key)
        }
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
