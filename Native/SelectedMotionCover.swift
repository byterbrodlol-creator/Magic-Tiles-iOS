import AVFoundation
import CoreTransferable
import UIKit
import UniformTypeIdentifiers

/// Photos only grants access to the source file during the transfer. Keep the
/// silent copy until the editor saves it or discards the selection.
final class SelectedMotionCover: Transferable {
    let url: URL
    let preview: Data

    private init(url: URL, preview: Data) {
        self.url = url
        self.preview = preview
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            guard #available(iOS 26.0, *) else { throw CocoaError(.fileReadCorruptFile) }
            return try await prepare(received.file)
        }
    }

    @available(iOS 26.0, *)
    static func prepare(_ source: URL) async throws -> SelectedMotionCover {
        let invalid = CocoaError(.fileReadCorruptFile)
        guard source.isFileURL, let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              (1...MotionArtworkVideo.maxBytes).contains(size) else { throw invalid }
        try Task.checkCancellation()
        let asset = AVURLAsset(url: source, options: [
            AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue
        ])
        guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw invalid }
        let range = try await video.load(.timeRange)
        guard range.duration.seconds > 0, range.duration.seconds <= 30 else { throw invalid }

        // Passthrough preserves the original frames and orientation. Only the
        // video track is exported, so Photos audio never reaches the player.
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw invalid }
        try track.insertTimeRange(range, of: video, at: .zero)
        track.preferredTransform = try await video.load(.preferredTransform)
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough)
        else { throw invalid }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        do {
            try await exporter.export(to: url, as: .mov)
            try Task.checkCancellation()
            let artwork = try await MotionArtworkVideo.inspect(url)
            guard let preview = artwork.preview.jpegData(compressionQuality: 0.87) else { throw invalid }
            try Task.checkCancellation()
            return SelectedMotionCover(url: url, preview: preview)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }
}
