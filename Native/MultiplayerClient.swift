import Foundation
import SwiftUI
import WebKit
import QuartzCore

struct MPStats: Codable, Equatable {
    var score = 0, combo = 0, perfect = 0, great = 0, cool = 0, miss = 0
    var progress = 0.0
    var state = "playing"
    var continues = 0
    var xpSeconds:Int? = nil
    func accuracy(_ count: Int) -> Double {
        Double(3*perfect+2*great+cool)/Double(max(1,3*max(count,perfect+great+cool+miss)))
    }
}
struct MPMember: Codable, Identifiable {
    let id: String
    let name: String
    let avatar: String
    let avatarJpeg: String?
    let maxChartFormat: Int?
    let ready: Bool
    let loaded: Bool
    let online: Bool
    var ping: Int
    let download: Double
    let rank: Int
    var stats: MPStats
}
struct MPRoom: Codable {
    let code: String
    let host: String
    let phase: String
    let round: Int
    let start: Double
    let relayAvailable:Bool?
    let song: MPSong?
    var members: [MPMember]
}
private struct MPSession: Codable {
    let code: String
    let id: String
    let token: String
    let v: Int
}
struct MPManualBundle: Codable {
    let chart: String
    let cover: String?
}
private struct MPServerError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

@MainActor final class MultiplayerClient: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let avatars = ["music.note","star.fill","bolt.fill","moon.fill","heart.fill","flame.fill"]
    @Published private(set) var room: MPRoom?
    @Published private(set) var connected = false
    @Published private(set) var status = ""
    @Published private(set) var busy = false
    @Published private(set) var transfer: Transfer?
    @Published private(set) var verified = false
    @Published private(set) var reusedAudio = false
    @Published private(set) var exportURL: URL?
    @Published private(set) var canSave = false
    @Published private(set) var rtt: Int? = nil

    struct Transfer {
        let fraction: Double
        let size: Int
        let bytesPerSecond: Double
        let remaining: Double?
    }

    private var files = MPFiles()
    private var transport=MPTransferState()
    private var relayRetries=0
    private var relayEvents:Task<Void,Never>?
    private var relayRequests:[String:String]=[:]
    private var rtcGeneration=UUID()
    private var needsRoomResume=false
    private struct Publication {let item:MPMaterial;let files:MPFiles}
    private var pendingPublication:Publication?
    private var publicationTimeout:Task<Void,Never>?
    private var preparationToken:PhononCancellation?
    private var session: MPSession?
    private var socket: URLSessionWebSocketTask?
    private var loop: Task<Void,Never>?
    private var pings: Task<Void,Never>?
    private var preparation: Task<Void,Never>?
    private var rtcEvents: Task<Void,Never>?
    private var transferTimeout: Task<Void,Never>?
    private var statsLoop: Task<Void,Never>?
    private var sendTail: Task<Void,Never>?
    private var outbound: [MPStats] = []
    private var sequence = 0
    private var clockSamples: [(offset:Double,rtt:Double)] = []
    private var matchStart = MatchStartGate()
    private var lastPong = 0.0
    private var latestStats: MPStats?
    private var selection: String?
    private var material: MPMaterial?
    var currentCoverURL:URL? {material?.song.id == room?.song?.id ? material?.cover:nil}
    var currentSongVerified:Bool {pendingPublication==nil && verified && material?.song.id == room?.song?.id && room?.song != nil}
    private var receiving = false
    private var transferBytes = 0
    private var initialTransferBytes: Int?
    private var transferStart = 0.0
    private var lastProgress = 0.0
    private var windowEnd = 0
    private var rtcReady = false
    private var pendingRTC: [(String,String,String)] = []
    private var ice: [[String:Any]] = [["urls":["stun:stun.cloudflare.com:3478"]]]
    private var iceReady = false
    private var iceReceivedAt = 0.0
    private var pendingOffers: [(String,String,String)] = []
    private var webView: WKWebView?
    weak var game: Game?
    weak var matchGame: Game?
    weak var accounts: AccountStore?
    var id: String { session?.id ?? "" }
    var host: Bool { room?.host == session?.id && session != nil }
    var active: Bool { session != nil }
    static var defaultServer: String {
        Bundle.main.object(forInfoDictionaryKey:"MultiplayerServer") as? String ?? ""
    }

    func enter(server value: String, code: String?, invitation:String?=nil) {
        guard !busy,!active else { return }
        guard let url=URL(string:value.trimmingCharacters(in:.whitespacesAndNewlines)), url.scheme=="https",
              url.host != nil, url.user==nil, url.password==nil, url.query==nil, url.fragment==nil else {
            status="Enter the HTTPS address of the multiplayer server."; return
        }
        guard let accounts,accounts.signedIn else {status="Sign in to enter multiplayer.";return}
        guard code.map({$0.utf8.count==6 && $0.utf8.allSatisfy{(48...57).contains($0)}}) ?? true else {
            status="Enter a six-digit room code.";return
        }
        busy=true;status="Connecting…"
        Task {
            defer { busy=false }
            do {
                var endpoint=url.appendingPathComponent("v2/rooms")
                if let code { endpoint=endpoint.appendingPathComponent(code).appendingPathComponent("join") }
                var request=URLRequest(url:endpoint,timeoutInterval:15)
                request.httpMethod="POST"
                request.setValue("application/json",forHTTPHeaderField:"Content-Type")
                request.setValue("Bearer "+(try await accounts.token(for:url)),forHTTPHeaderField:"Authorization")
                var entry:[String:Any]=["v":1,"chartFormat":ChartEngine.previewEnabled ? 4:1,"relay":1]
                if let invitation{entry["invitation"]=invitation}
                request.httpBody=try JSONSerialization.data(withJSONObject:entry)
                let (data,response)=try await accounts.roomData(request)
                guard (response as? HTTPURLResponse)?.statusCode==200 else {
                    let failure=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any]
                    throw MPServerError(message:failure?["error"] as? String ?? "Could not enter the room.")
                }
                let session=try JSONDecoder().decode(MPSession.self,from:data)
                guard session.v==1 else { throw MPServerError(message:"Update the game to connect.") }
                self.session=session;sequence=0;matchStart=MatchStartGate();clockSamples=[]
                iceReady=false;iceReceivedAt=0;pendingOffers=[]
                makeRTC()
                loop=Task { await connectionLoop(session,url:url) }
            } catch { status=error.localizedDescription }
        }
    }

    private func connectionLoop(_ session: MPSession, url: URL) async {
        var components=URLComponents(url:url.appendingPathComponent("v2/rooms")
            .appendingPathComponent(session.code).appendingPathComponent("connect"),resolvingAgainstBaseURL:false)!
        components.scheme="wss"
        let endpoint=components.url!
        let deadline: Double=45
        var lostAt=CACurrentMediaTime(), delay=0.6
        while !Task.isCancelled, self.session?.id==session.id {
            var request=URLRequest(url:endpoint,timeoutInterval:20)
            request.setValue("Bearer "+session.token,forHTTPHeaderField:"Authorization")
            guard let accounts else {teardown("Sign in to reconnect.");return}
            do {request.setValue("Bearer "+(try await accounts.token(for:url)),forHTTPHeaderField:"X-Account-Authorization")}
            catch {
                if !accounts.signedIn || CACurrentMediaTime()-lostAt>deadline {
                    teardown(error.localizedDescription);return
                }
                try? await Task.sleep(nanoseconds:1_000_000_000);continue
            }
            let ws=accounts.roomSocket(request)
            socket=ws;ws.resume()
            do {
                while !Task.isCancelled {
                    let message=try await ws.receive()
                    guard self.session?.id==session.id, socket===ws else { return }
                    if !connected {
                        connected=true;needsRoomResume=true;status="";clockSamples=[];delay=0.6;lastPong=CACurrentMediaTime()
                        if !iceReady { send("turn") }
                        beginPings()
                        // Resume transfer only after the authoritative room snapshot.
                    }
                    if case .string(let value)=message, let data=value.data(using:.utf8) { await process(data) }
                }
            } catch {
                if connected { lostAt=CACurrentMediaTime() }
                connected=false;pings?.cancel();transport.resetDial();transferTimeout?.cancel();sendTail?.cancel();sendTail=nil
                if Task.isCancelled || self.session?.id != session.id { return }
                if ws.closeCode.rawValue==4003 || CACurrentMediaTime()-lostAt>deadline {
                    teardown(ws.closeReason.flatMap{String(data:$0,encoding:.utf8)} ?? "Connection expired. Join the room again.")
                    return
                }
                status="Connection lost. Reconnecting…"
                ws.cancel(with:.goingAway,reason:nil)
                try? await Task.sleep(nanoseconds:UInt64(delay*1e9))
                delay=min(6,delay*1.6)
            }
        }
    }

    private func beginPings() {
        pings?.cancel()
        pings=Task {
            for index in 0..<Int.max {
                if Task.isCancelled { return }
                let now=CACurrentMediaTime()
                if now-lastPong>12 {
                    socket?.cancel(with:.goingAway,reason:nil)
                    return
                }
                send("ping",["sent":now*1000,"rtt":rtt ?? 0])
                try? await Task.sleep(nanoseconds:index<4 ? 350_000_000:3_000_000_000)
            }
        }
    }
    private func send(_ type: String,_ fields: [String:Any] = [:]) {
        guard let socket, connected else { return }
        sequence+=1
        var object=fields
        object["type"]=type;object["v"]=1;object["seq"]=sequence
        guard let data=try? JSONSerialization.data(withJSONObject:object),
              let value=String(data:data,encoding:.utf8) else { return }
        let previous=sendTail
        sendTail=Task {
            await previous?.value
            guard self.socket===socket,!Task.isCancelled else { return }
            if type=="relayChunk"{do{try await Task.sleep(nanoseconds:50_000_000)}catch{return}}
            guard self.socket===socket,!Task.isCancelled else{return}
            do{try await socket.send(.string(value))}catch{socket.cancel(with:.goingAway,reason:nil)}
        }
    }
    private func process(_ data: Data) async {
        guard let x=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any], x["v"] as? Int==1,
              let type=x["type"] as? String else { return }
        switch type {
        case "room":
            guard let next=try? JSONDecoder().decode(MPRoom.self,from:data) else { return }
            let resumed=needsRoomResume;needsRoomResume=false
            let wasResults=room?.phase=="results"
            room=next
            if next.phase=="results",!wasResults {
                Task{try? await Task.sleep(nanoseconds:1_500_000_000);await accounts?.sync()}
            }
            if host,let pending=pendingPublication,next.song?.id==pending.item.song.id {
                let old=files;files=pending.files;material=pending.item;selection=pending.item.song.id
                pendingPublication=nil;publicationTimeout?.cancel();busy=false;verified=true;exportURL=nil
                invalidateRTC();status="Song and map verified."
                Task{await old.reset()}
            }else if host,resumed,next.phase=="lobby",let pending=pendingPublication {
                submitPublication(pending)
            }
            if !host,next.song?.id != selection {
                await changeSong(next.song)
            }else if host,next.song==nil,material != nil,pendingPublication==nil,!busy {
                await changeSong(nil)
            }
            if verified,next.phase=="lobby",next.members.first(where:{$0.id==id})?.loaded==false,
               let song=material?.song,song.id==next.song?.id {announceLoaded(song)}
            if resumed && receiving,let song=next.song,song.id==selection {
                if transport.relay{send("relayCancel",["song":song.id]);requestNext(song);armTimeout()}
                else{transport.resetDial();if currentICE{dial()}else{send("turn")};armTimeout()}
            }
            if next.phase=="match" {
                startIfPossible()
                flushStats()
            } else if next.phase=="results" {
                statsLoop?.cancel()
                if matchGame?.multiplayerMode != nil { matchGame?.exitMultiplayer() }
                outbound=[];latestStats=nil
            }
        case "pingState":
            guard let id=x["id"] as? String,let ping=x["ping"] as? Int,
                  let i=room?.members.firstIndex(where:{$0.id==id}) else{return}
            if room?.members[i].ping != ping{room?.members[i].ping=ping}
        case "stats":
            struct Update: Codable { let id: String; let round: Int; let stats: MPStats }
            guard let update=try? JSONDecoder().decode(Update.self,from:data), room?.round==update.round,
                  let index=room?.members.firstIndex(where:{$0.id==update.id}) else { return }
            if room?.members[index].stats != update.stats{room?.members[index].stats=update.stats}
            if update.id==id { flushStats() }
        case "pong":
            guard let sent=x["sent"] as? Double, let time=x["server"] as? Double else { return }
            let now=CACurrentMediaTime()*1000, elapsed=now-sent
            guard (0...60_000).contains(elapsed) else { return }
            lastPong=CACurrentMediaTime();if rtt != Int(elapsed){rtt=Int(elapsed)}
            clockSamples.append((time-(now+sent)/2,elapsed))
            if clockSamples.count>12 { clockSamples.removeFirst() }
            startIfPossible()
        case "signal":
            guard let peer=x["from"] as? String, let manifest=x["song"] as? String, manifest==selection,
                  let signal=x["data"] as? [String:String], let kind=signal["kind"], let value=signal["value"] else { return }
            if !host && transport.relay{return}
            if host && !currentICE {
                if pendingOffers.count<128 { pendingOffers.append((peer,kind,value)) }
                if pendingOffers.count==1 { send("turn") }
                return
            }
            acceptSignal(peer,kind,value)
        case "turn":
            if let offered=x["ice"] as? [[String:Any]], !offered.isEmpty { ice=offered }
            iceReady=true;iceReceivedAt=CACurrentMediaTime()
            let pending=pendingOffers;pendingOffers=[]
            for (peer,kind,value) in pending { acceptSignal(peer,kind,value) }
            if receiving && !transport.relay { dial() }
        case "relayRequest":
            guard host,let song=room?.song,song.id==selection,let manifest=x["song"] as? String,manifest==song.id,
                  let peer=x["from"] as? String,let request=x["request"] as? String,UUID(uuidString:request) != nil,
                  let kind=x["kind"] as? Int,let first=x["first"] as? Int,let count=x["count"] as? Int else{return}
            serveRelay(peer:peer,request:request,window:.init(kind:kind,first:first,count:count),song:song)
        case "relayChunk":
            guard !host,receiving,let song=room?.song,song.id==selection,x["song"] as? String==song.id,
                  let request=x["request"] as? String,transport.accepts(request),let packet=x["packet"] as? String else{return}
            await receive(packet,song:song)
        case "error":
            status=x["message"] as? String ?? "Room request failed."
            if let pending=pendingPublication{pendingPublication=nil;publicationTimeout?.cancel();busy=false;Task{await pending.files.reset()}}
        case "closed": teardown(x["message"] as? String ?? "Room closed.")
        default: break
        }
    }

    private var currentICE: Bool { iceReady && CACurrentMediaTime()-iceReceivedAt<480 }
    private func acceptSignal(_ peer:String,_ kind:String,_ value:String) {
        if host && kind=="offer" { queueRTC(peer,"reset","") }
        queueRTC(peer,kind,value)
    }

    private func makeRTC() {
        guard webView==nil else { return }
        let controller=WKUserContentController()
        controller.add(self,name:"multiplayer")
        let config=WKWebViewConfiguration()
        config.userContentController=controller
        config.websiteDataStore = .nonPersistent()
        let view=WKWebView(frame:CGRect(x:0,y:0,width:1,height:1),configuration:config)
        view.navigationDelegate=self
        webView=view;rtcReady=false
        if let page=Bundle.main.url(forResource:"MultiplayerRTC",withExtension:"html") {
            view.loadFileURL(page,allowingReadAccessTo:page)
        }
    }
    func bridgeView() -> UIView { webView ?? UIView() }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        rtcReady=true
        let pending=pendingRTC;pendingRTC=[]
        for (peer,kind,value) in pending { queueRTC(peer,kind,value) }
        if receiving { dial() }
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        rtcReady=false;transport.resetDial()
        webView.reload()
    }
    private func invalidateRTC(){
        rtcGeneration=UUID();pendingRTC=[];rtcEvents?.cancel();rtcEvents=nil
        relayRequests=[:];relayEvents?.cancel();relayEvents=nil
        queueRTC("","closeAll","")
    }
    private func queueRTC(_ peer: String,_ kind: String,_ value: String) {
        if !rtcReady {
            if pendingRTC.count<128 { pendingRTC.append((peer,kind,value)) }
            return
        }
        let previous=rtcEvents,generation=rtcGeneration
        rtcEvents=Task {
            await previous?.value
            guard !Task.isCancelled,self.rtcGeneration==generation else { return }
            _ = await rtc(peer,kind,value)
        }
    }
    private func rtc(_ peer: String,_ kind: String,_ value: String) async -> Bool {
        guard rtcReady, let webView else { return false }
        do {
            let result=try await webView.callAsyncJavaScript(
                "return await rtc(peer, kind, value, ice)",arguments:["peer":peer,"kind":kind,"value":value,"ice":ice],
                in:nil,contentWorld:.page)
            return result as? Bool ?? false
        } catch {
            if active { status="Direct transfer failed. Retry or import the files." }
            return false
        }
    }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard controller === webView?.configuration.userContentController,message.frameInfo.isMainFrame, let data=message.body as? [String:String],
              let peer=data["peer"], let kind=data["kind"], let value=data["value"], let selection else { return }
        switch kind {
        case "offer","answer","ice": if !host && transport.relay{return};send("signal",["to":peer,"song":selection,"data":["kind":kind,"value":value]])
        case "open":
            if receiving,!transport.relay,peer==room?.host,let song=room?.song { requestNext(song) }
        case "closed":
            if receiving && !transport.relay && peer==room?.host { fallbackRelay() }
        case "binary","control":
            let previous=rtcEvents,generation=rtcGeneration,store=files
            rtcEvents=Task {
                await previous?.value
                guard !Task.isCancelled,self.rtcGeneration==generation,self.selection==selection,
                      let song=room?.song,song.id==selection else { return }
                if kind=="control", host, room?.members.contains(where:{$0.id==peer && $0.online}) == true,
                   let request=try? JSONDecoder().decode(MPFiles.Request.self,from:Data(value.utf8)),
                   let packets=try? await store.packets(request,song:song) {
                    for packet in packets {
                        guard self.selection==selection,self.rtcGeneration==generation, await rtc(peer,"binary",packet.base64EncodedString()) else { break }
                    }
                } else if kind=="binary", receiving && !transport.relay && peer==room?.host {
                    await receive(value,song:song)
                }
            }
        default: break
        }
    }

    func publish(_ track: SavedTrack, difficulty: Difficulty, engine: ChartEngine, mode: MPMode) {
        guard host, connected, room?.phase=="lobby", !busy, let game,!game.loading,let audio=game.audioURL(for:track.id) else { return }
        if engine == .phonon, room?.members.contains(where:{($0.maxChartFormat ?? 1)<2}) == true{
            status="Every player needs a Phonon-compatible build.";return
        }
        let players=room?.members.map(\.id) ?? []
        if mode == .ensemble && (engine != .phonon || players.count<2 || room?.members.contains(where:{($0.maxChartFormat ?? 1)<4})==true) {
            status="Ensemble requires Phonon 3 and version 0.42.5 or newer on every device.";return
        }
        let map=mode == .ensemble ? nil:game.multiplayerMap(for:track,difficulty:difficulty,engine:engine)
        if let old=pendingPublication{pendingPublication=nil;publicationTimeout?.cancel();Task{await old.files.reset()}}
        busy=true;status="Preparing shared song…"
        let staged=MPFiles(),token=session?.token,analysisToken=PhononCancellation()
        preparationToken=analysisToken
        preparation=Task {
            defer{if self.session?.token==token && self.pendingPublication==nil{busy=false}}
            do{
                let item=try await staged.host(track:track,audio:audio,artwork:Game.displayCoverURL(track),
                                              difficulty:difficulty,engine:engine,mode:mode,selectedNotes:map,players:players,token:analysisToken)
                guard self.session?.token==token,active,connected,host,room?.phase=="lobby",!Task.isCancelled else{await staged.reset();return}
                if mode == .ensemble && Set(room?.members.map(\.id) ?? []) != Set(players){status="Players changed. Prepare Ensemble again.";await staged.reset();return}
                let pending=Publication(item:item,files:staged);pendingPublication=pending;submitPublication(pending)
            }catch{await staged.reset();if self.session?.token==token{status=error.localizedDescription}}
        }
    }
    private func submitPublication(_ pending:Publication){
        guard let payload=try? JSONSerialization.jsonObject(with:JSONEncoder().encode(pending.item.song)) as? [String:Any] else{return}
        send("song",["song":payload]);publicationTimeout?.cancel()
        let songID=pending.item.song.id
        publicationTimeout=Task{
            do{try await Task.sleep(nanoseconds:15_000_000_000)}catch{return}
            guard self.pendingPublication?.item.song.id==songID else{return}
            send("sync");busy=false;status="Song publication not confirmed. Retry selecting the song."
        }
    }
    private func serveRelay(peer:String,request:String,window:MPFiles.Request,song:MPSong){
        relayRequests[peer]=request
        let previous=relayEvents,store=files,token=session?.token
        relayEvents=Task{
            await previous?.value
            guard !Task.isCancelled,self.session?.token==token,self.selection==song.id,self.relayRequests[peer]==request,
                  let packets=try? await store.packets(window,song:song) else{return}
            for packet in packets{
                guard !Task.isCancelled,self.session?.token==token,self.selection==song.id,self.relayRequests[peer]==request,self.connected else{return}
                send("relayChunk",["to":peer,"song":song.id,"request":request,"packet":packet.base64EncodedString()])
                await sendTail?.value
            }
        }
    }

    private func changeSong(_ song: MPSong?) async {
        stopTransfer();selection=song?.id;verified=false;material=nil;canSave=false;reusedAudio=false;transferBytes=0
        invalidateRTC()
        let old=files,store=MPFiles();files=store;busy=false;Task{await old.reset()}
        guard let song,song.valid,let game else{return}
        busy=true
        defer{if self.files===store{busy=false}}
        await store.begin(song);await store.useCached(song)
        let matches=game.library.filter{$0.fingerprint==song.audio.sha}.compactMap{game.audioURL(for:$0.id)}
        let reused=await store.useLocal(matches,song:song)
        guard self.files===store,selection==song.id else{return}
        reusedAudio=reused;transferBytes=await store.bytes(song)
        if await store.next(song)==nil{await verify(song)}else{status="Verify the shared song before readying up."}
    }
    func download() {
        guard !host,connected,!busy,!receiving,!currentSongVerified,let song=room?.song,song.valid,selection==song.id else{return}
        receiving=true;transport.begin();relayRetries=0;initialTransferBytes=nil;transferStart=CACurrentMediaTime();lastProgress=0
        status="Establishing a direct transfer…"
        let total=song.audio.size+song.map.size+(song.cover?.size ?? 0)
        transfer=Transfer(fraction:Double(transferBytes)/Double(total),size:total,bytesPerSecond:0,remaining:nil)
        if currentICE {dial()}else{send("turn")}
        armTimeout()
    }
    private func dial() {
        guard receiving,connected,rtcReady,currentICE,let peer=room?.host,transport.startDial() else{return}
        queueRTC(peer,"reset","");queueRTC(peer,"dial","")
    }
    private func fallbackRelay(){
        guard receiving,!transport.relay,let song=room?.song,song.id==selection else{return}
        guard room?.relayAvailable==true else{stopTransfer();status="Direct transfer unavailable. Retry or import manually.";return}
        transport.useRelay();relayRetries=0
        if let peer=room?.host{queueRTC(peer,"reset","")}
        status="Direct route unavailable. Using room relay…"
        if connected{send("relayCancel",["song":song.id]);requestNext(song)}
        armTimeout()
    }
    private func armTimeout() {
        transferTimeout?.cancel()
        let attempt=transport.attempt
        transferTimeout=Task {
            do{try await Task.sleep(nanoseconds:transport.relay ? 25_000_000_000:10_000_000_000)}catch{return}
            guard !Task.isCancelled,receiving,transport.attempt==attempt else{return}
            if !transport.relay{fallbackRelay();return}
            if connected,relayRetries<2,let song=room?.song,song.id==selection{
                relayRetries+=1;send("relayCancel",["song":song.id]);requestNext(song);armTimeout();return
            }
            stopTransfer();status="Transfer interrupted. Retry to resume the verified blocks."
        }
    }
    private func requestNext(_ song:MPSong){
        let store=files,attempt=transport.attempt
        let previous=transport.relay ? nil:rtcEvents
        let work=Task{
            await previous?.value
            guard receiving,selection==song.id,transport.attempt==attempt,self.files===store else{return}
            if let req=await store.next(song){
                guard receiving,selection==song.id,transport.attempt==attempt,self.files===store else{return}
                await request(req)
            }else{await verify(song)}
        }
        if !transport.relay{rtcEvents=work}
    }
    private func request(_ req:MPFiles.Request) async {
        guard receiving,connected,let song=room?.song,song.id==selection,let peer=room?.host,(1...8).contains(req.count) else{return}
        windowEnd=req.first+req.count
        if transport.relay{
            let id=transport.nextRequest()
            send("relayRequest",["song":song.id,"request":id,"kind":req.kind,"first":req.first,"count":req.count])
        }else if let data=try? JSONEncoder().encode(req){
            let attempt=transport.attempt
            if !(await rtc(peer,"control",String(decoding:data,as:UTF8.self))),transport.attempt==attempt{fallbackRelay()}
        }
    }
    private func receive(_ value: String,song: MPSong) async {
        let store=files,attempt=transport.attempt
        guard receiving,selection==song.id else{return}
        do {
            guard let receipt=try await store.receive(value,song:song,windowEnd:windowEnd),
                  selection==song.id,receiving,self.files===store,transport.attempt==attempt else { return }
            if receipt.bytes>transferBytes{relayRetries=0;armTimeout()}
            let now=CACurrentMediaTime(), total=song.audio.size+song.map.size+(song.cover?.size ?? 0)
            if initialTransferBytes==nil { initialTransferBytes=receipt.bytes }
            transferBytes=receipt.bytes
            let speed=Double(max(0,receipt.bytes-(initialTransferBytes ?? 0)))/max(0.1,now-transferStart)
            if now-lastProgress>=0.25 || receipt.complete {
                lastProgress=now
                let fraction=Double(receipt.bytes)/Double(total)
                transfer=Transfer(fraction:fraction,size:total,bytesPerSecond:speed,
                                  remaining:speed>1 ? Double(total-receipt.bytes)/speed:nil)
                status=transport.relay ? "Receiving via room relay":"Receiving shared song"
                send("download",["song":song.id,"progress":fraction])
                armTimeout()
            }
            if receipt.complete { await verify(song) }
            else if let next=receipt.next { await request(next) }
        } catch { if self.files===store && transport.attempt==attempt{stopTransfer();status=error.localizedDescription} }
    }
    private func verify(_ song: MPSong) async {
        let store=files,attempt=transport.attempt
        transferTimeout?.cancel()
        do {
            let item=try await store.material(song)
            guard selection==song.id,self.files===store,transport.attempt==attempt else{return}
            material=item;verified=true;receiving=false;transferTimeout?.cancel();transport.stop()
            transfer=nil;status="Song and map verified."
            canSave=game?.library.contains(where:{$0.fingerprint==song.audio.sha}) == false
            announceLoaded(song)
            Task{await store.rememberVerified(song)}
        } catch { if self.files===store && transport.attempt==attempt{stopTransfer();status=error.localizedDescription} }
    }
    private func announceLoaded(_ song: MPSong) {
        var fields: [String:Any]=["song":song.id,"audio":song.audio.sha,"map":song.map.sha]
        if let cover=song.cover { fields["cover"]=cover.sha }
        send("loaded",fields)
    }
    func stopTransfer() {
        receiving=false;transfer=nil;transferTimeout?.cancel();transport.stop()
        if let song=room?.song,!host{send("relayCancel",["song":song.id])}
        if let song=room?.song,!host,!verified { send("download",["song":song.id,"progress":0]) }
        if let peer=room?.host, !host { queueRTC(peer,"reset","") }
    }
    func exportMetadata() {
        guard host, material != nil else { return }
        Task {
            do { exportURL=try await files.exportMetadata() }
            catch { status=error.localizedDescription }
        }
    }
    func importAudio(_ url:URL){
        guard !host,!busy,let song=room?.song,song.valid,song.id==selection else{return}
        stopTransfer();let store=files,attempt=transport.attempt;busy=true
        Task{
            defer{if self.files===store{busy=false}}
            do{
                try await store.manual(url,song:song)
                guard self.files===store,transport.attempt==attempt,selection==song.id else{return}
                reusedAudio=true;transferBytes=await store.bytes(song)
                if await store.next(song)==nil{await verify(song)}else{status="Audio verified. Receive or import the host’s match files."}
            }catch{if self.files===store{status=error.localizedDescription}}
        }
    }
    func importMetadata(_ url:URL){
        guard !host,!busy,let song=room?.song,song.valid,song.id==selection else{return}
        stopTransfer();let store=files,attempt=transport.attempt;busy=true
        Task{
            defer{if self.files===store{busy=false}}
            do{
                try await store.importMetadata(url,song:song)
                guard self.files===store,transport.attempt==attempt,selection==song.id else{return}
                transferBytes=await store.bytes(song)
                if await store.next(song)==nil{await verify(song)}else{status="Match files verified. Import the original audio."}
            }catch{if self.files===store{status=error.localizedDescription}}
        }
    }
    func saveSong() {
        guard let material, let game else { return }
        Task {
            do { try await game.saveMultiplayerSong(material); canSave=false;status="Saved to your library." }
            catch { status=error.localizedDescription }
        }
    }
    func ready(_ value: Bool) {
        guard connected,pendingPublication==nil,let song=room?.song, currentSongVerified,!busy else { return }
        send("ready",["song":song.id,"ready":value])
    }
    func start() { guard host,connected,!busy,pendingPublication==nil,currentSongVerified else{return};send("start") }
    func rematch() { send("rematch") }
    func kick(_ id: String) { send("kick",["id":id]) }
    func leave() {
        send("leave")
        let pending=sendTail
        Task { await pending?.value; teardown("") }
    }
    private func teardown(_ message: String) {
        loop?.cancel();pings?.cancel();preparation?.cancel();statsLoop?.cancel();transferTimeout?.cancel()
        rtcEvents?.cancel();pendingRTC=[];rtcGeneration=UUID();relayEvents?.cancel();relayRequests=[:];transport.stop();publicationTimeout?.cancel();preparationToken?.cancel();preparationToken=nil
        let old=files;files=MPFiles()
        if let pending=pendingPublication{Task{await pending.files.reset()}};pendingPublication=nil;busy=false
        socket?.cancel(with:.goingAway,reason:nil);socket=nil
        if matchGame?.multiplayerMode != nil { matchGame?.exitMultiplayer() }
        webView?.configuration.userContentController.removeScriptMessageHandler(forName:"multiplayer")
        webView?.stopLoading();webView=nil;rtcReady=false;iceReady=false
        ice=[["urls":["stun:stun.cloudflare.com:3478"]]]
        connected=false;session=nil;room=nil;selection=nil;material=nil;transfer=nil
        verified=false;reusedAudio=false;receiving=false;exportURL=nil;canSave=false;status=message
        outbound=[];latestStats=nil;matchStart=MatchStartGate()
        Task { await old.reset() }
    }
    private func startIfPossible() {
        guard connected,let room,room.phase=="match",room.round>matchStart.startedRound,let material,let game=matchGame,
              material.song.id==room.song?.id,let sample=clockSamples.min(by:{$0.rtt<$1.rtt}) else { return }
        let start=(room.start-sample.offset)/1000
        guard matchStart.begin(round:room.round,now:CACurrentMediaTime(),deadline:start+material.song.duration) else { return }
        do {
            try game.startMultiplayer(material,at:start,playerID:id) { [weak self] stats in
                self?.outbound.append(stats)
                self?.latestStats=stats
                self?.flushStats()
            }
            matchStart.succeeded(round:room.round)
            status=""
            flushStats()
            statsLoop?.cancel()
            statsLoop=Task {
                while !Task.isCancelled, room.round==self.room?.round, self.room?.phase=="match" {
                    if game.playing && game.multiplayerMode != nil { latestStats=game.multiplayerStats() }
                    flushStats()
                    try? await Task.sleep(nanoseconds:250_000_000)
                }
            }
        } catch { status="Could not start match. Retrying: "+error.localizedDescription }
    }
    private func flushStats() {
        guard connected,let room,room.phase=="match",room.round==matchStart.startedRound,
              let member=room.members.first(where:{$0.id==id}) else { return }
        while let event=outbound.first,
              member.stats.continues>event.continues ||
              (member.stats.state==event.state && member.stats.continues==event.continues &&
               member.stats.perfect>=event.perfect && member.stats.great>=event.great && member.stats.cool>=event.cool &&
               member.stats.miss>=event.miss && member.stats.progress>=event.progress && member.stats.score>=event.score) {
            outbound.removeFirst()
        }
        guard let state=outbound.first ?? latestStats, state != member.stats,
              let object=try? JSONSerialization.jsonObject(with:JSONEncoder().encode(state)) else { return }
        send("stats",["round":room.round,"stats":object])
    }
}
