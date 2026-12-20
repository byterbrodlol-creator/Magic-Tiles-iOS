import AVFoundation
import CoreGraphics
import Foundation
#if canImport(UIKit)
import UIKit
#endif

enum MotionArtworkRatio: String, CaseIterable, Sendable {
    case square = "1x1", portrait = "3x4"

    init?(size: CGSize) {
        let w = abs(size.width).rounded(), h = abs(size.height).rounded()
        guard w > 0, h > 0, max(w, h) <= 4096 else { return nil }
        if w == h { self = .square }
        else if w * 4 == h * 3 { self = .portrait }
        else { return nil }
    }

    func crop(_ source: CGImage) -> CGImage? {
        let width = self == .square ? 1 : 3
        let height = self == .square ? 1 : 4
        let factor = min(source.width / width, source.height / height)
        guard factor > 0 else { return nil }
        let w = width * factor, h = height * factor
        return source.cropping(to: CGRect(x: (source.width - w) / 2, y: (source.height - h) / 2,
                                          width: w, height: h))
    }
}

enum MotionArtworkVideo {
    static let maxBytes = 24 * 1024 * 1024

    /// Only self-contained local movie files may reach the lock screen.
    static func read(_ url: URL, requireSilent: Bool = false) async throws -> (MotionArtworkRatio, CGImage) {
        guard url.isFileURL, let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              (1...maxBytes).contains(bytes) else { throw CocoaError(.fileReadCorruptFile) }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let header = try file.read(upToCount: 12),
              header.dropFirst(4).prefix(4).elementsEqual("ftyp".utf8) else { throw CocoaError(.fileReadCorruptFile) }
        let asset = AVURLAsset(url: url, options: [
            AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue
        ])
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0, duration <= 30, try await asset.load(.isPlayable),
              try await asset.load(.hasProtectedContent) == false else { throw CocoaError(.fileReadCorruptFile) }
        if requireSilent {
            guard try await asset.loadTracks(withMediaType: .audio).isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        }
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard tracks.count == 1, let track = tracks.first else { throw CocoaError(.fileReadCorruptFile) }
        let (size, transform, fps) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
        guard fps > 0, fps <= 60, let ratio = MotionArtworkRatio(size: size.applying(transform)) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try Task.checkCancellation()
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 960, height: 960)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 10)
        let (first, _) = try await generator.image(at: .zero)
        guard let preview = ratio.crop(first) else { throw CocoaError(.fileReadCorruptFile) }
        return (ratio, preview)
    }

#if canImport(UIKit)
    static func inspect(_ url: URL) async throws -> (ratio: MotionArtworkRatio, preview: UIImage) {
        let (ratio, frame) = try await read(url)
        return (ratio, UIImage(cgImage: frame))
    }
#endif
}
