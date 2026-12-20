import Foundation
import MediaPlayer
import UIKit
import ImageIO

enum OfflineLockScreenArtwork {
    struct Settings: Equatable {
        let immersive: Bool
        let motion: Bool
        static var current: Self {
            Self(immersive: preference("MT.offlinePlayer.lockScreenImmersive"),
                 motion: UserDefaults.standard.bool(forKey: "MT.offlinePlayer.lockScreenMotion"))
        }
    }

    static var favoriteEnabled: Bool { preference("MT.offlinePlayer.lockScreenFavorite") }
    private static func preference(_ key: String) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

    static func image(at url: URL?) async -> UIImage? {
        guard let url, !Task.isCancelled,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

#if compiler(>=6.2)
    @available(iOS 26.0, *)
    static func key(for variant: MotionArtworkRatio) -> String {
        variant == .square ? MPNowPlayingInfoProperty1x1AnimatedArtwork : MPNowPlayingInfoProperty3x4AnimatedArtwork
    }

    @available(iOS 26.0, *)
    static func placeholder(source: CGImage, ratio: MotionArtworkRatio, id: String,
                            request: @escaping @Sendable () async -> URL?) -> MPMediaItemAnimatedArtwork? {
        guard let frame = ratio.crop(source) else { return nil }
        let preview = UIImage(cgImage: frame)
        return MPMediaItemAnimatedArtwork(
            artworkID: id + "-" + ratio.rawValue,
            previewImageRequestHandler: { _ in preview },
            videoAssetFileURLRequestHandler: { _ in await request() }
        )
    }

    @available(iOS 26.0, *)
    static func movie(_ clip: MotionArtworkClip) -> MPMediaItemAnimatedArtwork {
        let preview = UIImage(cgImage: clip.firstFrame)
        return MPMediaItemAnimatedArtwork(
            artworkID: clip.id + "-" + clip.ratio.rawValue,
            previewImageRequestHandler: { _ in preview },
            videoAssetFileURLRequestHandler: { _ in clip.url }
        )
    }
#endif
}
