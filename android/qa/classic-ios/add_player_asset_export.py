#!/usr/bin/env python3
"""Add a test-only raw asset tap to the pinned Spectrum visual fixture."""
from hashlib import sha256
from pathlib import Path
import sys

file=Path(sys.argv[1])
raw=file.read_bytes()
expected="9d37159f9b49d2f91ecea4cab44a0e6428cdc2f5a6536f9238050d050a65175f"
if sha256(raw).hexdigest()!=expected:
    raise SystemExit("Never apply this hook to an unpinned test source")
s=raw.decode()
p='''        let colors: [UIColor] = [.systemPink, .systemPurple, .systemTeal]
        for i in titles.indices.reversed() {
'''
assert s.count(p)==1
s=s.replace(p,'''        let colors: [UIColor] = [.systemPink, .systemPurple, .systemTeal]
        let copying = ProcessInfo.processInfo.environment["SPECTRUM_QA_EXPORT_ASSETS"] == "1"
        let assets = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Documents/spectrum-native-assets", isDirectory: true)
        var manifest = [[String: Any]]()
        if copying { try? FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true) }
        for i in titles.indices.reversed() {
''',1)
p='''                let id = try await game.importExternalAudio(file, title: titles[i], artist: "Spectrum QA",
                    archive: credit, fallbackCover: cover.jpegData(compressionQuality: 0.85),
                    synchronizedLyrics: lyrics)
'''
assert s.count(p)==1
s=s.replace(p,'''                let jpeg = cover.jpegData(compressionQuality: 0.85)
                let id = try await game.importExternalAudio(file, title: titles[i], artist: "Spectrum QA",
                    archive: credit, fallbackCover: jpeg, synchronizedLyrics: lyrics)
                if copying {
                    guard let jpeg, let stored = game.songLibrary.track(id: id),
                          let visibleCover = Game.displayCoverURL(stored) else { throw CocoaError(.fileNoSuchFile) }
                    let renderedName = "art-rendered-\\(i).jpg"
                    let artExtension = visibleCover.pathExtension.lowercased()
                    guard ["jpeg","jpg","png"].contains(artExtension) else { throw CocoaError(.fileReadCorruptFile) }
                    let visibleName = "art-library-\\(i)." + artExtension
                    let wavName = "fixture-\\(i).wav"
                    try jpeg.write(to: assets.appendingPathComponent(renderedName), options: .atomic)
                    try Data(contentsOf: visibleCover).write(to: assets.appendingPathComponent(visibleName), options: .atomic)
                    try Data(contentsOf: file).write(to: assets.appendingPathComponent(wavName), options: .atomic)
                    manifest.append(["index": i, "title": titles[i], "artist": "Spectrum QA",
                                     "sourceAlbum": "Synthetic Audio QA", "audio": wavName,
                                     "renderedJPEG": renderedName, "libraryCover": visibleName,
                                     "lyrics": lyrics, "seconds": 15])
                }
''',1)
p='''        if scenario == "smart-playback" {
            let result = await exerciseSmartPlayback()
'''
assert s.count(p)==1
s=s.replace(p,'''        if copying {
            do {
                guard manifest.count == 3 else { throw CocoaError(.fileReadCorruptFile) }
                let data = try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys])
                try data.write(to: assets.appendingPathComponent("library-manifest.json"), options: .atomic)
            } catch {
                failed = true
                return
            }
        }
        if scenario == "smart-playback" {
            let result = await exerciseSmartPlayback()
''',1)
file.write_text(s,encoding="utf-8")
