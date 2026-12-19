import Foundation
import AVFoundation
import Speech
import SwiftUI

enum MetadataLookupError:LocalizedError {
    case missingTitle,noMatch,noCover,noLyrics,instrumental,invalidResponse,permission,unavailable,missingAudio,tooLong,noSpeech,timeout
    case http(Int), sourcesFailed(String)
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
        case .http(let code):return "HTTP \(code)"
        case .sourcesFailed(let details):return details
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
        var needsTimingReview:Bool=false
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
    private struct StoreResults:Decodable{let results:[StoreTrack]}
    private struct StoreTrack:Decodable{
        let trackName:String?
        let artistName:String?
        let collectionName:String?
        let trackTimeMillis:Int?
        let artworkUrl100:String?
    }
    private struct DeezerResults:Decodable{let data:[DeezerTrack]?}
    private struct DeezerAlbum:Decodable{
        let title:String?
        let cover_big:String?
        let cover_medium:String?
        let cover:String?
    }
    private struct DeezerTrack:Decodable{
        let title:String?
        let duration:Int?
        let artist:Artist?
        let album:DeezerAlbum?
    }
    private struct PlainLyrics:Decodable{let lyrics:String?}
    static let coverSources=["Auto","iTunes","Deezer","MusicBrainz"]
    static let lyricSources=["Auto","LRCLIB","Lyrics.ovh"]
    private static let agent="MagicTiles-iOS/0.27.1 (local music library)"
    private static func artistAlias(_ value:String)->String{
        // Stage-name prefix is often written with a mixture of Cyrillic and Latin.
        value.replacingOccurrences(of:#"(?i)^[mм][cс]\.?\s+"#,with:"MC ",options:.regularExpression)
    }
    private static func aliases(_ value:String)->Set<String>{
        let fixed=artistAlias(value)
        let latin=fixed.applyingTransform(.toLatin,reverse:false) ?? fixed
        return Set([canonical(value),canonical(fixed),canonical(latin)].filter{!$0.isEmpty})
    }
    private static func namesMatch(_ a:String,_ b:String)->Bool{
        !aliases(a).isDisjoint(with:aliases(b))
    }
    private static func validDuration(_ value:Double?)->Double?{
        guard let value=value,value.isFinite,value>0 else{return nil}
        return value
    }
    static func canonical(_ value:String)->String {
        value.folding(options:[.caseInsensitive,.diacriticInsensitive],locale:Locale(identifier:"en_US_POSIX"))
            .components(separatedBy:CharacterSet.alphanumerics.inverted).filter{!$0.isEmpty}.joined()
    }
    private static func clean(_ s:String)->String{s.trimmingCharacters(in:.whitespacesAndNewlines)}
    private static func artistMatches(_ actual:String,_ query:Query)->Bool {
        if !query.knownArtist || namesMatch(actual,query.artist){return true}
        let separators=CharacterSet(charactersIn:",;/&")
        let requested=query.artist.components(separatedBy:separators).map{clean($0)}.filter{canonical($0).count>=3}
        let returned=actual.components(separatedBy:separators).map{clean($0)}.filter{canonical($0).count>=3}
        return requested.contains{part in namesMatch(part,actual) || returned.contains{namesMatch(part,$0)}}
    }
    private static func sameTrack(_ title:String,_ artist:String,_ duration:Double?,_ query:Query,tolerance:Double)->Bool {
        guard namesMatch(title,query.title),artistMatches(artist,query) else{return false}
        if let seconds=validDuration(duration),let length=validDuration(query.duration){
            return abs(seconds-length)<=tolerance
        }
        // Unknown duration can only be used with an explicit artist.
        return query.knownArtist
    }
    private static func url(_ base:String,_ params:[URLQueryItem])throws->URL {
        guard var parts=URLComponents(string:base) else{throw MetadataLookupError.invalidResponse}
        parts.queryItems=params
        guard let result=parts.url else{throw MetadataLookupError.invalidResponse}
        return result
    }
    private static func data(_ url:URL,limit:Int=2_000_000)async throws->Data {
        var request=URLRequest(url:url,timeoutInterval:9)
        request.setValue(agent,forHTTPHeaderField:"User-Agent")
        let (bytes,response)=try await URLSession.shared.data(for:request)
        try Task.checkCancellation()
        guard let http=response as? HTTPURLResponse else{throw MetadataLookupError.invalidResponse}
        guard (200..<300).contains(http.statusCode) else{throw MetadataLookupError.http(http.statusCode)}
        guard !bytes.isEmpty,bytes.count<=limit else{throw MetadataLookupError.invalidResponse}
        return bytes
    }
    private static func lyricsMatch(_ records:[LyricsRecord],query:Query)throws->LyricsMatch{
        let candidates=records.filter{sameTrack($0.trackName ?? "",$0.artistName ?? "",$0.duration,query,tolerance:35)}
        guard !candidates.isEmpty else{throw MetadataLookupError.noMatch}
        if !query.knownArtist,Set(candidates.map{canonical($0.artistName ?? "")}).count>1{throw MetadataLookupError.noMatch}
        func distance(_ record:LyricsRecord)->Double{
            guard let duration=validDuration(record.duration),let length=validDuration(query.duration) else{return 100}
            return abs(duration-length)
        }
        let sorted=candidates.sorted{a,b in
            func score(_ r:LyricsRecord)->Double{
                let synced = !(r.syncedLyrics ?? "").isEmpty && distance(r)<=3
                let album=(!query.album.isEmpty && namesMatch(r.albumName ?? "",query.album)) ? 2.0:0
                let availableTiming = !(r.syncedLyrics ?? "").isEmpty
                return (synced ? 200.0:availableTiming ? 100.0:0)+album-distance(r)
            }
            return score(a)>score(b)
        }
        for item in sorted where item.instrumental != true{
            let timed=clean(item.syncedLyrics ?? "")
            let lines=TimedLyrics.parse(timed)
            let hasTiming=lines.contains{!$0.text.isEmpty}
            let needsReview=hasTiming && distance(item)>3
            let plain=clean(item.plainLyrics ?? "")
            let text=hasTiming ? timed:plain
            if !text.isEmpty{
                let durationNote=needsReview ? " · recording duration differs; check timing":""
                return LyricsMatch(text:String(text.prefix(12000)),description:(item.artistName ?? "")+" · "+(item.trackName ?? "")+" (LRCLIB)"+durationNote,synced:hasTiming,needsTimingReview:needsReview)
            }
        }
        if sorted.allSatisfy({$0.instrumental==true}){throw MetadataLookupError.instrumental}
        throw MetadataLookupError.noLyrics
    }
    private static func lrclib(_ query:Query)async throws->LyricsMatch{
        let search=[URLQueryItem(name:"track_name",value:clean(query.title))]+(query.knownArtist ? [URLQueryItem(name:"artist_name",value:artistAlias(clean(query.artist)))]:[])
        var fallback:LyricsMatch?
        var last:Error=MetadataLookupError.noMatch
        if query.knownArtist,let duration=validDuration(query.duration){
            var params=search+[URLQueryItem(name:"duration",value:String(Int(duration.rounded())))]
            if !query.album.isEmpty{params.append(URLQueryItem(name:"album_name",value:query.album))}
            do{
                let bytes=try await data(url("https://lrclib.net/api/get",params))
                let record=try JSONDecoder().decode(LyricsRecord.self,from:bytes)
                let match=try lyricsMatch([record],query:query)
                if match.synced && !match.needsTimingReview{return match}
                fallback=match
            }catch{try Task.checkCancellation();last=error}
        }
        // Structured search, full keyword search, then title alone.
        // Every returned record still passes local matching.
        let broad=[URLQueryItem(name:"q",value:clean(query.title+" "+artistAlias(query.artist)))]
        let title=[URLQueryItem(name:"q",value:clean(query.title))]
        let credits=query.artist.components(separatedBy:CharacterSet(charactersIn:",;/&")).map{clean($0)}.filter{canonical($0).count>=3}
        let singleArtistQueries=credits.prefix(3).map{credit in
            [URLQueryItem(name:"track_name",value:clean(query.title)),URLQueryItem(name:"artist_name",value:artistAlias(credit))]
        }
        for params in [search,broad]+singleArtistQueries+[title]{
            try Task.checkCancellation()
            do{
                let bytes=try await data(url("https://lrclib.net/api/search",params))
                let match=try lyricsMatch(JSONDecoder().decode([LyricsRecord].self,from:bytes),query:query)
                if match.synced && !match.needsTimingReview{return match}
                if fallback==nil || (match.synced && fallback?.synced != true){fallback=match}
            }catch{
                try Task.checkCancellation();last=error
                // No point making several requests to an unavailable service.
                if error is URLError{break}
                if case MetadataLookupError.http(let code)=error,code==429 || code>=500{break}
            }
        }
        if let fallback=fallback{return fallback}
        throw last
    }
    private static func lyricsOVH(_ query:Query)async throws->LyricsMatch{
        guard query.knownArtist else{throw MetadataLookupError.noMatch}
        var allowed=CharacterSet.urlPathAllowed
        allowed.remove(charactersIn:"/?#%")
        var attempted=Set<String>()
        var last:Error=MetadataLookupError.noLyrics
        for artist in [clean(query.artist),artistAlias(clean(query.artist))] where attempted.insert(artist).inserted{
            guard let a=artist.addingPercentEncoding(withAllowedCharacters:allowed),
                  let t=clean(query.title).addingPercentEncoding(withAllowedCharacters:allowed),
                  let endpoint=URL(string:"https://api.lyrics.ovh/v1/"+a+"/"+t) else{continue}
            do{
                let bytes=try await data(endpoint)
                let record=try JSONDecoder().decode(PlainLyrics.self,from:bytes)
                let text=clean(record.lyrics ?? "")
                guard !text.isEmpty else{throw MetadataLookupError.noLyrics}
                return LyricsMatch(text:String(text.prefix(12000)),description:artist+" · "+query.title+" (Lyrics.ovh · unverified recording)",synced:false)
            }catch{try Task.checkCancellation();last=error;if error is URLError{break}}
        }
        throw last
    }
    static func lyrics(_ query:Query,source:String="Auto")async throws->LyricsMatch{
        guard !clean(query.title).isEmpty else{throw MetadataLookupError.missingTitle}
        var failures:[String]=[]
        for provider in source=="Auto" ? ["LRCLIB","Lyrics.ovh"]:[source]{
            do{
                if provider=="Lyrics.ovh"{return try await lyricsOVH(query)}
                return try await lrclib(query)
            }catch{
                try Task.checkCancellation()
                failures.append(provider+": "+error.localizedDescription)
            }
        }
        throw MetadataLookupError.sourcesFailed(failures.joined(separator:"\n"))
    }

    // Player-only lookup: timed first, no permissive matches or second-provider query.
    @MainActor private static var playerLyricsRetryAt = Date.distantPast
    @MainActor static func automaticPlayerLyrics(_ query: Query, allowPlain: Bool) async throws -> PlayerLyricsDownload? {
        let title = clean(query.title), artist = clean(query.artist), album = clean(query.album)
        guard !title.isEmpty, query.knownArtist, artist != "Unknown artist",
              query.duration.isFinite, (1...3_600).contains(query.duration) else { throw MetadataLookupError.noMatch }
        let search = [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist)]
        var signature = search + [URLQueryItem(name: "duration", value: String(Int(query.duration.rounded())))]
        if !album.isEmpty { signature.append(.init(name: "album_name", value: album)) }

        func fetch(_ path: String, _ params: [URLQueryItem]) async throws -> Data {
            guard Date() >= playerLyricsRetryAt else { throw MetadataLookupError.http(429) }
            let endpoint = try url("https://lrclib.net/api/\(path)", params)
            var request = URLRequest(url: endpoint, timeoutInterval: 8)
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "iOS"
            request.setValue("MagicTiles/\(version) (https://github.com/byterbrodlol-creator/Magic-Tiles-iOS)", forHTTPHeaderField: "User-Agent")
            let (bytes, response) = try await URLSession.shared.data(for: request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse, http.url?.scheme == "https",
                  http.url?.host?.lowercased() == "lrclib.net" else { throw MetadataLookupError.invalidResponse }
            if http.statusCode == 429 || http.statusCode == 503 {
                let retry = Double(http.value(forHTTPHeaderField: "Retry-After") ?? "")
                let delay = retry.map { $0.isFinite && $0 >= 0 ? $0 : 30 } ?? 30
                playerLyricsRetryAt = Date().addingTimeInterval(delay + Double.random(in: 0...delay * 0.1))
            }
            guard http.statusCode == 200 else { throw MetadataLookupError.http(http.statusCode) }
            guard !bytes.isEmpty, bytes.count <= 512 * 1_024 else { throw MetadataLookupError.invalidResponse }
            return bytes
        }
        func verified(_ values: [OfflineSyncedLyrics.Recording]) -> String? {
            OfflineSyncedLyrics.match(values, title: title, artist: artist, album: album, duration: query.duration)
        }
        // When the album is known, prefer LRCLIB's exact recording lookup.
        // Otherwise compare all results rather than accepting an ambiguous version.
        var rows: [OfflineSyncedLyrics.Recording] = []
        if !album.isEmpty {
            do {
                let bytes = try await fetch("get", signature)
                let record = try JSONDecoder().decode(OfflineSyncedLyrics.Recording.self, from: bytes)
                if let lyrics = verified([record]) { return .timed(lyrics) }
                rows.append(record)
            } catch MetadataLookupError.http(404) {
                // A missing exact signature can still have a validated search match.
            }
            try await Task.sleep(nanoseconds: 300_000_000)
        }
        let bytes = try await fetch("search", search)
        rows += try JSONDecoder().decode([OfflineSyncedLyrics.Recording].self, from: bytes)
        if let lyrics = verified(rows) { return .timed(lyrics) }
        if allowPlain, let lyrics = OfflineSyncedLyrics.matchPlain(rows, title: title, artist: artist, album: album, duration: query.duration) {
            return .plain(lyrics)
        }
        return nil
    }

    private struct ArtworkCandidate{
        let title:String,artist:String,album:String
        let duration:Double?
        let image:String
    }
    private static func artwork(_ candidates:[ArtworkCandidate],query:Query,source:String)async throws->CoverMatch{
        let matches=candidates.filter{sameTrack($0.title,$0.artist,$0.duration,query,tolerance:45)}
        guard !matches.isEmpty else{throw MetadataLookupError.noMatch}
        if !query.knownArtist,Set(matches.map{canonical($0.artist)}).count>1{throw MetadataLookupError.noMatch}
        func rank(_ item:ArtworkCandidate)->Double{
            let distance=abs((validDuration(item.duration) ?? (query.duration+60))-query.duration)
            let album=(!query.album.isEmpty && namesMatch(item.album,query.album)) ? 4.0:0
            return distance-album
        }
        for item in matches.sorted(by:{rank($0)<rank($1)}).prefix(3){
            guard let endpoint=URL(string:item.image),endpoint.scheme=="https" else{continue}
            do{
                let bytes=try await data(endpoint,limit:8_000_000)
                if let jpeg=CoverCache.jpeg(bytes){
                    let difference=validDuration(item.duration).map{abs($0-query.duration)} ?? 100
                    let note=difference>5 ? " · check version":""
                    return CoverMatch(data:jpeg,description:item.artist+" · "+item.album+" ("+source+")"+note)
                }
            }catch{try Task.checkCancellation()}
        }
        throw MetadataLookupError.noCover
    }
    private static func itunes(_ query:Query)async throws->CoverMatch{
        let terms=clean(query.title+" "+artistAlias(query.artist))
        let local=Locale.current.regionCode?.lowercased() ?? "us"
        let russian=query.artist.range(of:#"\p{Cyrillic}"#,options:.regularExpression) != nil
        var attempted=Set<String>()
        var last:Error=MetadataLookupError.noMatch
        for country in (russian ? ["ru",local,"us"]:[local,"us"]) where attempted.insert(country).inserted{
            let params=[URLQueryItem(name:"term",value:terms),URLQueryItem(name:"country",value:country),URLQueryItem(name:"media",value:"music"),URLQueryItem(name:"entity",value:"song"),URLQueryItem(name:"limit",value:"25")]
            do{
                let bytes=try await data(url("https://itunes.apple.com/search",params))
                let result=try JSONDecoder().decode(StoreResults.self,from:bytes)
                let items=result.results.compactMap{item->ArtworkCandidate? in
                    guard let image=item.artworkUrl100 else{return nil}
                    return ArtworkCandidate(title:item.trackName ?? "",artist:item.artistName ?? "",album:item.collectionName ?? "",duration:item.trackTimeMillis.map{Double($0)/1000},image:image.replacingOccurrences(of:"http://",with:"https://"))
                }
                return try await artwork(items,query:query,source:"iTunes")
            }catch{try Task.checkCancellation();last=error;if error is URLError{break}}
        }
        throw last
    }
    private static func deezer(_ query:Query)async throws->CoverMatch{
        let terms=clean(query.title+" "+artistAlias(query.artist))
        let params=[URLQueryItem(name:"q",value:terms),URLQueryItem(name:"limit",value:"30")]
        let bytes=try await data(url("https://api.deezer.com/search/track",params))
        let result=try JSONDecoder().decode(DeezerResults.self,from:bytes)
        guard let tracks=result.data else{throw MetadataLookupError.invalidResponse}
        let items=tracks.compactMap{item->ArtworkCandidate? in
            guard let album=item.album,let image=album.cover_big ?? album.cover_medium ?? album.cover else{return nil}
            return ArtworkCandidate(title:item.title ?? "",artist:item.artist?.name ?? "",album:album.title ?? "",duration:item.duration.map{Double($0)},image:image)
        }
        return try await artwork(items,query:query,source:"Deezer")
    }
    static func cover(_ query:Query,source:String="Auto")async throws->CoverMatch{
        guard !clean(query.title).isEmpty else{throw MetadataLookupError.missingTitle}
        var failures:[String]=[]
        for provider in source=="Auto" ? ["iTunes","Deezer","MusicBrainz"]:[source]{
            do{
                switch provider{
                case "iTunes":return try await itunes(query)
                case "Deezer":return try await deezer(query)
                default:return try await musicbrainz(query)
                }
            }catch{
                try Task.checkCancellation()
                failures.append(provider+": "+error.localizedDescription)
            }
        }
        throw MetadataLookupError.sourcesFailed(failures.joined(separator:"\n"))
    }
    private static func musicbrainz(_ query:Query)async throws->CoverMatch{
        guard !clean(query.title).isEmpty else{throw MetadataLookupError.missingTitle}
        func escaped(_ value:String)->String {
            value.replacingOccurrences(of:"\\",with:"\\\\").replacingOccurrences(of:"\"",with:"\\\"")
        }
        var search="recording:\""+escaped(clean(query.title))+"\""
        if query.knownArtist{search+=" AND artist:\""+escaped(artistAlias(clean(query.artist)))+"\""}
        let params=[URLQueryItem(name:"query",value:search),URLQueryItem(name:"fmt",value:"json"),URLQueryItem(name:"limit",value:"20")]
        let bytes=try await data(url("https://musicbrainz.org/ws/2/recording/",params))
        let items=try JSONDecoder().decode(MBResults.self,from:bytes).recordings
        let matches=items.filter{item in
            sameTrack(item.title,item.artist,item.length.map{Double($0)/1000},query,tolerance:45)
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
                        return CoverMatch(data:jpeg,description:item.artist+" · "+release.title+" (MusicBrainz / Cover Art Archive)")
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
        let usedVocals:Bool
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
    private static func phraseLines(_ segments:[SFTranscriptionSegment],offset:Double,end:Double,minConfidence:Float)->[TimedLyricLine] {
        var lines:[TimedLyricLine]=[]
        var words:[String]=[],cues:[TimedLyricWord]=[],start=offset,last=offset
        func flush(){
            if !words.isEmpty{lines.append(TimedLyricLine(time:start,text:words.joined(separator:" "),words:cues));words=[];cues=[]}
        }
        for seg in segments{
            guard seg.timestamp.isFinite,seg.duration.isFinite,seg.confidence>=minConfidence,!seg.substring.isEmpty else{continue}
            let time=min(end,max(offset,offset+seg.timestamp))
            if !words.isEmpty && (time-last>1.3 || time-start>4.0 || words.count>=8){
                flush()
                if time-last>1.3{lines.append(TimedLyricLine(time:min(time,last+0.25),text:""))}
            }
            if words.isEmpty{start=time}
            words.append(seg.substring)
            cues.append(TimedLyricWord(time:time,text:seg.substring))
            last=min(end,max(time,time+seg.duration))
        }
        flush()
        if !lines.isEmpty{lines.append(TimedLyricLine(time:min(end,last+0.35),text:""))}
        return lines
    }
    @MainActor private static func recognize(_ recognizer:SFSpeechRecognizer,chunk:AudioChunk,minConfidence:Float)async throws->[TimedLyricLine]{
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
                        waiter.finish(.success(phraseLines(result.bestTranscription.segments,offset:chunk.offset,end:chunk.offset+chunk.duration,minConfidence:minConfidence)))
                    }else if let error=error{waiter.finish(.failure(error))}
                }
                waiter.attach(task)
                DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+90){[weak waiter] in waiter?.finish(.failure(MetadataLookupError.timeout))}
            }
        },onCancel:{waiter.finish(.failure(CancellationError()))})
    }
    @MainActor static func transcribe(_ url:URL,language:String,generate:Bool=false,separationStatus:((String)->Void)?=nil,progress:(Int,Int)->Void)async throws->Output{
        let auth=await withCheckedContinuation{(c:CheckedContinuation<SFSpeechRecognizerAuthorizationStatus,Never>) in
            SFSpeechRecognizer.requestAuthorization{c.resume(returning:$0)}
        }
        try Task.checkCancellation()
        guard auth == .authorized else{throw MetadataLookupError.permission}
        let locale=language=="Device" ? Locale.current:Locale(identifier:language)
        guard let recognizer=SFSpeechRecognizer(locale:locale),recognizer.supportsOnDeviceRecognition,recognizer.isAvailable else{throw MetadataLookupError.unavailable}
        var source=url
        var vocals=false
        var extracted:URL?
        defer{if let extracted{try? FileManager.default.removeItem(at:extracted)}}
        #if canImport(CPhonon)
        if #available(iOS 17.0,macOS 14.0,*),
           ProcessInfo.processInfo.physicalMemory>=3_000_000_000,
           let model=Bundle.main.url(forResource:"PhononDemucs",withExtension:"mlmodelc") {
            separationStatus?("Phonon · extracting vocals locally…")
            let token=PhononCancellation()
            do {
                let worker=Task.detached(priority:.utility){
                    try PhononVocal.extract(url,model:model,token:token){_ in}
                }
                let vocal=try await withTaskCancellationHandler(operation:{try await worker.value},onCancel:{token.cancel();worker.cancel()})
                extracted=vocal
                try Task.checkCancellation()
                source=vocal;vocals=true
            }catch is CancellationError{throw CancellationError()}
            catch PhononVocal.Failure.silence{throw MetadataLookupError.noSpeech}
            catch{separationStatus?("Vocal separation unavailable · using original audio")}
        }else{separationStatus?("Vocal separation unavailable · using original audio")}
        #endif
        let recognitionSource=source
        let seconds=try await Task.detached(priority:.utility){try duration(recognitionSource)}.value
        guard seconds.isFinite,seconds>0 else{throw MetadataLookupError.missingAudio}
        guard seconds<=1800 else{throw MetadataLookupError.tooLong}
        let total=Int(ceil(seconds/40)),step=40.0
        var all:[TimedLyricLine]=[],recognized=0
        for index in 0..<total{
            try Task.checkCancellation()
            progress(index+1,total)
            let offset=Double(index)*step
            let part=try await Task.detached(priority:.utility){try chunk(recognitionSource,offset:offset,length:min(step,seconds-offset))}.value
            do{
                defer{try? FileManager.default.removeItem(at:part.url)}
                try Task.checkCancellation()
                let result=try await recognize(recognizer,chunk:part,minConfidence:generate ? 0.45:0.10)
                if result.contains(where:{!$0.text.isEmpty}){recognized+=1;all.append(contentsOf:result)}
                else{all.append(TimedLyricLine(time:offset,text:""))}
            }catch is CancellationError{throw CancellationError()}
            catch{all.append(TimedLyricLine(time:offset,text:""))}
        }
        try Task.checkCancellation()
        guard recognized>0 else{throw MetadataLookupError.noSpeech}
        let lrc=all.sorted{$0.time<$1.time}.map{TimedLyrics.stamp($0.time)+" "+LyricWords.enhancedText($0)}.joined(separator:"\n")
        return Output(lrc:String(lrc.prefix(12000)),recognized:recognized,total:total,usedVocals:vocals)
    }
}
