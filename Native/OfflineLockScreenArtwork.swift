import Foundation
import AVFoundation
import CoreGraphics
import CoreVideo
import MediaPlayer
import UIKit

/// Uses the existing album cover, never the game's display renderer.
/// The system requests a movie only when it needs the animated variant.
enum OfflineLockScreenArtwork {
    struct Settings: Equatable {
        let immersive: Bool
        let motion: Bool
        static var current: Self {
            Self(immersive: preference("MT.offlinePlayer.lockScreenImmersive"),
                 motion: preference("MT.offlinePlayer.lockScreenMotion"))
        }
    }

    static var favoriteEnabled: Bool { preference("MT.offlinePlayer.lockScreenFavorite") }
    private static func preference(_ key: String) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

#if compiler(>=6.2)
    @available(iOS 26.0, *)
    static func make(source: CGImage, id: UUID, revision: String, portrait: Bool, motion: Bool) -> MPMediaItemAnimatedArtwork? {
        let width = 720, height = portrait ? 960 : 720
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: bitmapInfo) else { return nil }
        draw(source, into: context, width: width, height: height, zoom: 1)
        guard let frame = context.makeImage() else { return nil }
        let preview = UIImage(cgImage: frame)
        let movie = Movie(source: source, width: width, height: height, motion: motion)
        // Keep the ID stable for identical artwork; changing the underlying
        // cover, variant or motion preference invalidates the system cache.
        let variant = portrait ? "3x4" : "1x1"
        return MPMediaItemAnimatedArtwork(
            artworkID: "\(id.uuidString)-\(revision)-\(variant)-\(motion)-v1",
            previewImageRequestHandler: { _ in preview },
            videoAssetFileURLRequestHandler: { _ in await movie.url() }
        )
    }

    /// The handlers retain this actor for the lifetime of the artwork. Requests
    /// for the same variant share one render and a valid local file URL.
    private actor Movie {
        let source: CGImage
        let width: Int
        let height: Int
        let motion: Bool
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SpectrumLockArt-\(UUID().uuidString)", isDirectory: true)
        private var work: Task<URL?, Never>?

        init(source: CGImage, width: Int, height: Int, motion: Bool) {
            self.source = source; self.width = width; self.height = height; self.motion = motion
        }

        func url() async -> URL? {
            if let work { return await work.value }
            let source = source, width = width, height = height, motion = motion, directory = directory
            let worker = Task.detached(priority: .utility) {
                await OfflineLockScreenArtwork.renderMovie(source: source, width: width, height: height, motion: motion, directory: directory)
            }
            work = worker
            let value = await worker.value
            if value == nil { work = nil }
            return value
        }

        deinit {
            work?.cancel()
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private static let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue

    private static func draw(_ source: CGImage, into context: CGContext, width: Int, height: Int, zoom: CGFloat) {
        let w = CGFloat(width), h = CGFloat(height)
        let scale = max(w / CGFloat(source.width), h / CGFloat(source.height)) * zoom
        let imageWidth = CGFloat(source.width) * scale, imageHeight = CGFloat(source.height) * scale
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: (w - imageWidth) / 2, y: (h - imageHeight) / 2,
                                        width: imageWidth, height: imageHeight))
    }

    private static func renderMovie(source: CGImage, width: Int, height: Int, motion: Bool, directory: URL) async -> URL? {
        let url = directory.appendingPathComponent("artwork.mp4")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width, AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 1_600_000]
            ])
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
            ]
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attributes)
            guard writer.canAdd(input) else { return nil }
            writer.add(input)
            guard writer.startWriting() else { return nil }
            defer { if writer.status == .writing { writer.cancelWriting() } }
            writer.startSession(atSourceTime: .zero)
            guard let pool = adaptor.pixelBufferPool else { return nil }
            let fps: Int32 = motion ? 24 : 12
            let count = Int(fps) * 4
            let deadline = ProcessInfo.processInfo.systemUptime + 20
            for index in 0..<count {
                while !input.isReadyForMoreMediaData {
                    guard !Task.isCancelled, writer.status == .writing,
                          ProcessInfo.processInfo.systemUptime < deadline else { return nil }
                    try await Task.sleep(nanoseconds: 5_000_000)
                }
                guard !Task.isCancelled, ProcessInfo.processInfo.systemUptime < deadline else { return nil }
                // A gentle seamless breath, rather than a hard cut at the loop.
                let phase = Double(index) / Double(count) * 2 * Double.pi
                let zoom = motion ? CGFloat(1 + 0.035 * (1 - cos(phase))) : 1
                guard appendFrame(source, width: width, height: height, zoom: zoom,
                                  pool: pool, adaptor: adaptor, at: CMTime(value: Int64(index), timescale: fps)) else { return nil }
            }
            input.markAsFinished()
            writer.endSession(atSourceTime: CMTime(value: Int64(count), timescale: fps))
            await writer.finishWriting()
            guard writer.status == .completed else { return nil }
            return url
        } catch { return nil }
    }

    private static func appendFrame(_ source: CGImage, width: Int, height: Int, zoom: CGFloat,
                                    pool: CVPixelBufferPool, adaptor: AVAssetWriterInputPixelBufferAdaptor, at time: CMTime) -> Bool {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer) == kCVReturnSuccess,
              let buffer = buffer else { return false }
        guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return false }
        let drew = autoreleasepool { () -> Bool in
            guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo) else { return false }
            draw(source, into: context, width: width, height: height, zoom: zoom)
            return true
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return drew && adaptor.append(buffer, withPresentationTime: time)
    }
#endif
}
