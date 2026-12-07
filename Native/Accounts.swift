import Foundation
import Security
import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import UIKit

struct AccountProfile: Codable, Equatable, Identifiable {
    let id: String
    let username: String
    let nickname: String
    let avatar: String
    let avatarJpeg: String?
    let createdMs: Double
    let revision: Int
    var appearance: String? = nil
    var usernameRenameRequired: Bool? = nil
    var displayNameRenameRequired: Bool? = nil
}
struct AccountStats: Codable, Equatable {
    let played: Int, completed: Int, wins: Int
    let accuracy: Double
    let bestCombo: Int, seconds: Int
    var xp:Int? = nil
    var xpToday:Int? = nil
}
struct AccountPublicProfile:Decodable {
    let profile:AccountProfile
    let stats:AccountStats?
}
struct AccountMatch: Codable, Equatable, Identifiable {
    let id: String
    let playedMs: Double
    let mode: String
    let difficulty: String
    let score: Int
    let accuracy: Double
    let place: Int, players: Int
    let won: Bool
}
struct AccountRecord: Codable, Equatable, Identifiable {
    let id: String
    let fingerprint: String
    let difficulty: String
    let engine: String
    let chartKey: String
    let score: Int
    let perfect: Int, great: Int, cool: Int, miss: Int, combo: Int, seconds: Int
    let completed: Bool
    let playedMs: Double
    var xpSeconds:Int? = nil
    var custom:Bool? = nil
    init(_ r:PlayRecord) {
        id=r.id.uuidString.lowercased();fingerprint=r.fingerprint
        difficulty=r.mode;engine=r.engine ?? "Classic";chartKey=String((r.chartKey ?? "").prefix(100))
        score=r.score;perfect=r.perfect;great=r.great;cool=r.cool;miss=r.totalMisses
        combo=r.maxCombo;seconds=Int(min(86400,max(0,r.seconds)))
        completed=r.completed ?? (r.stars>=3);playedMs=(r.date.timeIntervalSince1970*1000).rounded(.down)
        xpSeconds=r.xpSeconds.map{Int(min(Double(seconds),max(0,$0)))}
        custom=r.custom ? true:nil
    }
}
enum AccountValue: Codable, Equatable {
    case text(String), number(Double), flag(Bool), null
    init(from decoder:Decoder)throws {
        let c=try decoder.singleValueContainer()
        if c.decodeNil(){self = .null}
        else if let value=try? c.decode(Bool.self){self = .flag(value)}
        else if let value=try? c.decode(Double.self){self = .number(value)}
        else {self = .text(try c.decode(String.self))}
    }
    func encode(to encoder:Encoder)throws {
        var c=encoder.singleValueContainer()
        switch self{case .text(let v):try c.encode(v);case .number(let v):try c.encode(v)
        case .flag(let v):try c.encode(v);case .null:try c.encodeNil()}
    }
    func apply(_ key:String){
        switch self {
        case .text(let v):UserDefaults.standard.set(v,forKey:key)
        case .number(let v):UserDefaults.standard.set(v,forKey:key)
        case .flag(let v):UserDefaults.standard.set(v,forKey:key)
        case .null:UserDefaults.standard.removeObject(forKey:key)
        }
    }
}
private struct AccountSetting: Codable, Equatable {
    let key: String
    let value: AccountValue
    let revision: Int
    static var deviceValues:[String:AccountValue] {
        var values:[String:AccountValue]=[
            "theme":.text(GamePreferences.theme),"lyricStyle":.text(GamePreferences.lyricStyle),
            "particles":.number(min(1.5,max(0,GamePreferences.particles))),
            "lyricOpacity":.number(GamePreferences.lyricOpacity),"lyricWave":.flag(GamePreferences.lyricWave),
            "lyricWords":.flag(GamePreferences.lyricWords),"semanticHighlighting":.flag(GamePreferences.semanticHighlighting),
            "colorWords":.flag(GamePreferences.colorWords),"beatPulse":.flag(GamePreferences.beatPulse),
            "rollingScore":.flag(GamePreferences.rollingScore),"floatingPoints":.flag(GamePreferences.floatingPoints),
            "flashes":.flag(GamePreferences.flashes)
        ]
        // Custom palettes are device-local; never upload their IDs or overwrite
        // a local selection with a remote built-in theme during account sync.
        if ThemeStyle.isLocalTheme(GamePreferences.theme){values.removeValue(forKey:"theme")}
        return values
    }
}
private struct AccountSession: Codable {
    let id: String
    let access: String
    let accessExpiresMs: Double
    let refresh: String
    let refreshExpiresMs: Double
}
private struct AccountCredentials: Codable {
    let owner: String
    let session: AccountSession
}
private struct AccountGrant: Codable {
    let session: AccountSession
    let profile: AccountProfile
    let recoveryCodes: [String]?
}
private struct AccountSync: Codable {
    let profile: AccountProfile
    let stats: AccountStats
    let records: [AccountRecord]
    let bests: [AccountRecord]
    let matches: [AccountMatch]
    let settings: [AccountSetting]
    let accepted: [String]
    let rejected: [String]
}
private struct AccountSyncRequest: Encodable {
    let records: [AccountRecord]
    let settings: [AccountSetting]
}
private struct AccountCache: Codable {
    var profile: AccountProfile?
    var stats: AccountStats?
    var records: [AccountRecord] = []
    var matches: [AccountMatch] = []
    var bests: [AccountRecord]? = nil
    var pending: [String:AccountRecord] = [:]
    var cloudSettings: [String:AccountSetting] = [:]
    var deviceSettings: [String:AccountValue]? = nil
}
private struct AccountFailure: LocalizedError {
    let message: String
    var status: Int = 0
    var errorDescription: String? { message }
}

