#!/usr/bin/env python3
"""Add a test-only byte tap to an isolated copy of the exact archived Swift fixture."""
from hashlib import sha256
from pathlib import Path
import sys

file=Path(sys.argv[1])
raw=file.read_bytes()
expected="f79b9f8c0462791c63eaa9718f1b9af315a7a3a46ea10f140bbca13f1a9fd76e"
if sha256(raw).hexdigest()!=expected:
    raise SystemExit("Never apply the evidence tap to a different or already edited fixture")
s=raw.decode("utf-8")
scene='''        let samples = try WeeklyFixtureData.make()
'''
assert s.count(scene)==1
# Leave state and renderer unchanged; persist actual UIWindow metrics after SwiftUI's first frame.
s=s.replace(scene,'''        if let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first {
            let frame = window.bounds
            let safe = window.safeAreaInsets
            let metrics: [String: Any] = [
                "width": Double(frame.width), "height": Double(frame.height),
                "scale": Double(window.screen.scale), "nativeScale": Double(window.screen.nativeScale),
                "safeTop": Double(safe.top), "safeBottom": Double(safe.bottom),
                "safeLeft": Double(safe.left), "safeRight": Double(safe.right),
                "os": ProcessInfo.processInfo.operatingSystemVersionString,
                "timeZone": TimeZone.current.identifier
            ]
            if let bytes = try? JSONSerialization.data(withJSONObject: metrics, options: [.sortedKeys]) {
                try? bytes.write(to: documents.appendingPathComponent("weekly-layout-metrics.json"), options: .atomic)
            }
        }
        let samples = try WeeklyFixtureData.make()
''',1)
p='''        return renderer.image { renderer in
'''
assert s.count(p)==1
s=s.replace(p,'''        let jpeg = renderer.image { renderer in
''',1)
p='''        }.jpegData(compressionQuality: 0.92)
    }

    static func make'''
assert s.count(p)==1
s=s.replace(p,'''        }.jpegData(compressionQuality: 0.92)
        if let jpeg {
            let dir = URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Documents/weekly-native-art", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? jpeg.write(to: dir.appendingPathComponent("weekly-art-\\(seed).jpg"), options: .atomic)
        }
        return jpeg
    }

    static func make''',1)
file.write_text(s,encoding="utf-8")
