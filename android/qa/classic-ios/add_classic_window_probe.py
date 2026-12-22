#!/usr/bin/env python3
"""Optional test-only window observation beside the existing raw UIKit export.
Run after add_player_asset_export.py on the disposable pinned Test fixture copy, before its existing build.
"""
from pathlib import Path
import sys

p=Path(sys.argv[1]);s=p.read_text()
assert p.name=='SpectrumVisualFixture.swift' and 'SPECTRUM_QA_EXPORT_ASSETS' in s and 'let copying =' in s
needle='''            .task { if scenario != "weekly", scenario != "artist-album-empty", !ready && !failed { await prepare() } }
'''
assert s.count(needle)==1 and 'classic-window.json' not in s
s=s.replace(needle,needle+'''            .task {
                guard scenario == "classic", ProcessInfo.processInfo.environment["SPECTRUM_QA_EXPORT_ASSETS"] == "1" else { return }
                for _ in 0..<120 {
                    if Task.isCancelled { return }
                    let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                        .flatMap { $0.windows }.first { $0.isKeyWindow }
                    if let window, window.bounds.width > 0, window.safeAreaInsets.top > 0, window.safeAreaInsets.bottom > 0 {
                        let r = window.bounds, a = window.safeAreaInsets
                        let state: [String: Double] = ["width": Double(r.width), "height": Double(r.height),
                            "scale": Double(window.screen.scale), "top": Double(a.top), "bottom": Double(a.bottom),
                            "left": Double(a.left), "right": Double(a.right)]
                        let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents/classic-window.json")
                        if let data = try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]) {
                            try? data.write(to: url, options: .atomic)
                        }
                        return
                    }
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
            }
''',1)
p.write_text(s)