private enum AccountVault {
    static func query(_ name:String)->[String:Any]{
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"com.byterbrod.magictiles.accounts.v1",kSecAttrAccount as String:name]
    }
    static func read<T:Decodable>(_ type:T.Type,name:String)->T?{
        var q=query(name)
        q[kSecReturnData as String]=true
        q[kSecMatchLimit as String]=kSecMatchLimitOne
        var item:CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&item)==errSecSuccess,let data=item as? Data else{return nil}
        return try? JSONDecoder().decode(type,from:data)
    }
    static func write<T:Encodable>(_ value:T,name:String)throws{
        let data=try JSONEncoder().encode(value), q=query(name)
        let result=SecItemUpdate(q as CFDictionary,[kSecValueData as String:data] as CFDictionary)
        if result==errSecItemNotFound {
            var item=q
            item[kSecValueData as String]=data
            item[kSecAttrAccessible as String]=kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(item as CFDictionary,nil)==errSecSuccess else{throw AccountFailure(message:"Could not save your secure session.")}
        }else if result != errSecSuccess{throw AccountFailure(message:"Could not save your secure session.")}
    }
    static func remove(_ name:String){SecItemDelete(query(name) as CFDictionary)}
}
private final class AccountRedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {
        completionHandler(nil)
    }
}

@MainActor final class AccountStore: ObservableObject {
    @Published private(set) var profile: AccountProfile?
    @Published private(set) var stats: AccountStats?
    @Published private(set) var records: [AccountRecord] = []
    @Published private(set) var matches: [AccountMatch] = []
    @Published private(set) var status = ""
    @Published private(set) var busy = false
    @Published private(set) var syncing = false
    @Published private(set) var offline = false
    @Published var recoveryCodes: [String] = []
    weak var game: Game?
    private var credentials=AccountVault.read(AccountCredentials.self,name:"active")
    private var cache=AccountCache()
    private var refreshTask:Task<AccountGrant,Error>?
    private var pendingRevocations=AccountVault.read([String].self,name:"revocations") ?? []
    private var claims=LocalProgressStore.read("MT.account.recordOwners",fallback:[String:String]())
    private var epoch=UUID()
    private let network=URLSession(configuration:.ephemeral,delegate:AccountRedirectGuard(),delegateQueue:nil)
    var signedIn: Bool { credentials != nil }
    var owner: String? { credentials?.owner }
    private var milliseconds: Double { Date().timeIntervalSince1970*1000 }
    private var home: URL? { URL(string:MultiplayerClient.defaultServer) }

    init(){
        if let owner=credentials?.owner { load(owner) }
    }
    func start(game:Game) {
        self.game=game
        game.accountRecordSink={ [weak self] record,owner in self?.capture(record,owner:owner) }
        game.accountOwner=credentials?.owner
        Task{await sync()}
    }

