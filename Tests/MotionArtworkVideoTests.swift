import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation

#if !SPECTRUM_VISUAL_CAPTURE
@main struct MotionArtworkVideoChecks {
    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        for expected in [MotionArtworkRatio.square, .portrait] {
            let url = directory.appendingPathComponent("\(expected.rawValue).mp4")
            try await MotionArtworkVideoTests.writeMovie(url, width: 192, height: expected == .square ? 192 : 256)
            let (ratio, preview) = try await MotionArtworkVideo.read(url, requireSilent: true)
            precondition(ratio == expected)
            precondition(MotionArtworkRatio(size: CGSize(width: preview.width, height: preview.height)) == expected)
            // Only the first frame is red. Later frames are blue.
            let sample = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                   space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)!
            sample.draw(preview, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            withExtendedLifetime(sample) {
                let rgba = sample.data!.assumingMemoryBound(to: UInt8.self)
                precondition(rgba[0] > 180 && rgba[1] < 80 && rgba[2] < 80, "Expected the red first frame")
            }
        }

        try await checkCache(in: directory)
        let landscape = directory.appendingPathComponent("landscape.mp4")
        try await MotionArtworkVideoTests.writeMovie(landscape, width: 256, height: 192)
        await expectRejection(landscape)
        let corrupt = directory.appendingPathComponent("corrupt.mp4")
        try Data("invalid movie".utf8).write(to: corrupt)
        await expectRejection(corrupt)
        let truncated = directory.appendingPathComponent("truncated.mp4")
        try Data(contentsOf: landscape).prefix(24).write(to: truncated)
        await expectRejection(truncated)
        print("Motion artwork video passed square, portrait, first frame, landscape and corrupt file checks")
    }

    private static func expectRejection(_ url: URL) async {
        do { _ = try await MotionArtworkVideo.read(url, requireSilent: true) }
        catch { return }
        fatalError("Unexpectedly accepted \(url.lastPathComponent)")
    }

    private static func checkCache(in root: URL) async throws {
        let cache = root.appendingPathComponent("cache")
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockCatalog.self]
        let catalog = InternetArchiveCatalog(session: URLSession(configuration: config))
        let store = MotionArtworkStore(directory: cache, catalog: catalog) { url in
            precondition(url.host == "archive.org" && url.lastPathComponent == "cover.mp4")
            let temp = root.appendingPathComponent(UUID().uuidString)
            try FileManager.default.copyItem(at: root.appendingPathComponent("3x4.mp4"), to: temp)
            return temp
        }
        let query = MotionArtworkQuery(artist: "Con Te", album: "Winter", title: "Snow")!
        let supported = Set(MotionArtworkRatio.allCases)
        let fetched = await store.clips(for: query, supported: supported, allowNetwork: true)
        precondition(fetched.map(\.ratio) == [.portrait], "First download")
        let offline = MotionArtworkStore(directory: cache)
        let other = MotionArtworkQuery(artist: "Con Te", album: "Winter", title: "Snow (Edit)")!
        let rejected = await offline.clips(for: other, supported: supported, allowNetwork: false)
        precondition(rejected.isEmpty)
        let hit = await offline.clips(for: query, supported: supported, allowNetwork: false)
        precondition(hit.count == 1 && hit[0].id == fetched[0].id)
        try FileManager.default.removeItem(at: cache)
        withExtendedLifetime(hit) { precondition(FileManager.default.fileExists(atPath: hit[0].url.path)) }
        print("Motion artwork download, offline cache, mismatch rejection and live file retention passed")
    }
}

private final class MockCatalog: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let data: String
        switch url.path {
        case "/advancedsearch.php":
            precondition(!url.absoluteString.lowercased().contains("snow"))
            data = #"{"response":{"numFound":1,"docs":[{"identifier":"winter","title":"Winter","creator":"Con Te"}]}}"#
        case "/metadata/winter":
            data = #"{"metadata":{"mediatype":"audio","licenseurl":"https://creativecommons.org/publicdomain/zero/1.0/"},"files":[{"name":"Snow.mp3","title":"Snow","source":"original"},{"name":"cover.mp4","size":"5678","source":"original"}]}"#
        default: fatalError("Unexpected catalog request")
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
            headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(data.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
#endif

/// Shared by the macOS reader checks and the simulator's lock screen fixture.
struct MotionArtworkVideoTests {
    static func writeMovie(_ url: URL, width: Int, height: Int) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let compression: [String: Any] = [AVVideoExpectedSourceFrameRateKey: 4, AVVideoAllowFrameReorderingKey: false]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compression
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height
        ])
        precondition(writer.canAdd(input))
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        for index in 0..<3 {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing, ProcessInfo.processInfo.systemUptime < deadline else {
                    throw writer.error ?? CocoaError(.fileWriteUnknown)
                }
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            guard let pool = adaptor.pixelBufferPool else { throw CocoaError(.fileWriteUnknown) }
            let buffer = try frame(pool, red: index == 0)
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: 4))
            else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 3, timescale: 4))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    private static func frame(_ pool: CVPixelBufferPool, red: Bool) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBuffer) == kCVReturnSuccess,
              let buffer = pixelBuffer,
              CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { throw CocoaError(.fileWriteUnknown) }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let address = CVPixelBufferGetBaseAddress(buffer) else { throw CocoaError(.fileWriteUnknown) }
        let count = CVPixelBufferGetBytesPerRow(buffer) * CVPixelBufferGetHeight(buffer) / 4
        // BGRA pixels in little-endian memory.
        address.assumingMemoryBound(to: UInt32.self).initialize(repeating: red ? 0xffff0000 : 0xff0000ff, count: count)
        return buffer
    }
}
