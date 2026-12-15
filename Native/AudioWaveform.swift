import Foundation
import AVFoundation

enum AudioWaveform {
    private static let cache: NSCache<NSString,NSArray> = {
        let cache=NSCache<NSString,NSArray>();cache.countLimit=16;return cache
    }()
    static func samples(_ url:URL,key:String)throws->[Float] {
        if let hit=cache.object(forKey:key as NSString) as? [NSNumber]{return hit.map(\.floatValue)}
        let file=try AVAudioFile(forReading:url,commonFormat:.pcmFormatFloat32,interleaved:false),count=512
        guard file.length>0,let buffer=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:4096) else{return []}
        var bins=[Float](repeating:0,count:count),offset:Int64=0
        while offset<file.length {
            try Task.checkCancellation()
            try file.read(into:buffer,frameCount:AVAudioFrameCount(min(4096,file.length-offset)))
            let frames=Int(buffer.frameLength)
            guard frames>0,let channels=buffer.floatChannelData else{break}
            for i in stride(from:0,to:frames,by:8) {
                let bin=min(count-1,Int(Double(offset+Int64(i))/Double(file.length)*Double(count)))
                for c in 0..<Int(buffer.format.channelCount){bins[bin]=max(bins[bin],abs(channels[c][i]))}
            }
            offset+=Int64(frames)
        }
        try Task.checkCancellation()
        guard offset > 0 else { return [] }
        let peak=max(0.001,bins.max() ?? 1)
        bins=bins.map{min(1,$0/peak)}
        cache.setObject(bins.map{NSNumber(value:$0)} as NSArray,forKey:key as NSString)
        return bins
    }
}