    private func load(_ owner:String){
        cache=LocalProgressStore.read("MT.account."+owner,fallback:AccountCache())
        notify()
    }
    private func notify(){
        if profile != cache.profile{profile=cache.profile}
        if stats != cache.stats{stats=cache.stats}
        let nextRecords=cache.bests ?? cache.records
        if records != nextRecords{records=nextRecords}
        if matches != cache.matches{matches=cache.matches}
    }
    private func save(){
        if let owner=credentials?.owner {LocalProgressStore.write(cache,key:"MT.account."+owner)}
    }
    private func install(_ grant:AccountGrant)throws {
        let next=AccountCredentials(owner:grant.profile.id,session:grant.session)
        try AccountVault.write(next,name:"active")
        let changed=credentials?.owner != next.owner
        credentials=next
        if changed{load(next.owner);cache.deviceSettings=AccountSetting.deviceValues}
        if (cache.profile?.revision ?? 0)<=grant.profile.revision { cache.profile=grant.profile }
        game?.accountOwner=next.owner
        if let codes=grant.recoveryCodes { recoveryCodes=codes }
        save();notify()
    }
    private func clear(){
        epoch=UUID();refreshTask?.cancel();refreshTask=nil
        credentials=nil;game?.accountOwner=nil;AccountVault.remove("active")
        cache=AccountCache();recoveryCodes=[];notify()
    }
    private func request<B:Encodable,R:Decodable>(_ route:String,_ body:B,access:String?=nil)async throws->R{
        guard let home,home.scheme=="https",home.host != nil else{throw AccountFailure(message:"Account server is not configured.")}
        var request=URLRequest(url:home.appendingPathComponent("v1/accounts").appendingPathComponent(route),timeoutInterval:15)
        request.httpMethod="POST"
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        if let access{request.setValue("Bearer "+access,forHTTPHeaderField:"Authorization")}
        request.httpBody=try JSONEncoder().encode(body)
        let (data,response)=try await network.data(for:request)
        guard let status=(response as? HTTPURLResponse)?.statusCode,(200...299).contains(status)else{
            let message=(try? JSONDecoder().decode([String:String].self,from:data))?["error"] ?? "Account server is unavailable."
            throw AccountFailure(message:message,status:(response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        return try JSONDecoder().decode(R.self,from:data)
    }
    func roomData(_ request:URLRequest)async throws->(Data,URLResponse){try await network.data(for:request)}
    func roomSocket(_ request:URLRequest)->URLSessionWebSocketTask{network.webSocketTask(with:request)}
    private func refresh(_ force:Bool=false)async throws -> String{
        guard let credentials else{throw AccountFailure(message:"Sign in to your account.",status:401)}
        if !force && milliseconds+30_000<credentials.session.accessExpiresMs{return credentials.session.access}
        if let refreshTask { return try await refreshTask.value.session.access }
        let current=epoch
        let task=Task<AccountGrant,Error>{try await request("refresh",["refresh":credentials.session.refresh])}
        refreshTask=task
        defer{if current==epoch{refreshTask=nil}}
        do {
            let grant=try await task.value
            guard current==epoch else{throw CancellationError()}
            try install(grant)
            return grant.session.access
        } catch {
            if current==epoch,(error as? AccountFailure)?.status==401{clear()}
            throw error
        }
    }
    func token(for server:URL)async throws->String{
        guard let home,server.scheme==home.scheme,server.host==home.host,
              (server.port ?? 443)==(home.port ?? 443),server.path.isEmpty || server.path=="/",
              server.user==nil,server.password==nil,server.query==nil,server.fragment==nil else {
            throw AccountFailure(message:"Use the official server to join with your account.")
        }
        return try await refresh()
    }
    private func authenticated<B:Encodable,R:Decodable>(_ route:String,_ body:B)async throws->R {
        let current=epoch
        let access=try await refresh()
        guard current==epoch,!Task.isCancelled else{throw CancellationError()}
        do{return try await request(route,body,access:access)}
        catch let e as AccountFailure where e.status==401 && (route=="sync" || route=="public-profile" || route.hasPrefix("social-")) {
            guard current==epoch,!Task.isCancelled else{throw CancellationError()}
            let updated=try await refresh(true)
            guard current==epoch,!Task.isCancelled else{throw CancellationError()}
            return try await request(route,body,access:updated)
        }
    }

    func signIn(_ route:String,username:String,password:String,nickname:String,code:String,transfer:Bool) {
        guard !busy,!signedIn else{return}
        operate {
            let grant:AccountGrant=try await self.request(route,[
                "username":username,"password":password,"nickname":nickname,"newPassword":password,"code":code
            ])
            try self.install(grant)
            if route=="register" {
                if transfer {for r in self.game?.history ?? [] {self.capture(r,owner:grant.profile.id)}}
                self.seedSettings()
            }
            await self.sync()
        }
    }
    func saveProfile(username:String,nickname:String,avatar:String,photo:String?,revision:Int,appearance:ProfileAppearance){
        operate {
            struct Result:Decodable {let profile:AccountProfile}
            let values:[String:AccountValue]=["username":.text(username),"nickname":.text(nickname),"avatar":.text(avatar),
                "avatarJpeg":photo.map(AccountValue.text) ?? .null,"revision":.number(Double(revision)),
                "appearance":.text(appearance.encoded)]
            let current=self.epoch
            do {
                let r:Result=try await self.authenticated("profile",values)
                guard current==self.epoch else{return}
                self.cache.profile=r.profile;self.save();self.notify();self.status="Profile saved."
            }catch let e as AccountFailure where e.status==409 {
                await self.sync();throw e
            }
        }
    }
    func socialRequest<B:Encodable,R:Decodable>(_ action:String,_ body:B)async throws->R{
        let current=epoch,owner=self.owner
        let r:R=try await authenticated("social-"+action,body)
        guard current==epoch,owner==self.owner,!Task.isCancelled else{throw CancellationError()}
        return r
    }
    func visitorProfile(_ id:String) async throws -> AccountPublicProfile {
        let current=epoch
        let result:AccountPublicProfile=try await authenticated("public-profile",["id":id])
        guard current==epoch else{throw CancellationError()}
        return result
    }
    func secureAction(_ route:String,password:String,newPassword:String=""){
        operate {
            let input=["password":password,"newPassword":newPassword]
            if route=="password" {
                let r:AccountGrant=try await self.authenticated(route,input)
                try self.install(r);self.status="Password updated. Other devices were signed out."
            }else if route=="codes" {
                struct Codes:Decodable {let recoveryCodes:[String]}
                let r:Codes=try await self.authenticated(route,input)
                self.recoveryCodes=r.recoveryCodes;self.status="New recovery codes generated."
            }else if route=="delete",let owner=self.owner {
                let _: [String:Bool]=try await self.authenticated(route,input)
                self.clear();self.status="Account deleted."
                if let url=try? LocalProgressStore.url("MT.account."+owner){try? FileManager.default.removeItem(at:url)}
            }
        }
    }
    func signOut(){
        guard let current=credentials,!busy else{return}
        operate {
            var tokens=[current.session.refresh]
            if let running=self.refreshTask,let grant=try? await running.value {tokens.append(grant.session.refresh)}
            if let updated=self.credentials?.session.refresh{tokens.append(updated)}
            let queued=Array(Set(self.pendingRevocations+tokens))
            try AccountVault.write(queued,name:"revocations")
            self.pendingRevocations=queued
            self.clear();self.status="Signed out."
            await self.flushRevocations()
        }
    }
    private func flushRevocations()async{
        for token in pendingRevocations {
            do {
                let _: [String:Bool]=try await request("logout",["refresh":token])
                pendingRevocations.removeAll{$0==token}
                try AccountVault.write(pendingRevocations,name:"revocations")
            }catch{return}
        }
    }
    private func operate(_ work:@escaping ()async throws->Void) {
        guard !busy else{return}
        busy=true;status=""
        Task {
            defer{busy=false}
            do {try await work();offline=false}
            catch{describe(error)}
        }
    }
    private func describe(_ error:Error){
        if error is CancellationError{return}
        offline=error is URLError
        status=offline ? "Offline. Local progress will sync when you reconnect.":error.localizedDescription
    }
    private func capture(_ r:PlayRecord,owner:String?){
        guard let owner,owner==credentials?.owner,(r.accountID==nil || r.accountID==owner),r.meaningful,r.fingerprint.count==64,
              !r.custom || (r.xpSeconds ?? 0)>=1 else{return}
        let row=AccountRecord(r)
        guard claims[row.id]==nil || claims[row.id]==owner else{return}
        if claims[row.id]==nil{claims[row.id]=owner;LocalProgressStore.write(claims,key:"MT.account.recordOwners")}
        cache.pending[row.id]=row;save()
    }
    private func seedSettings(){cache.deviceSettings=[:];save()}
    func retry(){Task{await sync()}}
    func sync()async{
        guard !syncing else{return}
        syncing=true
        defer{syncing=false}
        await flushRevocations()
        guard signedIn else{return}
        let current=epoch
        do{
            repeat{
                let batch=Array(cache.pending.values.sorted{$0.playedMs<$1.playedMs}.prefix(30))
                let device=AccountSetting.deviceValues
                let outgoing=device.compactMap{key,value -> AccountSetting? in
                    guard cache.deviceSettings?[key] != value,cache.cloudSettings[key]?.value != value else{return nil}
                    return AccountSetting(key:key,value:value,revision:cache.cloudSettings[key]?.revision ?? 0)
                }
                let s:AccountSync=try await authenticated("sync",AccountSyncRequest(records:batch,settings:outgoing))
                guard current==epoch else{return}
                if (cache.profile?.revision ?? 0)<=s.profile.revision{cache.profile=s.profile}
                cache.stats=s.stats;cache.records=s.records;cache.bests=s.bests;cache.matches=s.matches
                cache.cloudSettings=Dictionary(uniqueKeysWithValues:s.settings.map{($0.key,$0)})
                let latest=AccountSetting.deviceValues
                var observed=device
                for setting in s.settings where latest[setting.key] != nil && latest[setting.key]==device[setting.key]{
                    if let proposed=outgoing.first(where:{$0.key==setting.key}),proposed.value != setting.value {
                        status="Cloud settings from the other device were kept."
                    }
                    if latest[setting.key] != setting.value {setting.value.apply("MT."+setting.key)}
                    observed[setting.key]=setting.value
                }
                cache.deviceSettings=observed
                let sent=Dictionary(uniqueKeysWithValues:batch.map{($0.id,$0)})
                for id in s.accepted+s.rejected where cache.pending[id]==sent[id]{cache.pending.removeValue(forKey:id)}
                save();notify();offline=false
                if !s.rejected.isEmpty {status="Some local records were outside the sync limits."}
                if batch.count<30 {break}
            }while !cache.pending.isEmpty && !Task.isCancelled
        }catch{describe(error)}
    }
}

enum AccountAvatarImage {
    // Keep a larger, orientation-corrected source until the user finishes cropping.
    static func cropSource(_ source:Data)throws->UIImage {
        guard source.count<=25*1024*1024,
              let image=CGImageSourceCreateWithData(source as CFData,nil),
              CGImageSourceGetCount(image)>0,
              let thumb=CGImageSourceCreateThumbnailAtIndex(image,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:2048
              ] as CFDictionary)else{throw AccountFailure(message:"Choose a readable photo smaller than 25 MB.")}
        return UIImage(cgImage:thumb)
    }
    static func encode(_ source:Data)throws->String{
        guard source.count<=25*1024*1024,
              let image=CGImageSourceCreateWithData(source as CFData,nil),
              CGImageSourceGetCount(image)>0,
              let thumb=CGImageSourceCreateThumbnailAtIndex(image,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:256
              ] as CFDictionary)else{throw AccountFailure(message:"Choose a readable photo smaller than 25 MB.")}
        for quality in [0.8,0.65,0.5,0.35]{
            let data=NSMutableData()
            guard let dest=CGImageDestinationCreateWithData(data,UTType.jpeg.identifier as CFString,1,nil)else{break}
            CGImageDestinationAddImage(dest,thumb,[kCGImageDestinationLossyCompressionQuality:quality] as CFDictionary)
            if CGImageDestinationFinalize(dest),let cleaned=stripMetadata(data as Data),cleaned.count<=24*1024{
                return cleaned.base64EncodedString()
            }
        }
        throw AccountFailure(message:"This photo could not be compressed. Choose another image.")
    }
    private static func stripMetadata(_ data:Data)->Data?{
        let bytes=[UInt8](data)
        guard bytes.count>4,bytes[0]==255,bytes[1]==216 else{return nil}
        var index=2,clean=Data(bytes.prefix(2))
        while index+4<bytes.count && bytes[index]==255{
            let marker=bytes[index+1]
            if marker==218{clean.append(contentsOf:bytes[index...]);return clean}
            let length=Int(bytes[index+2])*256+Int(bytes[index+3])
            let end=index+2+length
            guard length>=2,end<=bytes.count else{return nil}
            if !(224...239).contains(marker) && marker != 254{clean.append(contentsOf:bytes[index..<end])}
            index=end
        }
        return nil
    }
}
