import Foundation
import AVFoundation

enum AudioWaveform {
    private static let cache: NSCache<NSString,NSArray> = {
        let cache=NSCache<NSString,NSArray>();cache.countLimit=16;return cache
    }()
    enum Envelope: String { case peak, rms }

    static func samples(_ url: URL, key: String, envelope: Envelope = .peak) throws -> [Float] {
        let cacheKey = "\(envelope.rawValue):\(key)" as NSString
        if let hit=cache.object(forKey:cacheKey) as? [NSNumber]{return hit.map(\.floatValue)}
        let file=try AVAudioFile(forReading:url,commonFormat:.pcmFormatFloat32,interleaved:false),count=512
        guard file.length>0,let buffer=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:4096) else{return []}
        var bins=[Float](repeating:0,count:count),offset:Int64=0
        var sampleCounts = [Int](repeating: 0, count: count)
        while offset<file.length {
            try Task.checkCancellation()
            try file.read(into:buffer,frameCount:AVAudioFrameCount(min(4096,file.length-offset)))
            let frames=Int(buffer.frameLength)
            guard frames>0,let channels=buffer.floatChannelData else{break}
            for i in stride(from:0,to:frames,by:8) {
                let bin=min(count-1,Int(Double(offset+Int64(i))/Double(file.length)*Double(count)))
                for c in 0..<Int(buffer.format.channelCount) {
                    let sample = channels[c][i]
                    guard sample.isFinite else { continue }
                    switch envelope {
                    case .peak: bins[bin] = max(bins[bin], abs(sample))
                    case .rms:
                        bins[bin] += sample * sample
                        sampleCounts[bin] += 1
                    }
                }
            }
            offset+=Int64(frames)
        }
        try Task.checkCancellation()
        guard offset > 0 else { return [] }
        if envelope == .rms {
            // Keep the RMS in linear amplitude until neighboring bins have
            // been combined. A peak in a window must not flatten the bar.
            bins = zip(bins, sampleCounts).map { power, count in
                count > 0 ? sqrt(power / Float(count)) : 0
            }
        }
        let peak=max(0.001,bins.max() ?? 1)
        bins=bins.map{min(1,$0/peak)}
        cache.setObject(bins.map{NSNumber(value:$0)} as NSArray,forKey:cacheKey)
        return bins
    }
}
