#if canImport(CPhonon)
import Foundation
import AVFoundation

// The caller owns the returned temporary file. No audio is sent to a service.
@available(iOS 17.0, macOS 14.0, *)
enum PhononVocal {
    enum Failure: Error { case unavailable, invalidAudio, silence }
    static func extract(_ url:URL, model:URL, token:PhononCancellation,
                        progress:(Double)->Void) throws -> URL {
        try PhononV3.withSeparationLock(token:token) {
            let input=try AVAudioFile(forReading:url)
            let duration=Double(input.length)/input.processingFormat.sampleRate
            guard duration.isFinite,duration>0,duration<=600,
                  let format=AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:44100,channels:2,interleaved:false) else {
                throw Failure.invalidAudio
            }
            let dest=FileManager.default.temporaryDirectory.appendingPathComponent("mt-vocals-"+UUID().uuidString+".caf")
            do {
                var count=0
                var squares=0.0
                var peak=0.0
                do {
                    let writer=try AVAudioFile(forWriting:dest,settings:format.settings,commonFormat:.pcmFormatFloat32,interleaved:false)
                    let separator=try DemucsInference(compiledModel:model)
                    try separator.separate(url,check:{try token.check()},progress:progress,emit:{ block in
                        let n=block[0].count
                        guard n>0,let pcm=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(n)),
                              let data=pcm.floatChannelData else {throw Failure.invalidAudio}
                        pcm.frameLength=AVAudioFrameCount(n)
                        for c in 0..<2 {
                            block[c].withUnsafeBufferPointer{ if let p=$0.baseAddress {data[c].update(from:p,count:n)} }
                            for sample in block[c] {let v=Double(sample);squares+=v*v;peak=max(peak,abs(v))}
                        }
                        try writer.write(from:pcm)
                        count+=n
                    })
                }
                try token.check()
                guard count>0,abs(Double(count)/44100-duration)<0.05 else{throw Failure.invalidAudio}
                guard sqrt(squares/Double(count*2))>0.00005,peak>0.0005 else{throw Failure.silence}
                return dest
            } catch {
                try? FileManager.default.removeItem(at:dest)
                throw error
            }
        }
    }
}
#endif
