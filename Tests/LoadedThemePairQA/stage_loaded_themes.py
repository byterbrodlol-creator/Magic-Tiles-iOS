#!/usr/bin/env python3
"""Stage two off-production iOS fixtures on the verified e07a2c2 tree."""
from pathlib import Path
from hashlib import sha256
import subprocess
import sys

kit=Path(__file__).resolve().parent
repo=Path(sys.argv[1]).resolve()
fixture=repo/"Tests/SpectrumVisualFixture.swift"
ui=repo/"Tests/ApplePlayerUI/ApplePlayerUITests.swift"
# The caller uses git archive, not the live checkout. Check full pristine bytes.
want="9d37159f9b49d2f91ecea4cab44a0e6428cdc2f5a6536f9238050d050a65175f"
assert sha256(fixture.read_bytes()).hexdigest()==want
assert sha256(ui.read_bytes()).hexdigest()=="174a6364fa380d10d0a1a5f7981128247b1919bdf83fd212706256271359fd26"
exporter = kit/"add_player_asset_export.py"
assert subprocess.check_output(["git","hash-object",str(exporter)],text=True).strip()=="7c277fcb6bd7eb412d636b4ed0407411ee79078c"
subprocess.run([sys.executable,str(exporter),str(fixture)],check=True)
s=fixture.read_text()
def repl(a,b):
    global s
    assert s.count(a)==1, a
    s=s.replace(a,b,1)
repl('''        let assets = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Documents/spectrum-native-assets", isDirectory: true)
''','''        let exportCase = ProcessInfo.processInfo.environment["SPECTRUM_QA_EXPORT_CASE"] ?? ""
        let pairs = ["loaded-spectrum", "loaded-liquid"]
        if scenario == "paired-loaded-themes" && (!copying || !pairs.contains(exportCase)) {
            failed = true
            return
        }
        let assets = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Documents/spectrum-native-assets", isDirectory: true)
            .appendingPathComponent(scenario == "paired-loaded-themes" ? exportCase : "", isDirectory: true)
''')
repl('''                    try Data(contentsOf: file).write(to: assets.appendingPathComponent(wavName), options: .atomic)
''','''                    let originalAudio = try Data(contentsOf: file)
                    if scenario == "paired-loaded-themes" {
                        guard let raw = game.audioURL(for: id), try Data(contentsOf: raw) == originalAudio,
                              stored.displayTitle == titles[i], stored.artist == "Spectrum QA",
                              stored.duration == 15, stored.displayLyrics == lyrics else {
                            throw CocoaError(.fileReadCorruptFile)
                        }
                    }
                    try originalAudio.write(to: assets.appendingPathComponent(wavName), options: .atomic)
''')
repl('''        let recordingLyrics = scenario == "library-liquid"
''','''        if scenario == "paired-loaded-themes" {
            let prefs = UserDefaults.standard
            prefs.set(MusicAppearance.classic.rawValue, forKey: MusicAppearance.key)
            prefs.set(false, forKey: MusicAppearance.miniProgressKey)
            prefs.set(false, forKey: WaveTelegram.automaticEnabledKey)
            prefs.set(false, forKey: "MT.offlinePlayer.vinylStyle")
            prefs.set(false, forKey: "MT.offlinePlayer.lockScreenImmersive")
            prefs.set(false, forKey: "MT.offlinePlayer.lockScreenMotion")
            prefs.set("Queue", forKey: "player.library.sort")
            prefs.removeObject(forKey: "MT.offlinePlayer.order")
            prefs.set(1.0, forKey: "MT.volume")
        }
        let recordingLyrics = scenario == "library-liquid"
''')
repl('''        if scenario == "library-liquid" || scenario == "library-classic" || TelegramLayoutFixture.enabled { tab = 0 }
''','''        if scenario == "paired-loaded-themes" || scenario == "library-liquid" ||
            scenario == "library-classic" || TelegramLayoutFixture.enabled { tab = 0 }
''')
# Record actual native safe area and effect of actual app preference, out of the paint tree.
needle='''            .task { if scenario != "weekly", scenario != "artist-album-empty", !ready && !failed { await prepare() } }
'''
repl(needle,needle+'''            .task {
                guard scenario == "paired-loaded-themes" else { return }
                let events = ProcessInfo.processInfo.environment
                guard let lane = events["SPECTRUM_QA_EXPORT_CASE"], ["loaded-spectrum", "loaded-liquid"].contains(lane) else { return }
                let target = lane == "loaded-liquid" ? MusicAppearance.liquid : MusicAppearance.spectrum
                let docs = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents")
                for _ in 0..<900 {
                    if Task.isCancelled { return }
                    let actual = UserDefaults.standard.string(forKey: MusicAppearance.key).flatMap(MusicAppearance.init(rawValue:))
                    let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                        .flatMap { $0.windows }.first { $0.isKeyWindow }
                    if actual == target, actual?.effective == target, let window,
                       window.bounds.width > 0, window.safeAreaInsets.top > 0, window.safeAreaInsets.bottom > 0 {
                        let r = window.bounds, a = window.safeAreaInsets
                        let output: [String: Any] = ["appearanceRaw": target.rawValue,
                            "appearanceEffective": target.effective.rawValue,
                            "locale": Locale.current.identifier, "timeZone": TimeZone.current.identifier,
                            "width": Double(r.width), "height": Double(r.height), "scale": Double(window.screen.scale),
                            "top": Double(a.top), "bottom": Double(a.bottom), "left": Double(a.left), "right": Double(a.right)]
                        if let data = try? JSONSerialization.data(withJSONObject: output, options: [.sortedKeys]) {
                            try? data.write(to: docs.appendingPathComponent(lane + "-native-window.json"), options: .atomic)
                        }
                        return
                    }
                    try? await Task.sleep(nanoseconds: 80_000_000)
                }
            }
''')
fixture.write_text(s)
ui.write_text(ui.read_text()+"\n"+(kit/"LoadedThemePairMethods.swift").read_text())
