import SwiftUI
import Foundation

struct SocialPerson: Codable, Equatable, Identifiable {
    let id:String
    let username:String
    let nickname:String
    let avatar:String
    let avatarJpeg:String?
    let relationship:String
    let presence:String
    var member:MPMember {
        MPMember(id:id,name:nickname,avatar:avatar,avatarJpeg:avatarJpeg,maxChartFormat:nil,
                 ready:false,loaded:false,online:presence != "Offline",ping:0,download:0,rank:0,stats:MPStats())
    }
}
struct SocialNotice: Codable, Equatable, Identifiable {
    let id:String
    let actor:SocialPerson
    let kind:String
    let state:String
    let createdMs:Double
    let read:Bool
    let roomCode:String?
    let expiresMs:Double?
    var pending:Bool {state=="pending" && (expiresMs.map{$0>Date().timeIntervalSince1970*1000} ?? true)}
    var title:String {
        switch kind {
        case "request":return L10n.format("%@ sent a friend request", actor.nickname)
        case "accepted":return L10n.format("%@ accepted your request", actor.nickname)
        default:return L10n.format("%@ invited you to play", actor.nickname)
        }
    }
    var subtitle:String {
        if kind=="invite"{
            if pending{return roomCode.map{L10n.format("Room %@", $0)} ?? "Multiplayer invitation"}
            return state=="expired" || (state=="pending" && !pending) ? "Invitation expired":state=="accepted" ? "Joined room":"Invitation declined"
        }
        if kind=="request" && !pending{return state=="accepted" ? "Request accepted":"Request closed"}
        return "@"+actor.username
    }
}
struct SocialSnapshot: Codable, Equatable {
    var people:[SocialPerson]=[]
    var blocked:[SocialPerson]=[]
    var notices:[SocialNotice]=[]
    var friends:[SocialPerson]{people.filter{$0.relationship=="friend"}}
    var online:Int{friends.filter{$0.presence=="Online"}.count}
    var unread:Int{notices.filter{!$0.read}.count}
    var incoming:Int{people.filter{$0.relationship=="incoming"}.count}
}
struct SocialPayload: Encodable {
    var target:String?=nil
    var username:String?=nil
    var code:String?=nil
    var id:String?=nil
    var reason:String?=nil
    var playing:Bool?=nil
    var through:Double?=nil
}
private struct SocialOK:Decodable{let ok:Bool}
private struct SocialSearchResult:Decodable{let people:[SocialPerson]}
enum SocialPage:String,Identifiable {case friends="Friends",notifications="Notifications",invite="Invite friends";var id:String{rawValue}}

@MainActor final class SocialStore:ObservableObject {
    @Published private(set) var snapshot=SocialSnapshot()
    @Published private(set) var working=false
    @Published private(set) var loaded=false
    @Published var banner:SocialNotice?
    @Published var message=""
    private var owner:String?
    private var generation=0
    private var lastKnown:Set<String>=[]
    private var bannerTask:Task<Void,Never>?
    private var bannerTimes:[TimeInterval]=[]
    func bind(_ next:String?){
        guard owner != next else{return}
        owner=next;generation+=1;lastKnown=[];bannerTimes=[];bannerTask?.cancel()
        snapshot=SocialSnapshot();working=false;loaded=false;banner=nil;message=""
    }
    func refresh(_ accounts:AccountStore,quiet:Bool=true)async{
        bind(accounts.owner)
        guard let owner,accounts.signedIn,!Task.isCancelled else{return}
        generation+=1
        let request=generation
        do{
            let next:SocialSnapshot=try await accounts.socialRequest("snapshot",SocialPayload(playing:false))
            guard !Task.isCancelled,self.owner==owner,accounts.owner==owner,request==generation else{return}
            let new=next.notices.first{!$0.read && !lastKnown.contains($0.id) && ($0.kind=="accepted" || $0.pending)}
            let now=ProcessInfo.processInfo.systemUptime
            bannerTimes.removeAll{now-$0>=60}
            if loaded,let new,banner==nil,bannerTimes.count<5{
                bannerTimes.append(now)
                banner=new;bannerTask?.cancel()
                bannerTask=Task{[weak self] in
                    try? await Task.sleep(nanoseconds:5_000_000_000)
                    if !Task.isCancelled,self?.banner?.id==new.id{self?.banner=nil}
                }
            }
            lastKnown=Set(next.notices.map(\.id))
            if snapshot != next{snapshot=next}
            if !loaded{loaded=true}
        }catch{
            if !Task.isCancelled,self.owner==owner,accounts.owner==owner,(!quiet || !loaded){message=error.localizedDescription}
        }
    }
    func pulse(_ accounts:AccountStore)async{
        guard accounts.signedIn else{return}
        let _:SocialOK?=try? await accounts.socialRequest("pulse",SocialPayload(playing:true))
    }
    func search(_ accounts:AccountStore,username:String)async throws->[SocialPerson]{
        let r:SocialSearchResult=try await accounts.socialRequest("search",SocialPayload(username:username))
        return r.people
    }
    func relationship(_ id:String)->String{
        snapshot.blocked.contains(where:{$0.id==id}) ? "blocked":snapshot.people.first(where:{$0.id==id})?.relationship ?? "none"
    }
    @discardableResult func perform(_ accounts:AccountStore,_ action:String,_ data:SocialPayload,success:String="")async->Bool{
        bind(accounts.owner)
        guard let owner,!working else{return false}
        working=true;message=""
        defer{if self.owner==owner{working=false}}
        do{
            let r:SocialOK=try await accounts.socialRequest(action,data)
            guard r.ok,self.owner==owner,accounts.owner==owner else{return false}
            if !success.isEmpty{message=success}
            await refresh(accounts,quiet:false)
            return true
        }catch{
            if self.owner==owner,accounts.owner==owner{message=error.localizedDescription}
            return false
        }
    }
    func markRead(_ accounts:AccountStore)async{
        guard let newest=snapshot.notices.map(\.createdMs).max(),snapshot.unread>0 else{return}
        let _:Bool=await perform(accounts,"read",SocialPayload(through:newest))
        banner=nil
    }
}

