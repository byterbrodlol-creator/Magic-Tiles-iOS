import CryptoKit
import SwiftUI
import UIKit

@main struct WeeklyArtOnlyFixture: App {
    var body: some Scene {
        WindowGroup {
            Text("Weekly native fixture artwork verification")
                .preferredColorScheme(.dark)
                .task { await Stage.record() }
        }
    }
}

@MainActor private enum Stage {
    static func save(_ value: [String:Any], to path:URL) throws {
        let data=try JSONSerialization.data(withJSONObject:value,options:[.sortedKeys,.prettyPrinted])
        try data.write(to:path,options:.atomic)
    }

    static func record() async {
        let docs=URL(fileURLWithPath:NSHomeDirectory()).appendingPathComponent("Documents",isDirectory:true)
        do {
            let art=docs.appendingPathComponent("weekly-native-art",isDirectory:true)
            try FileManager.default.createDirectory(at:art,withIntermediateDirectories:true)
            var seen=[String:String]()
            for seed in LiteralPinnedWeeklyArtwork.seeds {
                guard let bytes=LiteralPinnedWeeklyArtwork.art(seed),
                      let image=UIImage(data:bytes),image.size.width==480,image.size.height==480 else {
                    throw CocoaError(.fileWriteUnknown)
                }
                let name="weekly-art-\(seed).jpg"
                try bytes.write(to:art.appendingPathComponent(name),options:.atomic)
                seen[name]=SHA256.hash(data:bytes).map{String(format:"%02x",Int($0))}.joined()
            }
            guard seen.count==LiteralPinnedWeeklyArtwork.seeds.count else { throw CocoaError(.fileWriteUnknown) }
            try save(seen,to:art.appendingPathComponent("art-digests.json"))
            for _ in 0..<45 {
                if let win=UIApplication.shared.connectedScenes.compactMap({$0 as? UIWindowScene}).compactMap(\.keyWindow).first,
                   win.bounds.width==402,win.bounds.height==874,win.screen.scale==3,win.safeAreaInsets.top>0,win.safeAreaInsets.bottom>0 {
                    let safe=win.safeAreaInsets
                    try save(["width":Double(win.bounds.width),"height":Double(win.bounds.height),"scale":Double(win.screen.scale),
                              "nativeScale":Double(win.screen.nativeScale),"safeTop":Double(safe.top),"safeBottom":Double(safe.bottom),
                              "safeLeft":Double(safe.left),"safeRight":Double(safe.right),"os":ProcessInfo.processInfo.operatingSystemVersionString,
                              "timeZone":TimeZone.current.identifier],to:docs.appendingPathComponent("weekly-layout-metrics.json"))
                    try "written\n".write(to:docs.appendingPathComponent("weekly-native-art-ready"),atomically:true,encoding:.utf8)
                    return
                }
                try await Task.sleep(nanoseconds:100_000_000)
            }
            throw CocoaError(.fileWriteUnknown)
        } catch { 
            try? String(describing:error).write(to:docs.appendingPathComponent("weekly-native-art-error"),atomically:true,encoding:.utf8)
        }
    }
}
