#if canImport(CoreML) && canImport(AVFoundation)
import Foundation
import CoreML
import AVFoundation

// Experimental adapter for the pinned HTDemucs Core ML export, iOS 17+.
// Run synchronously on a dedicated worker, never on the UI/audio thread.
@available(iOS 17.0, macOS 14.0, *)
final class DemucsInference {
    enum Failure: Error { case modelContract, audio, invalidSample }
    static let sampleRate = 44100.0
    static let stemNames = ["vocals","drums","bass","other"]
    private let model: MLModel
    private let frames: Int
    private let lock = NSLock()

    init(compiledModel: URL) throws {
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndGPU
        model = try MLModel(contentsOf: compiledModel, configuration: config)
        guard let input = model.modelDescription.inputDescriptionsByName["audio"]?.multiArrayConstraint,
              let output = model.modelDescription.outputDescriptionsByName["sources"]?.multiArrayConstraint else {
            throw Failure.modelContract
        }
        let shape = input.shape.map(\.intValue)
        guard shape.count == 3, shape[0] == 1, shape[1] == 2,
              (220500...441000).contains(shape[2]), input.dataType == .float32,
              output.shape.map(\.intValue) == [1,4,2,shape[2]],
              output.dataType == .float32 || output.dataType == .float16 else { throw Failure.modelContract }
        frames = shape[2]
    }

    private func predict(_ audio: [[Float]]) throws -> [[Float]] {
        try autoreleasepool {
            let input = try MLMultiArray(shape:[1,2,NSNumber(value:frames)],dataType:.float32)
            let stride = input.strides.map(\.intValue)
            let ptr = input.dataPointer.assumingMemoryBound(to:Float.self)
            for c in 0..<2 { for j in 0..<frames {
                ptr[c*stride[1]+j*stride[2]] = audio[c][j]
            } }
            let provider = try MLDictionaryFeatureProvider(dictionary:["audio":MLFeatureValue(multiArray:input)])
            let prediction = try model.prediction(from:provider)
            guard let output = prediction.featureValue(for:"sources")?.multiArrayValue,
                  output.shape.map(\.intValue) == [1,4,2,frames] else { throw Failure.modelContract }
            let s = output.strides.map(\.intValue)
            var result = [[Float]](repeating:[], count:8)
            for c in 0..<8 {
                let base = (c/2)*s[1]+(c%2)*s[2]
                if output.dataType == .float32 {
                    let p = output.dataPointer.assumingMemoryBound(to:Float.self)
                    result[c] = (0..<frames).map { p[base+$0*s[3]] }
                } else if output.dataType == .float16 {
                    let p = output.dataPointer.assumingMemoryBound(to:Float16.self)
                    result[c] = (0..<frames).map { Float(p[base+$0*s[3]]) }
                } else { throw Failure.modelContract }
            }
            return result
        }
    }

    // Stream source-aligned planar stereo stems to the caller. The caller owns
    // any disk output and must discard partial results if this function throws.
    func separate(_ url: URL, check: () throws -> Void = {},
                  progress: (Double) -> Void = {_ in},
                  emit: ([[Float]]) throws -> Void) throws {
        while !lock.try() { try check(); Thread.sleep(forTimeInterval:0.05) }
        defer { lock.unlock() }
        try check()
        let file = try AVAudioFile(forReading:url,commonFormat:.pcmFormatFloat32,interleaved:false)
        let source = file.processingFormat
        guard file.length > 0, source.sampleRate.isFinite, source.sampleRate > 0,
              Double(file.length)/source.sampleRate <= 45*60,
              let target = AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:Self.sampleRate,channels:2,interleaved:false),
              let converter = AVAudioConverter(from:source,to:target),
              let input = AVAudioPCMBuffer(pcmFormat:source,frameCapacity:8192),
              let output = AVAudioPCMBuffer(pcmFormat:target,frameCapacity:8192) else { throw Failure.audio }
        converter.sampleRateConverterQuality = AVAudioQuality.high.rawValue
        converter.primeMethod = .none
        if source.channelCount == 1 { converter.channelMap = [0,0] }
        let expected = Double(file.length)/source.sampleRate*Self.sampleRate
        var drained = false
        var readError: Error?
        var stalled = 0
        var emitted = 0
        let window = try StemWindow(size:frames,overlap:min(44100,frames/4))
        try window.run(read:{ requested in
            if drained { return [[],[]] }
            while true {
                try check()
                let cap = AVAudioFrameCount(min(requested,8192))
                guard let block = AVAudioPCMBuffer(pcmFormat:target,frameCapacity:cap) else { throw Failure.audio }
                var error: NSError?
                let status = converter.convert(to:block,error:&error) { requested,status in
                    guard file.framePosition < file.length, readError == nil else {
                        status.pointee = .endOfStream; return nil
                    }
                    do {
                        try file.read(into:input,frameCount:min(max(1,requested),input.frameCapacity))
                        status.pointee = input.frameLength > 0 ? .haveData : .endOfStream
                        return input.frameLength > 0 ? input : nil
                    } catch { readError=error; status.pointee = .endOfStream; return nil }
                }
                if let error { throw error }
                if let readError { throw readError }
                if status == .error { throw Failure.audio }
                drained = status == .endOfStream
                let n=Int(block.frameLength)
                if n>0, let data=block.floatChannelData {
                    stalled=0
                    return (0..<2).map { Array(UnsafeBufferPointer(start:data[$0],count:n)) }
                }
                if drained { return [[],[]] }
                stalled+=1
                if stalled>8 { throw Failure.audio }
            }
        },predict:{try self.predict($0)},emit:{ block in
            try check()
            try emit(block)
            emitted += block[0].count
            progress(min(0.99,Double(emitted)/expected))
        },check:check)
        _ = output // allocated only to verify target buffer format
        guard emitted>0 else { throw Failure.audio }
        progress(1)
    }
}
#endif