struct SocialToolbarButton:View {
    let symbol:String
    let label:String
    let accent:Color
    var count:Int=0
    let action:()->Void
    @ViewBuilder var body:some View{
        if SpectrumStyle.enabled{
            Button(action:action){
                SpectrumToolbarIcon(symbol:symbol,accent:SpectrumStyle.accent(accent))
                    .overlay(alignment:.topTrailing){
                        if count>0{
                            Text(count>99 ? "99+":String(count)).font(.system(size:10,weight:.heavy)).monospacedDigit()
                                .foregroundStyle(SpectrumStyle.ink(SpectrumStyle.accent(accent)))
                                .padding(.horizontal,4).frame(minHeight:17).background(SpectrumStyle.accent(accent)).offset(x:3,y:-3)
                        }
                    }
            }.buttonStyle(MenuMotionButtonStyle()).accessibilityLabel(L10n.text(label)).accessibilityValue(count>0 ? "\(count) new":"")
        }else{legacyButton}
    }
    private var legacyButton:some View{
        Button(action:action){
            Image(systemName:symbol).font(.system(size:20,weight:.semibold))
                .foregroundStyle(accent).frame(width:44,height:52)
                .background(accent.opacity(0.13),in:RoundedRectangle(cornerRadius:14))
                .overlay(alignment:.topTrailing){
                    if count>0{
                        Text(count>99 ? "99+":String(count)).font(.system(size:10,weight:.heavy)).monospacedDigit()
                            .foregroundStyle(.black).padding(.horizontal,5).frame(minHeight:17)
                            .background(accent,in:Capsule()).offset(x:3,y:-3)
                    }
                }
        }.buttonStyle(RippleButtonStyle(radius:14,color:accent))
            .accessibilityLabel(L10n.text(label)).accessibilityValue(count>0 ? "\(count) new":"")
    }
}

