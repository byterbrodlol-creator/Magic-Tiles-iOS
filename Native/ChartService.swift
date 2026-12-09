import Foundation

/// Main-thread chart session and bounded prepared-chart cache. Analysis and
/// map generation are stateless worker functions in ChartServiceAnalysis.
final class ChartService {
    struct PreparedSong {
        let analysis:MusicAnalysis
        let maps:[String:[Note]]
        let reports:[ChartReport]
        let keys:[String:String]
    }
    struct Request:Sendable {
        let id:UUID
        let token:PhononCancellation
    }
    private(set) var current:Request?
    var maps:[String:[Note]]=[:]
    var keys:[String:String]=[:]
    private var cache:[String:PreparedSong]=[:]
    private var order:[String]=[]
    private let limit=8

    func begin()->Request {
        current?.token.cancel()
        let request=Request(id:UUID(),token:PhononCancellation())
        current=request
        return request
    }
    func isCurrent(_ request:Request)->Bool {current?.id==request.id}
    func cancel(){current?.token.cancel()}
    func finish(){current?.token.cancel();current=nil}
    deinit{current?.token.cancel()}
    func prepared(_ fingerprint:String)->PreparedSong?{cache[fingerprint]}
    func store(_ song:PreparedSong,for fingerprint:String){
        cache[fingerprint]=song;order.removeAll{$0==fingerprint};order.append(fingerprint)
        if order.count>limit{let old=order.removeFirst();cache.removeValue(forKey:old)}
    }
    func evict(_ fingerprint:String){cache.removeValue(forKey:fingerprint);order.removeAll{$0==fingerprint}}
    func clearCache(){cache.removeAll();order.removeAll()}
}
