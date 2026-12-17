import AVFoundation
import UniformTypeIdentifiers

/// The AVFoundation delegate is registered on .main. Only the request bookkeeping
/// and AVFoundation callbacks run there. Disk and network work is actor-isolated.
@MainActor final class AudioResourceLoader: NSObject, @preconcurrency AVAssetResourceLoaderDelegate {
    private let reader: CloudAudioReader
    private let length: Int64
    private let type: String
    private var tasks: [ObjectIdentifier:Task<Void,Never>] = [:]

    init(reader: CloudAudioReader, length: Int64) {
        self.reader = reader
        self.length = length
        type = UTType(filenameExtension:reader.track.file.ext)?.identifier ?? UTType.audio.identifier
    }
    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        let id = ObjectIdentifier(request)
        if let info = request.contentInformationRequest {
            info.contentLength = length
            info.contentType = type
            info.isByteRangeAccessSupported = true
        }
        guard let data = request.dataRequest else { request.finishLoading(); return true }
        let reader = reader, total = length
        tasks[id] = Task { [weak self] in
            defer { self?.tasks[id] = nil }
            do {
                guard data.requestedOffset >= 0, data.requestedOffset <= total, data.requestedLength >= 0 else {
                    throw CloudError.range
                }
                var offset = max(data.requestedOffset,data.currentOffset)
                let end = data.requestsAllDataToEndOfResource ? total :
                    data.requestedOffset + min(Int64(data.requestedLength),total - data.requestedOffset)
                while offset < end {
                    try Task.checkCancellation()
                    let bytes = try await reader.read(offset:offset,count:Int(min(end - offset,CloudAudioCache.chunk)))
                    guard !Task.isCancelled, !request.isCancelled, !request.isFinished else { return }
                    data.respond(with:bytes)
                    offset += Int64(bytes.count)
                }
                if !request.isCancelled && !request.isFinished { request.finishLoading() }
            } catch {
                if !request.isCancelled && !request.isFinished { request.finishLoading(with:error) }
            }
        }
        return true
    }
    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        tasks.removeValue(forKey:ObjectIdentifier(request))?.cancel()
    }
    func cancel() {
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
    }
    deinit { for task in tasks.values { task.cancel() } }
}

@MainActor final class CloudStreamingEngine {
    let reader: CloudAudioReader
    let asset: AVURLAsset
    private let loader: AudioResourceLoader?
    var streaming: Bool { loader != nil }

    init(reader: CloudAudioReader, length: Int64, local: CloudLocalAudio?) throws {
        self.reader = reader
        if let local {
            asset = AVURLAsset(url:local.audio.url)
            loader = nil
        } else {
            guard let url = URL(string:"spectrum-audio://track/" + reader.track.filename) else { throw CloudError.address }
            let delegate = AudioResourceLoader(reader:reader,length:length)
            loader = delegate
            asset = AVURLAsset(url:url)
            asset.resourceLoader.setDelegate(delegate,queue:.main)
        }
    }
    func cancel() { loader?.cancel() }
}