private struct SocialAvatarFrames:PreferenceKey {
    static var defaultValue:[String:CGRect]=[:]
    static func reduce(value:inout [String:CGRect],nextValue:()->[String:CGRect]){value.merge(nextValue(),uniquingKeysWith:{$1})}
}
private extension View {
    func socialAvatarFrame(_ key:String)->some View {
        background{GeometryReader{geo in Color.clear.preference(key:SocialAvatarFrames.self,value:[key:geo.frame(in:.global)])}}
    }
}
private struct SocialIdentityRow:View{
    let person:SocialPerson
    let accent:Color
    var showPresence=false
    var hideAvatar=false
    var body:some View{
        HStack(spacing:10){
            ProfileAvatar(symbol:person.avatar,jpeg:person.avatarJpeg,size:44,nickname:person.nickname,accountID:person.id)
                .socialAvatarFrame("person:"+person.id).opacity(hideAvatar ? 0:1)
            VStack(alignment:.leading,spacing:3){
                Text(person.nickname).font(.headline).foregroundStyle(.white).lineLimit(1)
                Text("@"+person.username).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if showPresence{
                    HStack(spacing:4){
                        Circle().fill(person.presence=="Online" ? Color.green:person.presence=="Playing" ? accent:Color.gray).frame(width:6,height:6)
                        Text(person.presence).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }
}
struct SocialHub:View{
    @ObservedObject var store:SocialStore
    @ObservedObject var accounts:AccountStore
    @ObservedObject var client:MultiplayerClient
    let page:SocialPage
    let onInvite:(String)->Void
    let onJoin:(SocialNotice)->Void
    var presentationPalette:ThemeStyle.Palette?=nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Namespace private var tabMotion
    @State private var tabDirection:CGFloat=1
    @State private var refreshing=false
    @State private var refreshTurns=0.0
    @AppStorage("MT.theme") private var theme="Classic"
    @State private var section="Friends"
    @State private var filter="All"
    @State private var query=""
    @State private var results:[SocialPerson]=[]
    @State private var searched=false
    @State private var searching=false
    @State private var searchError=""
    @State private var visiting:SocialPerson?
    @State private var visitorFrames:[String:CGRect]=[:]
    @State private var visitorSourceKey=""
    @State private var visitorSource=CGRect.zero
    @State private var visitorDestination=CGRect.zero
    @State private var visitorProgress=0.0
    @State private var visitorFlying=false
    @State private var visitorOpening=false
    @State private var visitorClosing=false
    @State private var visitorMotion:Task<Void,Never>?
    @State private var visitorPalettes:[String:ThemeStyle.Palette]=[:]
    private var spectrum:Bool{SpectrumStyle.enabled}
    private func openVisitor(_ person:SocialPerson,key:String){
        guard visiting==nil else{return}
        if !spectrum{visiting=person;return}
        visitorMotion?.cancel()
        visitorSourceKey=key;visitorSource=visitorFrames[key] ?? .zero;visitorDestination = .zero
        visitorClosing=false;visitorOpening = !reduced && !visitorSource.isEmpty
        visitorFlying=visitorOpening;visitorProgress=visitorOpening ? 0:1;visiting=person
        if visitorOpening{
            visitorMotion=Task{@MainActor in
                try? await Task.sleep(nanoseconds:90_000_000)
                guard !Task.isCancelled,visitorOpening else{return}
                beginVisitor()
            }
        }
    }
    private func beginVisitor(){
        guard visitorOpening,visiting != nil else{return}
        visitorMotion?.cancel();visitorOpening=false
        if visitorDestination.isEmpty{visitorFlying=false}
        withAnimation(.linear(duration:0.38)){visitorProgress=1}
        visitorMotion=Task{@MainActor in
            try? await Task.sleep(nanoseconds:390_000_000)
            guard !Task.isCancelled,!visitorClosing else{return}
            visitorFlying=false
        }
    }
    private func closeVisitor(){
        guard visiting != nil,!visitorClosing else{return}
        visitorMotion?.cancel()
        if reduced || visitorOpening || visitorSource.isEmpty{resetVisitor();return}
        visitorClosing=true
        visitorFlying = !visitorDestination.isEmpty
        withAnimation(.linear(duration:0.24)){visitorProgress=0}
        visitorMotion=Task{@MainActor in
            try? await Task.sleep(nanoseconds:250_000_000)
            guard !Task.isCancelled,visitorClosing else{return}
            resetVisitor()
        }
    }
    private func resetVisitor(){
        visitorMotion?.cancel();visitorMotion=nil
        var transaction=Transaction(animation:nil);transaction.disablesAnimations=true
        withTransaction(transaction){
            visiting=nil;visitorFlying=false;visitorOpening=false;visitorClosing=false;visitorProgress=0
            visitorSourceKey="";visitorSource = .zero;visitorDestination = .zero
        }
    }
    private var accent:Color{let raw=presentationPalette?.accent ?? ThemeStyle.accent(theme);return SpectrumStyle.enabled ? SpectrumStyle.accent(raw):raw}
    // The native sheet owns presentation and the interactive dismissal gesture.
    // Header and tab indicator remain outside the scrolling content.
    private var friendTabs:[String]{["Friends","Add","Requests","Blocked"]}
    private var noticeTabs:[String]{["All","Requests","Invites"]}
    private var tabAnimation:Animation?{reduced ? nil:.spring(response:0.32,dampingFraction:0.84)}
    private var contentAnimation:Animation?{reduced ? nil:.easeInOut(duration:0.22)}
    private var contentTransition:AnyTransition {
        reduced ? .identity:.asymmetric(
            insertion:.opacity.combined(with:.offset(x:tabDirection*10)),
            removal:.opacity.combined(with:.offset(x:-tabDirection*10)))
    }
    private func changeTab(_ option:String,selection:Binding<String>,options:[String]){
        guard selection.wrappedValue != option else{return}
        let old=options.firstIndex(of:selection.wrappedValue) ?? 0
        let next=options.firstIndex(of:option) ?? 0
        tabDirection=next>=old ? 1:-1
        withAnimation(tabAnimation){selection.wrappedValue=option}
    }
    private func changeFriendTab(_ option:String){changeTab(option,selection:$section,options:friendTabs)}
    private func refresh()async{
        await store.refresh(accounts,quiet:false)
        if page == .notifications{await store.markRead(accounts)}
    }
    private func refreshFromButton(){
        guard !refreshing else{return}
        refreshing=true
        withAnimation(reduced ? nil:.easeInOut(duration:0.42)){refreshTurns+=1}
        Task{
            defer{refreshing=false}
            await refresh()
        }
    }
    var body:some View{
        VStack(spacing:0){
            VStack(alignment:.leading,spacing:14){
                HStack(spacing:8){
                    Button{dismiss()}label:{
                        Image(systemName:"chevron.left").font(.headline).frame(width:44,height:44)
                    }.buttonStyle(RippleButtonStyle(radius:12,color:accent)).accessibilityLabel("Close")
                    Text(SpectrumStyle.enabled ? L10n.text(page.rawValue).uppercased():L10n.text(page.rawValue)).font(L10n.font("AvenirNext-Heavy", size: 27, relativeTo: .title)).modifier(SpectrumConditionalItalic(enabled:SpectrumStyle.enabled)).foregroundStyle(spectrum ? Color.white:accent)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength:2)
                    if page == .friends{
                        Button{changeFriendTab("Add")}label:{
                            Image(systemName:"person.badge.plus").font(.title2).frame(width:44,height:44)
                        }.buttonStyle(RippleButtonStyle(radius:12,color:accent)).accessibilityLabel("Add friends")
                    }else{
                        Button{refreshFromButton()}label:{
                            Image(systemName:"arrow.clockwise")
                                .rotationEffect(.degrees(reduced ? 0:refreshTurns*360))
                                .frame(width:44,height:44)
                        }.buttonStyle(RippleButtonStyle(radius:12,color:accent))
                            .disabled(refreshing).accessibilityLabel("Refresh")
                    }
                }.foregroundStyle(accent)
                if accounts.signedIn {
                    if page == .friends{tabs(friendTabs,selection:$section)}
                    else if page == .notifications{tabs(noticeTabs,selection:$filter)}
                }
            }.padding(.horizontal,18).padding(.top,12).padding(.bottom,10)
                .frame(maxWidth:580).frame(maxWidth:.infinity)
            ScrollView{
                VStack(alignment:.leading,spacing:14){
                    if !accounts.signedIn{Text("Sign in to use friends.").foregroundStyle(.secondary)}
                    else if page == .notifications{notifications}
                    else if page == .invite{inviteList}
                    else{
                        ZStack(alignment:.topLeading){
                            friendsContent.id(section).transition(contentTransition)
                        }.animation(contentAnimation,value:section)
                    }
                    if !store.loaded && accounts.signedIn{ProgressView().frame(maxWidth:.infinity)}
                    if !store.message.isEmpty{
                        Text(L10n.notice(store.message)).font(.caption).foregroundStyle(accent)
                            .frame(maxWidth:.infinity,alignment:.leading)
                    }
                }.padding(.horizontal,18).padding(.top,9).padding(.bottom,24)
                    .frame(maxWidth:580).frame(maxWidth:.infinity)
            }
            .refreshable{await refresh()}
        }
        .background{
            if SpectrumStyle.enabled{SpectrumStyle.base.ignoresSafeArea()}
            else{LinearGradient(colors:presentationPalette?.menu ?? ThemeStyle.menu(theme),startPoint:.topLeading,endPoint:.bottomTrailing).ignoresSafeArea()}
        }
        .preferredColorScheme(.dark).tint(accent)
        .onPreferenceChange(SocialAvatarFrames.self){visitorFrames=$0}
        .accessibilityHidden(spectrum && visiting != nil)
        .allowsHitTesting(!spectrum || visiting==nil)
        .overlay {
            if spectrum,let person=visiting{
                ZStack{
                    VisitorProfileView(accounts:accounts,member:person.member,social:store,onSocialInvite:onInvite,
                        onClose:closeVisitor,heroInFlight:visitorFlying,onAppearanceLoaded:{palette,appearance in
                            visitorPalettes[person.id]=ThemeStyle.followingProfile(palette,appearance:appearance)
                        })
                        .onPreferenceChange(ProfileDestinationKey.self){rect in
                            guard !rect.isEmpty,!visitorClosing else{return}
                            if visitorDestination != rect{visitorDestination=rect}
                            if visitorOpening{beginVisitor()}
                        }
                        .modifier(ProfilePortalMask(source:visitorSource,progress:visitorProgress,closing:visitorClosing,rectangular:false))
                        .allowsHitTesting(!visitorOpening && !visitorClosing)
                    if visitorFlying,!visitorDestination.isEmpty{
                        SpectrumFlight(source:visitorSource,destination:visitorDestination,progress:visitorProgress,closing:visitorClosing){size in
                            ProfileAvatar(symbol:person.avatar,jpeg:person.avatarJpeg,size:size,nickname:person.nickname,accountID:person.id)
                        }
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity).transition(.identity)
            }
        }
        .task(id:accounts.owner){await refresh()}
        .onDisappear{visitorMotion?.cancel()}
        .sheet(item:Binding<SocialPerson?>(get:{spectrum ? nil:visiting},set:{visiting=$0})){p in VisitorProfileView(accounts:accounts,member:p.member,social:store,onSocialInvite:onInvite)}
    }
    private func smallButton(_ title:String,primary:Bool=false,action:@escaping ()->Void)->some View{
        Button(action:action){Text(L10n.text(title)).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(primary ? Color.black:accent).padding(.horizontal,11).frame(minHeight:44)
            .background{
                if SpectrumStyle.enabled{SpectrumSlant(left:0,right:primary ? 0.16:0).fill(primary ? accent:SpectrumStyle.surface)}
                else{RoundedRectangle(cornerRadius:10).fill(primary ? accent:accent.opacity(0.15))}
            }
        }.buttonStyle(MenuMotionButtonStyle()).disabled(store.working)
    }
    private func action(_ name:String,_ person:SocialPerson,success:String=""){
        Task{await store.perform(accounts,name,SocialPayload(target:person.id),success:success)}
    }
    @ViewBuilder private func tabs(_ options:[String],selection:Binding<String>)->some View{
        if SpectrumStyle.enabled{
            SpectrumSegments(labels:options.map{$0=="Requests" && store.snapshot.incoming>0 ? L10n.format("Requests %lld", Int64(store.snapshot.incoming)):$0},icons:[],selected:options.firstIndex(of:selection.wrappedValue) ?? 0,accent:accent,height:52){i in changeTab(options[i],selection:selection,options:options)}
        }else{
        HStack(spacing:3){
            ForEach(options,id:\.self){option in
                let selected=selection.wrappedValue==option
                Button{changeTab(option,selection:selection,options:options)}label:{
                    Text(option=="Requests" && store.snapshot.incoming>0 ? L10n.format("Requests %lld", Int64(store.snapshot.incoming)):L10n.text(option))
                        .font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.75)
                        .frame(maxWidth:.infinity).frame(minHeight:44)
                        .foregroundStyle(selected ? Color.black:accent)
                        .background {
                            if selected{
                                RoundedRectangle(cornerRadius:7).fill(accent)
                                    .matchedGeometryEffect(id:"social-tab-indicator",in:tabMotion)
                            }
                        }
                        .contentShape(Rectangle())
                }.buttonStyle(RippleButtonStyle(radius:7,color:selected ? .black:accent))
                    .accessibilityAddTraits(selected ? .isSelected:[])
            }
        }.padding(4).background(.black.opacity(0.16),in:RoundedRectangle(cornerRadius:10))
            .animation(tabAnimation,value:selection.wrappedValue)
        }
    }
    private func personCard(_ p:SocialPerson,inviteOnly:Bool=false)->some View{
        let relationship=store.loaded ? store.relationship(p.id):p.relationship
        return HStack(spacing:8){
            Button{openVisitor(p,key:"person:"+p.id)}label:{SocialIdentityRow(person:p,accent:accent,showPresence:relationship=="friend",hideAvatar:spectrum && visitorSourceKey=="person:"+p.id)}
                .buttonStyle(MenuMotionButtonStyle())
            if relationship=="friend"{
                if p.presence=="Online"{
                    smallButton("Invite",primary:true){onInvite(p.id)}
                        .disabled(client.active && (!client.host || client.room?.phase != "lobby" || (client.room?.members.count ?? 4)>=4))
                }else{Image(systemName:"chevron.right").foregroundStyle(.secondary).font(.caption)}
            }else if relationship=="incoming"{
                smallButton("Accept",primary:true){action("accept",p)}
                smallButton("Decline"){action("decline",p)}
            }else if relationship=="outgoing"{
                smallButton("Cancel"){action("cancel",p)}
            }else if relationship=="blocked"{
                smallButton("Unblock"){action("unblock",p)}
            }else if !inviteOnly{
                smallButton("+ Add",primary:true){action("request",p,success:"Friend request sent.")}
            }
        }.padding(12).background{
            if SpectrumStyle.enabled{
                let personal=visitorPalettes[p.id] ?? ThemeStyle.profilePalette(symbol:p.avatar,jpeg:nil,accountID:p.id)
                LinearGradient(colors:[personal.accentDeep.opacity(0.45),SpectrumStyle.surface],startPoint:.leading,endPoint:.trailing)
            }else{RoundedRectangle(cornerRadius:10).fill(presentationPalette?.panel ?? ThemeStyle.panel(theme))}
        }
            .transition(reduced ? .identity:.opacity.combined(with:.offset(y:5)))
    }
    private var friendsContent:some View{
        VStack(alignment:.leading,spacing:13){
            if section=="Friends"{
                if spectrum{
                    SpectrumStatsStrip(values:[("FRIENDS",String(store.snapshot.friends.count)),("ONLINE",String(store.snapshot.online)),("REQUESTS",String(store.snapshot.incoming))])
                }
                Button{changeFriendTab("Add")}label:{
                    HStack{Image(systemName:"magnifyingglass");Text("Find players by @username");Spacer();Image(systemName:"chevron.right").font(.caption)}
                        .foregroundStyle(accent).padding(14).background(accent.opacity(0.12),in:RoundedRectangle(cornerRadius:spectrum ? 0:13))
                }.buttonStyle(MenuMotionButtonStyle())
                if store.snapshot.incoming>0{
                    Button{changeFriendTab("Requests")}label:{
                        HStack{Image(systemName:"person.badge.plus");Text("Friend requests");Spacer();Text(String(store.snapshot.incoming)).bold();Image(systemName:"chevron.right").font(.caption)}
                            .padding(13).foregroundStyle(accent).background(accent.opacity(0.12),in:RoundedRectangle(cornerRadius:spectrum ? 0:13))
                    }.buttonStyle(MenuMotionButtonStyle())
                }
                if store.snapshot.friends.isEmpty && store.loaded{
                    empty("No friends yet","Find a player by username and send a request.",symbol:"person.2",actionTitle:"Find friends",action:{changeFriendTab("Add")})
                }
                ForEach(["Online","Playing","Offline"],id:\.self){status in
                    let group=store.snapshot.friends.filter{$0.presence==status}
                    if !group.isEmpty{
                        Text(L10n.text(status).uppercased()+" · "+String(group.count)).font(.caption.bold()).tracking(1).foregroundStyle(accent)
                        ForEach(group){p in personCard(p)}
                    }
                }
            }else if section=="Add"{
                HStack(spacing:8){
                    Image(systemName:"magnifyingglass").foregroundStyle(accent)
                    TextField("Enter exact @username",text:$query).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                        .onSubmit{runSearch()}
                        .onChange(of:query){_ in results=[];searched=false;searchError=""}
                    smallButton("Search",primary:true){runSearch()}.disabled(searching || query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }.padding(11).background((presentationPalette?.panel ?? ThemeStyle.panel(theme)),in:RoundedRectangle(cornerRadius:spectrum ? 0:13))
                if searching{ProgressView().frame(maxWidth:.infinity)}
                if !searchError.isEmpty{Text(L10n.notice(searchError)).font(.caption).foregroundStyle(.secondary)}
                if searched && results.isEmpty && !searching && searchError.isEmpty{empty("No players found","Check the exact username.")}
                ForEach(results){p in personCard(p)}
            }else if section=="Requests"{
                ForEach(["incoming","outgoing"],id:\.self){state in
                    Text(state=="incoming" ? L10n.text("INCOMING"):L10n.text("SENT")).font(.caption.bold()).tracking(1).foregroundStyle(accent)
                    let group=store.snapshot.people.filter{$0.relationship==state}
                    if group.isEmpty{Text("No requests").font(.caption).foregroundStyle(.secondary).padding(.vertical,6)}
                    ForEach(group){p in personCard(p)}
                }
            }else{
                if store.snapshot.blocked.isEmpty && store.loaded{empty("No blocked players","Blocked players cannot send you requests or invitations.",symbol:"person.crop.circle.badge.xmark")}
                ForEach(store.snapshot.blocked){p in personCard(p)}
            }
        }
        .animation(contentAnimation,value:store.snapshot.people)
        .animation(contentAnimation,value:store.snapshot.blocked)
        .animation(contentAnimation,value:results)
    }
    private var inviteList:some View{
        VStack(alignment:.leading,spacing:12){
            Text("Invite an online friend to your room.").font(.subheadline).foregroundStyle(.secondary)
            let available=store.snapshot.friends.filter{p in p.presence=="Online" && !(client.room?.members.contains(where:{$0.id==p.id}) ?? false)}
            if available.isEmpty && store.loaded{empty("No available friends","Ask a friend to open Magic Tiles.")}
            ForEach(available){p in personCard(p,inviteOnly:true)}
        }
    }
    private func runSearch(){
        let term=query.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !term.isEmpty,!searching else{return}
        searching=true;searched=false;searchError="";results=[]
        Task{
            defer{searching=false}
            do{
                let found=try await store.search(accounts,username:term)
                guard query.trimmingCharacters(in:.whitespacesAndNewlines)==term else{return}
                withAnimation(contentAnimation){results=found;searched=true}
            }catch{if query.trimmingCharacters(in:.whitespacesAndNewlines)==term{searchError=error.localizedDescription}}
        }
    }
    private func empty(_ title:String,_ detail:String,symbol:String?=nil,actionTitle:String?=nil,action:(()->Void)?=nil)->some View{
        VStack(spacing:10){
            Image(systemName:symbol ?? (page == .notifications ? "bell.slash":"person.2"))
                .font(.system(size:30,weight:.light)).foregroundStyle(accent)
                .frame(width:58,height:58)
                .background(accent.opacity(0.08),in:RoundedRectangle(cornerRadius:spectrum ? 0:17))
                .accessibilityHidden(true)
            Text(L10n.text(title)).font(.title3.bold())
            Text(L10n.text(detail)).font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true)
            if let actionTitle,let action{
                smallButton(actionTitle,primary:true,action:action).padding(.top,6)
            }
        }.padding(.horizontal,20).padding(.vertical,32).frame(maxWidth:.infinity)
            .transition(reduced ? .identity:.opacity.combined(with:.offset(y:5)))
    }
    private var notifications:some View{
        VStack(alignment:.leading,spacing:13){
            let notices=store.snapshot.notices.filter{filter=="All" || (filter=="Requests" && $0.kind != "invite") || (filter=="Invites" && $0.kind=="invite")}
            if notices.isEmpty && store.loaded{empty("You're all caught up","Friend requests and invitations appear here.")}
            ForEach(notices){n in
                VStack(alignment:.leading,spacing:10){
                    Button{openVisitor(n.actor,key:"notice:"+n.id)}label:{
                        HStack(alignment:.top,spacing:10){
                            ProfileAvatar(symbol:n.actor.avatar,jpeg:n.actor.avatarJpeg,size:43,nickname:n.actor.nickname,accountID:n.actor.id)
                                .socialAvatarFrame("notice:"+n.id).opacity(spectrum && visitorSourceKey=="notice:"+n.id ? 0:1)
                            VStack(alignment:.leading,spacing:5){
                                Text(n.title).font(.subheadline.bold()).foregroundStyle(.white)
                                Text(L10n.text(n.subtitle)).font(.caption).foregroundStyle(.secondary)
                                Text(Date(timeIntervalSince1970:n.createdMs/1000).formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: L10n.locale))).font(.caption2).foregroundStyle(.secondary)
                            }.frame(maxWidth:.infinity,alignment:.leading)
                            if !n.read{Circle().fill(accent).frame(width:7,height:7)}
                        }
                    }.buttonStyle(.plain)
                    if n.pending{
                        HStack{
                            Spacer()
                            if n.kind=="request"{
                                smallButton("Decline"){action("decline",n.actor)}
                                smallButton("Accept",primary:true){action("accept",n.actor)}
                            }else if n.kind=="invite"{
                                smallButton("Decline"){Task{await store.perform(accounts,"dismiss-invite",SocialPayload(id:n.id))}}
                                smallButton("Join room",primary:true){onJoin(n)}.disabled(client.active || client.busy)
                            }
                        }
                    }
                }.padding(13).background(spectrum ? SpectrumStyle.surface:(presentationPalette?.panel ?? ThemeStyle.panel(theme)),in:RoundedRectangle(cornerRadius:spectrum ? 0:10))
                    .overlay(alignment:.leading){if spectrum && !n.read{Rectangle().fill(accent).frame(width:2).allowsHitTesting(false)}}
                    .transition(reduced ? .identity:.opacity.combined(with:.offset(y:5)))
            }
            if store.snapshot.unread>0{smallButton("Mark all as read"){Task{await store.markRead(accounts)}}}
        }
        .animation(contentAnimation,value:store.snapshot.notices)
        .animation(contentAnimation,value:filter)
    }
}

struct SocialProfileActions:View{
    @ObservedObject var store:SocialStore
    @ObservedObject var accounts:AccountStore
    let profile:AccountProfile
    let accent:Color
    var invite:((String)->Void)?
    @State private var confirm=""
    @State private var actionsOpen=false
    @State private var reportOpen=false
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var ink:Color{SpectrumStyle.accent(accent)}
    private var state:String{store.relationship(profile.id)}
    private func act(_ action:String,success:String=""){
        Task{await store.perform(accounts,action,SocialPayload(target:profile.id),success:success)}
    }
    private func actionButton(_ title:String,icon:String,primary:Bool=false,action:@escaping ()->Void)->some View{
        Button(action:action){SpectrumActionLabel(title:title,icon:icon,accent:ink,primary:primary)}
            .buttonStyle(MenuMotionButtonStyle())
    }
    private var spectrumActions:some View{
        VStack(spacing:8){
            if state=="friend"{
                if let invite{
                    actionButton("INVITE TO PLAY",icon:"gamecontroller",primary:true){invite(profile.id)}
                        .disabled(store.snapshot.friends.first(where:{$0.id==profile.id})?.presence != "Online")
                }
                HStack{SpectrumIcon(symbol:"checkmark",size:16);Text("Friends").font(.caption.bold());Spacer()}.foregroundStyle(ink)
            }else if state=="incoming"{
                actionButton("ACCEPT REQUEST",icon:"checkmark",primary:true){act("accept")}
                actionButton("Decline",icon:"xmark"){act("decline")}
            }else if state=="outgoing"{
                actionButton("Cancel request",icon:"xmark"){act("cancel")}
            }else if state=="blocked"{
                actionButton("Unblock",icon:"lock.open"){act("unblock")}
            }else{
                actionButton("ADD FRIEND",icon:"person.badge.plus",primary:true){act("request",success:"Friend request sent.")}
            }
            actionButton("Player actions",icon:"ellipsis"){withAnimation(reduced ? nil:.easeOut(duration:0.22)){actionsOpen.toggle();reportOpen=false}}
            if actionsOpen{
                VStack(spacing:4){
                    if state=="friend"{actionButton("Remove friend",icon:"person.badge.minus"){confirm="remove"}}
                    if state != "blocked"{actionButton("Block player",icon:"hand.raised"){confirm="block"}}
                    actionButton("Report profile",icon:"flag"){withAnimation(reduced ? nil:.easeOut(duration:0.22)){reportOpen.toggle()}}
                    if reportOpen{
                        ForEach(["name","avatar","harassment","other"],id:\.self){reason in
                            actionButton(reason=="name" ? "Inappropriate name":reason=="avatar" ? "Inappropriate avatar":reason=="harassment" ? "Harassment":"Other",icon:"flag"){
                                actionsOpen=false;reportOpen=false
                                Task{await store.perform(accounts,"report",SocialPayload(target:profile.id,reason:reason),success:"Report submitted.")}
                            }
                        }
                    }
                }.padding(8).background(SpectrumStyle.base).transition(.opacity)
            }
        }.disabled(store.working)
    }
    var body:some View{
        if accounts.owner != profile.id{
            VStack(spacing:9){
                if SpectrumStyle.enabled{spectrumActions}else{
                HStack(spacing:8){
                    if state=="friend"{
                        if let invite{
                            Button{invite(profile.id)}label:{Label("Invite to play",systemImage:"gamecontroller").frame(maxWidth:.infinity)}
                                .buttonStyle(.borderedProminent).disabled(store.snapshot.friends.first(where:{$0.id==profile.id})?.presence != "Online")
                        }
                        Label("Friends",systemImage:"checkmark.circle.fill").font(.caption.bold()).foregroundStyle(accent)
                    }else if state=="incoming"{
                        Button("Accept request"){act("accept")}.buttonStyle(.borderedProminent)
                        Button("Decline"){act("decline")}.buttonStyle(.bordered)
                    }else if state=="outgoing"{
                        Button("Cancel request"){act("cancel")}.buttonStyle(.bordered)
                    }else if state=="blocked"{
                        Button("Unblock"){act("unblock")}.buttonStyle(.bordered)
                    }else{
                        Button{act("request",success:"Friend request sent.")}label:{Label("Add friend",systemImage:"person.badge.plus").frame(maxWidth:.infinity)}
                            .buttonStyle(.borderedProminent)
                    }
                    Menu{
                        if state=="friend"{Button("Remove friend",role:.destructive){confirm="remove"}}
                        if state != "blocked"{Button("Block player",role:.destructive){confirm="block"}}
                        Menu("Report profile"){
                            ForEach(["name","avatar","harassment","other"],id:\.self){reason in
                                Button(reason=="name" ? L10n.text("Inappropriate name"):reason=="avatar" ? L10n.text("Inappropriate avatar"):reason=="harassment" ? L10n.text("Harassment"):L10n.text("Other")){
                                    Task{await store.perform(accounts,"report",SocialPayload(target:profile.id,reason:reason),success:"Report submitted.")}
                                }
                            }
                        }
                    }label:{Image(systemName:"ellipsis.circle").font(.title2).frame(width:44,height:40)}
                        .accessibilityLabel("Player actions")
                }.tint(accent).disabled(store.working)
                }
                if !store.message.isEmpty{Text(L10n.notice(store.message)).font(.caption).foregroundStyle(.secondary)}
            }.confirmationDialog(confirm=="block" ? "Block this player?":"Remove this friend?",
                isPresented:Binding(get:{!confirm.isEmpty},set:{if !$0{confirm=""}}),titleVisibility:.visible){
                    Button(confirm=="block" ? L10n.text("Block player"):L10n.text("Remove friend"),role:.destructive){let action=confirm;confirm="";if !action.isEmpty{act(action)}}
                    Button("Cancel",role:.cancel){confirm=""}
                }.task(id:profile.id){await store.refresh(accounts)}
        }
    }
}

struct SocialBannerView:View{
    @AppStorage("MT.theme") private var theme="Classic"
    let notice:SocialNotice
    let accent:Color
    let open:()->Void
    let close:()->Void
    let respond:(Bool)->Void
    var body:some View{
        VStack(alignment:.leading,spacing:9){
            HStack(alignment:.top,spacing:9){
                Button(action:open){
                    HStack(spacing:9){
                        ProfileAvatar(symbol:notice.actor.avatar,jpeg:notice.actor.avatarJpeg,size:38,nickname:notice.actor.nickname,accountID:notice.actor.id)
                        VStack(alignment:.leading,spacing:3){
                            Text(notice.title).font(.subheadline.bold()).foregroundStyle(.white)
                            Text(L10n.text(notice.subtitle)).font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }
                }.buttonStyle(.plain)
                Button(action:close){Image(systemName:"xmark").font(.caption.bold()).frame(width:34,height:34)}
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Dismiss banner")
            }
            if notice.pending{
                HStack(spacing:8){
                    Spacer()
                    if SpectrumStyle.enabled{
                        Button{respond(false)}label:{SpectrumActionLabel(title:"Decline",icon:"xmark",accent:SpectrumStyle.accent(accent))}.buttonStyle(MenuMotionButtonStyle())
                        Button{respond(true)}label:{SpectrumActionLabel(title:notice.kind=="invite" ? "Join room":"Accept",icon:"checkmark",accent:SpectrumStyle.accent(accent),primary:true)}.buttonStyle(MenuMotionButtonStyle())
                    }else{
                        Button("Decline"){respond(false)}.buttonStyle(.bordered)
                        Button(notice.kind=="invite" ? L10n.text("Join room"):L10n.text("Accept")){respond(true)}.buttonStyle(.borderedProminent)
                    }
                }.font(.caption.bold()).tint(accent)
            }
        }.padding(12).background(SpectrumStyle.enabled ? SpectrumStyle.surface:(ThemeStyle.menu(theme).first ?? Color.black),in:RoundedRectangle(cornerRadius:SpectrumStyle.enabled ? 0:15))
            .overlay{RoundedRectangle(cornerRadius:SpectrumStyle.enabled ? 0:15).strokeBorder(accent.opacity(0.35),lineWidth:1)}
            .padding(.horizontal,18)
    }
}
