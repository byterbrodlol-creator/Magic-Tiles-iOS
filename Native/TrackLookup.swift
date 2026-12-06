import Foundation
import AVFoundation
import Speech
import SwiftUI

enum MetadataLookupError:LocalizedError {
    case missingTitle,noMatch,noCover,noLyrics,instrumental,invalidResponse,permission,unavailable,missingAudio,tooLong,noSpeech,timeout
    var errorDescription:String? {
        switch self{
        case .missingTitle:return "Enter the song title first."
        case .noMatch:return "No reliable match. Check the title, artist and recording version."
        case .noCover:return "No cover found for the matching release."
        case .noLyrics:return "No lyrics found for this recording."
        case .instrumental:return "This recording is marked as instrumental."
        case .invalidResponse:return "Invalid response from the metadata service."
        case .permission:return "Speech recognition permission was not granted."
        case .unavailable:return "On-device speech recognition is unavailable for this language. No audio was uploaded."
        case .missingAudio:return "The local audio file is missing or unreadable."
        case .tooLong:return "Local transcription currently supports tracks up to 30 minutes."
        case .noSpeech:return "No reliable speech was recognized. Singing over instruments may not be recognized."
        case .timeout:return "On-device recognition timed out."
        }
    }
}

enum TrackLookup {
    struct Query {
        let title:String,artist:String,album:String
        let duration:Double
        var knownArtist:Bool{!artist.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
    }
    struct LyricsMatch {
        let text:String
        let description:String
        let synced:Bool
    }
    struct CoverMatch {
        let data:Data
        let description:String
    }
    private struct LyricsRecord:Decodable {
        let trackName:String?
        let artistName:String?
        let albumName:String?
        let duration:Double?
        let instrumental:Bool?
        let plainLyrics:String?
        let syncedLyrics:String?
    }
    private struct MBResults:Decodable {let recordings:[Recording]}
    private struct Credit:Decodable {let name:String?;let artist:Artist?}
    private struct Artist:Decodable {let name:String?}
    private struct Release:Decodable {let id:String;let title:String}
    private struct Recording:Decodable {
        let id:String
        let title:String
        let length:Int?
        let credit:[Credit]?
        let releases:[Release]?
        enum CodingKeys:String,CodingKey{case id,title,length,releases;case credit="artist-credit"}
        var artist:String{(credit ?? []).compactMap{$0.name ?? $0.artist?.name}.joined(separator:" ")}
    }
    private static let agent="MagicTiles-iOS/0.25.0 (local music library)"
    static func canonical(_ value:String)->String {
        value.folding(options:[.caseInsensitive,.diacriticInsensitive],locale:Locale(identifier:"en_US_POSIX"))
            .components(separatedBy:CharacterSet.alphanumerics.inverted).filter{!$0.isEmpty}.joined()
    }
    private static func clean(_ s:String)->String{s.trimmingCharacters(in:.whitespacesAndNewlines)}
    private static func artistMatches(_ actual:String,_ query:Query)->Bool {
        !query.knownArtist || canonical(actual)==canonical(query.artist)
    }
    private static func sameTrack(_ title:String,_ artist:String,_ duration:Double?,_ query:Query,tolerance:Double)->Bool {
        guard canonical(title)==canonical(query.title),artistMatches(artist,query),
              let seconds=duration,seconds.isFinite,query.duration.isFinite,
              abs(seconds-query.duration)<=tolerance else{return false}
        return true
    }
    private static func url(_ base:String,_ params:[URLQueryItem])throws->URL {
        guard var parts=URLComponents(string:base) else{throw MetadataLookupError.invalidResponse}
        parts.queryItems=params
        guard let result=parts.url else{throw MetadataLookupError.invalidResponse}
        return result
    }
    private static func data(_ url:URL,limit:Int=2_000_000)async throws->Data {
        var request=URLRequest(url:url,timeoutInterval:18)
        request.setValue(agent,forHTTPHeaderField:"User-Agent")
        let (bytes,response)=try await URLSession.shared.data(for:request)
        try Task.checkCancellation()
        guard let http=response as? HTTPURLResponse,(200..<300).contains(http.statusCode),!bytes.isEmpty,bytes.count<=limit else{throw MetadataLookupError.invalidResponse}
        return bytes
    }
    private static func lyricsMatch(_ records:[LyricsRecord],query:Query)throws->LyricsMatch {
        let candidates=records.filter{sameTrack($0.trackName ?? "",$0.artistName ?? "",$0.duration,query,tolerance:3)}
        guard !candidates.isEmpty else{throw MetadataLookupError.noMatch}
        if !query.knownArtist,Set(candidates.map{canonical($0.artistName ?? "")}).count>1{throw MetadataLookupError.noMatch}
        let sorted=candidates.sorted{a,b in
            func score(_ r:LyricsRecord)->Double{
                let synced = !(r.syncedLyrics ?? "").isEmpty
                let album=(!query.album.isEmpty && canonical(r.albumName ?? "")==canonical(query.album)) ? 2.0:0
                return (synced ? 5.0:0)+album-abs((r.duration ?? 0)-query.duration)
            }
            return score(a)>score(b)
        }
        for item in sorted where item.instrumental != true{
            let timed=clean(item.syncedLyrics ?? "")
            let plain=clean(item.plainLyrics ?? "")
            let hasTiming = !TimedLyrics.parse(timed).isEmpty
            let text=hasTiming ? timed:plain
            if !text.isEmpty{
                return LyricsMatch(text:String(text.prefix(12000)),description:(item.artistName ?? "")+" · "+(item.trackName ?? ""),synced:hasTiming)
            }
        }
        if sorted.allSatisfy({$0.instrumental==true}){throw MetadataLookupError.instrumental}
        throw MetadataLookupError.noLyrics
    }
    static func lyrics(_ query:Query)async throws->LyricsMatch{
        guard !clean(query.title).isEmpty else{throw MetadataLookupError.missingTitle}
        let search=[URLQueryItem(name:"track_name",value:clean(query.title))]+(query.knownArtist ? [URLQueryItem(name:"artist_name",value:clean(query.artist))]:[])
        if query.knownArtist {
            var params=search+[URLQueryItem(name:"duration",value:String(Int(query.duration.rounded())))]
            if !query.album.isEmpty{params.append(URLQueryItem(name:"album_name",value:query.album))}
            do{
                let bytes=try await data(url("https://lrclib.net/api/get",params))
                let record=try JSONDecoder().decode(LyricsRecord.self,from:bytes)
                return try lyricsMatch([record],query:query)
            }catch is CancellationError{throw CancellationError()}
            catch MetadataLookupError.instrumental{throw MetadataLookupError.instrumental}
            catch{}
        }
        let bytes=try await data(url("https://lrclib.net/api/search",search))
        return try lyricsMatch(JSONDecoder().decode([LyricsRecord].self,from:bytes),query:query)
    }
    static func cover(_ query:Query)async throws->CoverMatch{
        guard !clean(query.title).isEmpty else{throw MetadataLookupError.missingTitle}
        func escaped(_ value:String)->String {
            value.replacingOccurrences(of:"\\",with:"\\\\").replacingOccurrences(of:"\"",with:"\\\"")
        }
        var search="recording:\""+escaped(clean(query.title))+"\""
        if query.knownArtist{search+=" AND artist:\""+escaped(clean(query.artist))+"\""}
        let params=[URLQueryItem(name:"query",value:search),URLQueryItem(name:"fmt",value:"json"),URLQueryItem(name:"limit",value:"20")]
        let bytes=try await data(url("https://musicbrainz.org/ws/2/recording/",params))
        let items=try JSONDecoder().decode(MBResults.self,from:bytes).recordings
        let matches=items.filter{item in
            sameTrack(item.title,item.artist,item.length.map{Double($0)/1000},query,tolerance:5)
        }.sorted{a,b in abs(Double(a.length ?? 0)/1000-query.duration)<abs(Double(b.length ?? 0)/1000-query.duration)}
        guard !matches.isEmpty else{throw MetadataLookupError.noMatch}
        if !query.knownArtist,Set(matches.map{canonical($0.artist)}).count>1{throw MetadataLookupError.noMatch}
        var checked=Set<String>()
        for item in matches{
            let releases=(item.releases ?? []).sorted{a,b in
                let sameA = !query.album.isEmpty && canonical(a.title)==canonical(query.album)
                let sameB = !query.album.isEmpty && canonical(b.title)==canonical(query.album)
                return sameA && !sameB
            }
            for release in releases{
                try Task.checkCancellation()
                guard checked.count<5 else{throw MetadataLookupError.noCover}
                guard UUID(uuidString:release.id) != nil,checked.insert(release.id).inserted,
                      let coverURL=URL(string:"https://coverartarchive.org/release/"+release.id+"/front-500") else{continue}
                do{
                    let bytes=try await data(coverURL,limit:8_000_000)
                    if let jpeg=CoverCache.jpeg(bytes){
                        return CoverMatch(data:jpeg,description:item.artist+" · "+release.title)
                    }
                }catch is CancellationError{throw CancellationError()}
                catch{}
            }
        }
        throw MetadataLookupError.noCover
    }
}

// One request per audio chunk; completion, timeout and cancellation are
// serialized to avoid double-resuming a checked continuation.
private final class SpeechChunkWaiter: @unchecked Sendable {
    private let lock=NSLock()
    private var continuation:CheckedContinuation<[TimedLyricLine],Error>?
    private var outcome:Result<[TimedLyricLine],Error>?
    private var task:SFSpeechRecognitionTask?
    func install(_ c:CheckedContinuation<[TimedLyricLine],Error>)->Bool{
        lock.lock()
        if let result=outcome{lock.unlock();c.resume(with:result);return false}
        continuation=c;lock.unlock();return true
    }
    func attach(_ recognition:SFSpeechRecognitionTask){
        lock.lock()
        if outcome != nil{lock.unlock();recognition.cancel();return}
        task=recognition;lock.unlock()
    }
    func finish(_ result:Result<[TimedLyricLine],Error>){
        lock.lock()
        guard outcome==nil else{lock.unlock();return}
        outcome=result
        let c=continuation,recognition=task
        continuation=nil;task=nil
        lock.unlock()
        recognition?.cancel()
        c?.resume(with:result)
    }
}

enum LocalLyricSpeech {
    struct Output {
        let lrc:String
        let recognized:Int
        let total:Int
    }
    private struct AudioChunk {
        let url:URL
        let offset:Double
        let duration:Double
    }
    private static func duration(_ url:URL)throws->Double{
        let file=try AVAudioFile(forReading:url)
        return Double(file.length)/file.processingFormat.sampleRate
    }
    // A small temporary PCM file is used for each 40-second segment.
    // No recording leaves the device, and temporary files are removed.
    private static func chunk(_ source:URL,offset:Double,length:Double)throws->AudioChunk{
        let input=try AVAudioFile(forReading:source)
        let format=input.processingFormat,rate=format.sampleRate
        guard rate>0,let buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:16384) else{throw MetadataLookupError.missingAudio}
        let start=AVAudioFramePosition((offset*rate).rounded())
        guard start<input.length else{throw MetadataLookupError.missingAudio}
        input.framePosition=start
        let target=min(input.length-start,AVAudioFramePosition((length*rate).rounded()))
        let path=FileManager.default.temporaryDirectory.appendingPathComponent("mt-speech-"+UUID().uuidString+".caf")
        do{
            let out=try AVAudioFile(forWriting:path,settings:format.settings,commonFormat:format.commonFormat,interleaved:format.isInterleaved)
            var copied:AVAudioFramePosition=0
            while copied<target{
                try input.read(into:buffer,frameCount:AVAudioFrameCount(min(16384,target-copied)))
                guard buffer.frameLength>0 else{break}
                try out.write(from:buffer)
                copied+=AVAudioFramePosition(buffer.frameLength)
            }
            guard copied>0 else{throw MetadataLookupError.missingAudio}
            return AudioChunk(url:path,offset:Double(start)/rate,duration:Double(copied)/rate)
        }catch{try? FileManager.default.removeItem(at:path);throw error}
    }
    private static func phraseLines(_ segments:[SFTranscriptionSegment],offset:Double,end:Double)->[TimedLyricLine] {
        var lines:[TimedLyricLine]=[]
        var words:[String]=[],start=offset,last=offset
        func flush(){
            if !words.isEmpty{lines.append(TimedLyricLine(time:start,text:words.joined(separator:" ")));words=[]}
        }
        for seg in segments{
            guard seg.timestamp.isFinite,seg.duration.isFinite,!seg.substring.isEmpty else{continue}
            let time=min(end,max(offset,offset+seg.timestamp))
            if !words.isEmpty && (time-last>1.3 || time-start>4.0 || words.count>=8){
                flush()
                if time-last>1.3{lines.append(TimedLyricLine(time:min(time,last+0.25),text:""))}
            }
            if words.isEmpty{start=time}
            words.append(seg.substring)
            last=min(end,max(time,time+seg.duration))
        }
        flush()
        if !lines.isEmpty{lines.append(TimedLyricLine(time:min(end,last+0.35),text:""))}
        return lines
    }
    @MainActor private static func recognize(_ recognizer:SFSpeechRecognizer,chunk:AudioChunk)async throws->[TimedLyricLine]{
        let waiter=SpeechChunkWaiter()
        return try await withTaskCancellationHandler(operation:{
            try await withCheckedThrowingContinuation{(c:CheckedContinuation<[TimedLyricLine],Error>) in
                guard waiter.install(c) else{return}
                let request=SFSpeechURLRecognitionRequest(url:chunk.url)
                request.requiresOnDeviceRecognition=true
                request.shouldReportPartialResults=false
                request.taskHint = .dictation
                let task=recognizer.recognitionTask(with:request){result,error in
                    if let result=result,result.isFinal{
                        waiter.finish(.success(phraseLines(result.bestTranscription.segments,offset:chunk.offset,end:chunk.offset+chunk.duration)))
                    }else if let error=error{waiter.finish(.failure(error))}
                }
                waiter.attach(task)
                DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+90){[weak waiter] in waiter?.finish(.failure(MetadataLookupError.timeout))}
            }
        },onCancel:{waiter.finish(.failure(CancellationError()))})
    }
    @MainActor static func transcribe(_ url:URL,language:String,progress:(Int,Int)->Void)async throws->Output{
        let auth=await withCheckedContinuation{(c:CheckedContinuation<SFSpeechRecognizerAuthorizationStatus,Never>) in
            SFSpeechRecognizer.requestAuthorization{c.resume(returning:$0)}
        }
        try Task.checkCancellation()
        guard auth == .authorized else{throw MetadataLookupError.permission}
        let locale=language=="Device" ? Locale.current:Locale(identifier:language)
        guard let recognizer=SFSpeechRecognizer(locale:locale),recognizer.supportsOnDeviceRecognition,recognizer.isAvailable else{throw MetadataLookupError.unavailable}
        let seconds=try await Task.detached(priority:.utility){try duration(url)}.value
        guard seconds.isFinite,seconds>0 else{throw MetadataLookupError.missingAudio}
        guard seconds<=1800 else{throw MetadataLookupError.tooLong}
        let total=Int(ceil(seconds/40)),step=40.0
        var all:[TimedLyricLine]=[],recognized=0
        for index in 0..<total{
            try Task.checkCancellation()
            progress(index+1,total)
            let offset=Double(index)*step
            let part=try await Task.detached(priority:.utility){try chunk(url,offset:offset,length:min(step,seconds-offset))}.value
            do{
                defer{try? FileManager.default.removeItem(at:part.url)}
                try Task.checkCancellation()
                let result=try await recognize(recognizer,chunk:part)
                if result.contains(where:{!$0.text.isEmpty}){recognized+=1;all.append(contentsOf:result)}
                else{all.append(TimedLyricLine(time:offset,text:""))}
            }catch is CancellationError{throw CancellationError()}
            catch{all.append(TimedLyricLine(time:offset,text:""))}
        }
        try Task.checkCancellation()
        guard recognized>0 else{throw MetadataLookupError.noSpeech}
        let lrc=all.sorted{$0.time<$1.time}.map{TimedLyrics.stamp($0.time)+" "+$0.text}.joined(separator:"\n")
        return Output(lrc:String(lrc.prefix(12000)),recognized:recognized,total:total)
    }
}
