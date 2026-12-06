import SwiftUI
import PhotosUI
import UIKit

struct ProfileAvatar: View {
    let symbol: String
    var jpeg: String? = nil
    var size: CGFloat = 44
    var body: some View {
        let index=MultiplayerClient.avatars.firstIndex(of:symbol) ?? 0
        let hues:[Double]=[0.62,0.10,0.02,0.76,0.92,0.52]
        let tint=Color(hue:hues[index],saturation:0.72,brightness:0.90)
        ZStack {
            LinearGradient(colors:[tint,tint.opacity(0.35)],startPoint:.topLeading,endPoint:.bottomTrailing)
            if let jpeg,let data=Data(base64Encoded:jpeg),let image=UIImage(data:data){
                Image(uiImage:image).resizable().scaledToFill()
            }else{
                Image(systemName:symbol).font(.system(size:size*0.42,weight:.semibold)).foregroundStyle(.white)
            }
        }.frame(width:size,height:size).clipShape(Circle())
            .accessibilityHidden(true)
    }
}

struct ProfileView: View {
    @ObservedObject var accounts: AccountStore
    let game: Game
    @Environment(\.dismiss) private var dismiss
    @AppStorage("MT.theme") private var theme="Classic"
    @State private var flow=Flow.login
    @State private var username=""
    @State private var password=""
    @State private var nickname=""
    @State private var recoveryCode=""
    @State private var transferLocal=true
    @State private var editing=false
    @State private var editNickname=""
    @State private var chosenAvatar="music.note"
    @State private var chosenPhoto:String?
    @State private var photo:PhotosPickerItem?
    @State private var loadingImage=false
    @State private var editingRevision=1
    @State private var avatarError=""
    @State private var appearance=ProfileAppearance()
    @State private var palette=ThemeStyle.fallbackAdaptive
    @State private var securityExpanded=false
    @State private var security: SecurityAction?
    @State private var currentPassword=""
    @State private var newPassword=""
    @State private var confirmDelete=false
    private enum Flow:String,CaseIterable {case login="Sign In",register="Create Account",recover="Recover"}
    private enum SecurityAction:String {case password="Change password",codes="Replace recovery codes",delete="Delete account"}
    private var accent:Color {accounts.profile == nil ? ThemeStyle.accent(theme):activeAppearance.accent(palette)}
    private var savedAppearance:ProfileAppearance {ProfileAppearance.decode(accounts.profile?.appearance).simplified}
    private var activeAppearance:ProfileAppearance {editing ? appearance:savedAppearance}
    private var activeAvatar:String {editing ? chosenAvatar:accounts.profile?.avatar ?? "music.note"}
    private var activePhoto:String? {editing ? chosenPhoto:accounts.profile?.avatarJpeg}

    var body:some View {
        ScrollView{
            VStack(alignment:.leading,spacing:16){
                HStack{
                    Text(editing ? "Edit profile":"Profile").font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button {if editing{editing=false}else{dismiss()}} label:{Image(systemName:"chevron.left").font(.headline).frame(width:44,height:44)}
                        .buttonStyle(ProfileButton(theme:theme,primary:false)).accessibilityLabel("Close profile")
                }
                if let profile=accounts.profile {
                    if editing { editor }else{
                    overview(profile)
                    if let s=accounts.stats{stats(s)}
                    if !accounts.recoveryCodes.isEmpty{codes}
                    if !accounts.records.isEmpty{DisclosureGroup("Records"){records}.modifier(ProfileCard(theme:theme))}
                    if !accounts.matches.isEmpty{DisclosureGroup("Match history"){matches}.modifier(ProfileCard(theme:theme))}
                    DisclosureGroup("Account settings",isExpanded:$securityExpanded){securityCard}.modifier(ProfileCard(theme:theme))
                    }
                }else{entry}
                if accounts.offline{
                    Label("Offline",systemImage:"wifi.slash").font(.subheadline.bold()).foregroundStyle(accent)
                }
                if !accounts.status.isEmpty{Text(accounts.status).font(.subheadline).foregroundStyle(.secondary)}
                if accounts.busy || accounts.syncing {ProgressView().accessibilityLabel("Synchronizing")}
            }.padding(20).frame(maxWidth:580).frame(maxWidth:.infinity)
        }
        .background {
            if accounts.profile != nil {
                ProfileBackdrop(palette:palette,appearance:activeAppearance,seed:BackdropVariation.seed(accounts.profile?.id ?? "profile"))
            }else{
                LinearGradient(colors:ThemeStyle.menu(theme),startPoint:.topLeading,endPoint:.bottomTrailing).ignoresSafeArea()
            }
        }
        .environment(\.profileAccent,accounts.profile == nil ? nil:activeAppearance.accent(palette))
        .tint(accent)
        .task(id:activeAvatar+"|"+(activePhoto ?? "")){
            palette=ThemeStyle.profilePalette(symbol:activeAvatar,jpeg:activePhoto)
        }
        .preferredColorScheme(.dark)
        .onAppear{accounts.retry()}
        .onChange(of:accounts.profile?.revision){new in
            if editing,new == editingRevision+1,let current=accounts.profile,
               current.nickname==editNickname.trimmingCharacters(in:.whitespacesAndNewlines),
               current.avatar==chosenAvatar,current.avatarJpeg==chosenPhoto,
               ProfileAppearance.decode(current.appearance)==appearance {
                editing=false
            }
        }
        .onChange(of:accounts.owner){_ in password="";newPassword="";currentPassword="";editing=false;security=nil}
        .confirmationDialog("Delete this account and cloud progress?",isPresented:$confirmDelete,titleVisibility:.visible) {
            Button("Delete account",role:.destructive){submitSecurity(.delete)}
        } message:{Text("The files and progress stored locally on this iPhone stay available.")}
        .task(id:photo){
            guard let photo else{return}
            loadingImage=true;avatarError=""
            defer{loadingImage=false}
            do{
                guard let data=try await photo.loadTransferable(type:Data.self)else{throw CocoaError(.fileReadCorruptFile)}
                let value=try await Task.detached(priority:.utility){try AccountAvatarImage.encode(data)}.value
                guard !Task.isCancelled else{return}
                chosenPhoto=value
            }catch{if !Task.isCancelled{avatarError=error.localizedDescription}}
        }
    }

    private var entry:some View {
        VStack(alignment:.leading,spacing:13){
            HStack(spacing:6){
                ForEach(Flow.allCases,id:\.self){option in
                    Button(option.rawValue){
                        flow=option;password="";recoveryCode=""
                    }.buttonStyle(ProfileButton(theme:theme,primary:flow==option))
                }
            }
            TextField("Username",text:$username).textContentType(.username)
                .textInputAutocapitalization(.never).autocorrectionDisabled().modifier(ProfileField(theme:theme))
            if flow == .register{
                TextField("Display nickname",text:$nickname).textContentType(.nickname).modifier(ProfileField(theme:theme))
                Toggle("Import local progress",isOn:$transferLocal).tint(accent)
            }
            if flow == .recover {
                TextField("One-time recovery code",text:$recoveryCode).textInputAutocapitalization(.never)
                    .autocorrectionDisabled().modifier(ProfileField(theme:theme))
            }
            SecureField(flow == .recover ? "New password":"Password",text:$password)
                .textContentType(flow == .login ? .password:.newPassword).modifier(ProfileField(theme:theme))
            if flow != .login {Text("Use at least 12 characters.").font(.caption).foregroundStyle(.secondary)}
            Button(flow.rawValue){
                accounts.signIn(flow == .login ? "login":flow == .register ? "register":"recover",
                                username:username,password:password,nickname:nickname,code:recoveryCode,
                                transfer:transferLocal)
                password="";recoveryCode=""
            }.buttonStyle(ProfileButton(theme:theme,primary:true))
                .disabled(accounts.busy || username.isEmpty || password.isEmpty)
        }.modifier(ProfileCard(theme:theme))
    }

    private func overview(_ p:AccountProfile)->some View {
        VStack(spacing:9){
            ProfileAvatar(symbol:activeAvatar,jpeg:activePhoto,size:112)
                .padding(5).overlay{Circle().strokeBorder(activeAppearance.accent(palette).opacity(0.85),lineWidth:1.5)}
            Text(p.nickname).font(.custom("AvenirNext-Heavy",size:32)).lineLimit(1).minimumScaleFactor(0.6)
            Text("@"+p.username).font(.subheadline).foregroundStyle(activeAppearance.accent(palette))
            Text("Joined "+Date(timeIntervalSince1970:p.createdMs/1000).formatted(date:.abbreviated,time:.omitted))
                .font(.caption).foregroundStyle(.secondary)
            if !editing {
                Button {
                    editNickname=p.nickname;chosenAvatar=p.avatar;chosenPhoto=p.avatarJpeg;editingRevision=p.revision
                    appearance=savedAppearance;avatarError="";photo=nil;editing=true
                }label:{Label("Edit profile",systemImage:"pencil").padding(.horizontal,12)}
                    .buttonStyle(ProfileButton(theme:theme,primary:false))
            }
        }.frame(maxWidth:.infinity).padding(.vertical,15)
    }
    private var editor:some View{
        VStack(alignment:.leading,spacing:22){
            VStack(spacing:10){
                PhotosPicker(selection:$photo,matching:.images){
                    ZStack(alignment:.bottomTrailing){
                        ProfileAvatar(symbol:chosenAvatar,jpeg:chosenPhoto,size:112)
                            .padding(4).overlay{Circle().strokeBorder(accent,lineWidth:1.5)}
                        Image(systemName:"camera.fill").font(.system(size:15,weight:.semibold))
                            .foregroundStyle(.black).frame(width:34,height:34).background(accent,in:Circle())
                    }
                }.buttonStyle(.plain).accessibilityLabel("Change avatar")
                Text(editNickname.isEmpty ? "Your nickname":editNickname).font(.custom("AvenirNext-Heavy",size:28)).lineLimit(1)
                Text("Change avatar").font(.caption.bold()).foregroundStyle(accent)
                if loadingImage{ProgressView()}
                if !avatarError.isEmpty{Text(avatarError).font(.caption).foregroundStyle(.secondary)}
            }.frame(maxWidth:.infinity).padding(.vertical,8)
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:5),count:6),spacing:8){
                ForEach(MultiplayerClient.avatars,id:\.self){symbol in
                    Button{photo=nil;chosenAvatar=symbol;chosenPhoto=nil}label:{
                        ProfileAvatar(symbol:symbol,size:42).padding(2).overlay{
                            Circle().strokeBorder(symbol==chosenAvatar && chosenPhoto==nil ? accent:.clear,lineWidth:2)
                        }
                    }.buttonStyle(.plain).accessibilityLabel(symbol)
                }
            }
            VStack(alignment:.leading,spacing:8){
                Text("DISPLAY NAME").font(.caption.bold()).tracking(1).foregroundStyle(accent)
                TextField("Nickname",text:$editNickname).textContentType(.nickname).modifier(ProfileField(theme:theme))
            }
            ProfileAppearanceEditor(appearance:$appearance,palette:palette)
            if let current=accounts.profile,current.revision != editingRevision{
                Button("Use latest profile"){editNickname=current.nickname;chosenAvatar=current.avatar;chosenPhoto=current.avatarJpeg;editingRevision=current.revision;appearance=ProfileAppearance.decode(current.appearance).simplified}
                    .buttonStyle(ProfileButton(theme:theme,primary:false))
            }
            Button{
                accounts.saveProfile(nickname:editNickname,avatar:chosenAvatar,photo:chosenPhoto,revision:editingRevision,appearance:appearance)
            }label:{
                Text("Save changes").font(.headline).frame(maxWidth:.infinity).padding(15)
                    .foregroundStyle(.black).background(accent,in:RoundedRectangle(cornerRadius:12))
            }.buttonStyle(.plain).disabled(accounts.busy || loadingImage || editNickname.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
        }.disabled(accounts.busy)
    }
    private func stats(_ s:AccountStats)->some View{
        VStack(spacing:10){
            ProfileSummary(stats:s,accent:accent)
            DisclosureGroup("Detailed statistics"){
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:8){
                    metric("Completed",s.completed.formatted())
                    metric("Average accuracy",s.accuracy.formatted(.percent.precision(.fractionLength(1))))
                    metric("Best combo",s.bestCombo.formatted())
                }.padding(.top,8)
            }.modifier(ProfileCard(theme:theme))
        }
    }
    private func elapsed(_ seconds:Int)->String{
        let hours=seconds/3600,minutes=(seconds%3600)/60
        return hours>0 ? "\(hours) h \(minutes) min":minutes>0 ? "\(minutes) min":"\(seconds) s"
    }
    private func metric(_ label:String,_ value:String)->some View{
        VStack(alignment:.leading,spacing:3){
            Text(value).font(.title3.bold().monospacedDigit()).foregroundStyle(accent)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity,alignment:.leading).modifier(ProfileCard(theme:theme))
    }

    private var codes:some View{
        VStack(alignment:.leading,spacing:10){
            Text("Recovery codes").font(.headline)
            Text("Save these securely. Each code works once.").font(.subheadline).foregroundStyle(.secondary)
            ForEach(accounts.recoveryCodes,id:\.self){Text($0).font(.system(.caption,design:.monospaced)).textSelection(.enabled)}
            Button("Done"){accounts.recoveryCodes=[]}.buttonStyle(ProfileButton(theme:theme,primary:false))
        }.modifier(ProfileCard(theme:theme))
    }
    private var records:some View{
        let best=Dictionary(grouping:accounts.records,by:{"\($0.fingerprint)|\($0.engine)|\($0.difficulty)|\($0.chartKey)"})
            .values.compactMap{$0.max(by:{$0.score<$1.score})}.sorted{$0.score>$1.score}
        return VStack(alignment:.leading,spacing:10){
            Text("Records").font(.headline)
            ForEach(best.prefix(15)){r in
                HStack{
                    VStack(alignment:.leading,spacing:2){
                        let title=game.library.first(where:{$0.fingerprint==r.fingerprint})?.displayTitle
                        Text(title ?? "Track "+String(r.fingerprint.prefix(6))).lineLimit(1)
                        Text(r.engine+" · "+r.difficulty).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(r.score.formatted()).font(.subheadline.bold().monospacedDigit()).foregroundStyle(accent)
                }
            }
        }.modifier(ProfileCard(theme:theme))
    }
    private var matches:some View{
        VStack(alignment:.leading,spacing:10){
            Text("Match history").font(.headline)
            ForEach(accounts.matches.prefix(20)){m in
                HStack{
                    Text("#\(m.place)").font(.headline.monospacedDigit()).foregroundStyle(accent)
                    VStack(alignment:.leading,spacing:2){
                        Text(m.mode)
                        Text(m.difficulty+" · "+Date(timeIntervalSince1970:m.playedMs/1000).formatted(date:.abbreviated,time:.omitted))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(m.score.formatted()).font(.subheadline.bold().monospacedDigit())
                }
            }
        }.modifier(ProfileCard(theme:theme))
    }
    private var securityCard:some View{
        VStack(alignment:.leading,spacing:10){
            Text("Account security").font(.headline)
            if let security{
                Text(security.rawValue).font(.subheadline.bold())
                SecureField("Current password",text:$currentPassword).textContentType(.password).modifier(ProfileField(theme:theme))
                if security == .password {
                    SecureField("New password",text:$newPassword).textContentType(.newPassword).modifier(ProfileField(theme:theme))
                }
                HStack{
                    Button("Confirm"){
                        if security == .delete{confirmDelete=true}else{submitSecurity(security)}
                    }.buttonStyle(ProfileButton(theme:theme,primary:true)).disabled(currentPassword.isEmpty || accounts.busy)
                    Button("Cancel"){self.security=nil;currentPassword="";newPassword=""}
                        .buttonStyle(ProfileButton(theme:theme,primary:false))
                }
            }else{
                ForEach([SecurityAction.password,.codes,.delete],id:\.self){action in
                    Button(action.rawValue){security=action}.buttonStyle(ProfileButton(theme:theme,primary:false))
                }
                Button("Sign out",action:accounts.signOut).buttonStyle(ProfileButton(theme:theme,primary:false))
                    .disabled(accounts.busy)
            }
        }.modifier(ProfileCard(theme:theme))
    }
    private func submitSecurity(_ action:SecurityAction){
        accounts.secureAction(action == .password ? "password":action == .codes ? "codes":"delete",
                              password:currentPassword,newPassword:newPassword)
        currentPassword="";newPassword="";security=nil
    }
}

private struct ProfileCard: ViewModifier {
    let theme:String
    @Environment(\.profileAccent) private var profileAccent
    func body(content:Content)->some View{
        content.padding(14).frame(maxWidth:.infinity,alignment:.leading)
            .background(profileAccent == nil ? ThemeStyle.panel(theme):Color.black.opacity(0.32),in:RoundedRectangle(cornerRadius:13))
            .overlay{RoundedRectangle(cornerRadius:13).strokeBorder(.white.opacity(0.10))}
    }
}
private struct ProfileField: ViewModifier {
    let theme:String
    @Environment(\.profileAccent) private var profileAccent
    func body(content:Content)->some View{
        content.font(.body.weight(.medium)).padding(.horizontal,13).padding(.vertical,12)
            .background((profileAccent ?? ThemeStyle.accent(theme)).opacity(0.10),in:RoundedRectangle(cornerRadius:10))
            .overlay {RoundedRectangle(cornerRadius:10).strokeBorder((profileAccent ?? ThemeStyle.accent(theme)).opacity(0.26))}
    }
}
private struct ProfileButton: ButtonStyle {
    let theme:String
    let primary:Bool
    @Environment(\.profileAccent) private var profileAccent
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration:Configuration)->some View{
        let accent=profileAccent ?? ThemeStyle.accent(theme)
        configuration.label.font(.subheadline.weight(.semibold)).padding(.horizontal,12).padding(.vertical,8)
            .foregroundStyle(primary ? Color.black:accent)
            .background(primary ? accent:accent.opacity(0.13),
                        in:RoundedRectangle(cornerRadius:10))
            .opacity(!enabled ? 0.48:configuration.isPressed ? 0.76:1)
    }
}

private struct ProfileAccentKey:EnvironmentKey {static let defaultValue:Color?=nil}
private extension EnvironmentValues {
    var profileAccent:Color? {get{self[ProfileAccentKey.self]}set{self[ProfileAccentKey.self]=newValue}}
}
struct ProfileAppearance:Codable,Equatable {
    var primary:String?=nil
    var secondary:String?=nil
    var particleColor:String?=nil
    var preset="Classic"
    var density=0.35
    var speed=0.5
    var opacity=0.65
    var size=0.5
    static func decode(_ value:String?)->Self{
        guard let value,let data=value.data(using:.utf8),let decoded=try? JSONDecoder().decode(Self.self,from:data) else{return Self()}
        guard (BackdropVariation.presets+["Off"]).contains(decoded.preset),
              [decoded.density,decoded.speed,decoded.opacity,decoded.size].allSatisfy({$0.isFinite && (0...1).contains($0)}) else{return Self()}
        return decoded
    }
    var simplified:Self{
        var result=Self();result.primary=primary;result.secondary=secondary;result.preset=preset == "Off" ? "Off":"Classic";return result
    }
    var encoded:String{(try? JSONEncoder().encode(self)).flatMap{String(data:$0,encoding:.utf8)} ?? "{}"}
    static func color(_ hex:String?)->Color?{
        guard let hex,hex.count==7,hex.first=="#",let v=UInt32(hex.dropFirst(),radix:16)else{return nil}
        return Color(red:Double((v>>16)&255)/255,green:Double((v>>8)&255)/255,blue:Double(v&255)/255)
    }
    static func hex(_ color:Color)->String{
        var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0
        guard UIColor(color).getRed(&r,green:&g,blue:&b,alpha:&a) else{return "#A0B4FF"}
        return String(format:"#%02X%02X%02X",Int(max(0,min(1,r))*255),Int(max(0,min(1,g))*255),Int(max(0,min(1,b))*255))
    }
    func accent(_ palette:ThemeStyle.Palette)->Color{
        let source=Self.color(primary) ?? palette.accent
        var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0
        guard UIColor(source).getRed(&r,green:&g,blue:&b,alpha:&a) else{return .white}
        // Keep text and controls legible even for a manually selected near-black color.
        let luma=0.2126*r+0.7152*g+0.0722*b
        let mix=max(0,(0.68-luma)/max(0.01,1-luma))
        return Color(red:Double(r+(1-r)*mix),green:Double(g+(1-g)*mix),blue:Double(b+(1-b)*mix))
    }
}
private struct ProfileBackdrop:View {
    let palette:ThemeStyle.Palette
    let appearance:ProfileAppearance
    let seed:Int
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    @State private var started=Date()
    var body:some View {
        let accent=appearance.accent(palette)
        let second=ProfileAppearance.color(appearance.secondary) ?? palette.accentDeep
        ZStack{
            LinearGradient(colors:[ProfileAppearance.color(appearance.primary) ?? palette.accent,second,palette.screen],startPoint:.topLeading,endPoint:.bottomTrailing)
            Color.black.opacity(0.68)
            if appearance.preset != "Off" && appearance.density>0 && appearance.opacity>0 {
                TimelineView(.animation(minimumInterval:1.0/30,paused:reduced || phase != .active || appearance.speed==0)){timeline in
                    let time=reduced ? 0:max(0,timeline.date.timeIntervalSince(started))*appearance.speed*2
                    Canvas{ctx,size in
                        var layer=ctx
                        layer.opacity=appearance.opacity
                        let scale=0.55+appearance.size*0.9
                        let backdrop=TileBackdrop(clock:time,progress:0,combo:0,effect:nil,beatPulse:0,particleSeed:seed,
                            previewPreset:appearance.preset,previewTheme:"Classic",profileDensity:appearance.density,
                            profileTint:ProfileAppearance.color(appearance.particleColor) ?? accent,profileSize:scale)
                        backdrop.drawParticles(layer,size:size,time:time,theme:"Classic")
                    }
                }
            }
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}
private struct ProfileAppearanceEditor:View {
    @Binding var appearance:ProfileAppearance
    let palette:ThemeStyle.Palette
    @Environment(\.profileAccent) private var profileAccent
    private var accent:Color{profileAccent ?? palette.accent}
    private var automatic:Bool{appearance.primary==nil && appearance.secondary==nil}
    private let swatches=["#8BCBE7","#A98CF2","#ECA1C6","#9AD9AF","#EBC58B","#B6C5DA"]
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            Text("Appearance").font(.title3.bold())
            option("Adaptive","Colors from your avatar","wand.and.stars",automatic){
                appearance.primary=nil;appearance.secondary=nil
            }
            option("Custom colors","Choose your own palette","paintpalette",!automatic){
                appearance.primary=appearance.primary ?? ProfileAppearance.hex(palette.accent)
                appearance.secondary=appearance.secondary ?? ProfileAppearance.hex(palette.accentDeep)
            }
            if !automatic{
                HStack(spacing:8){
                    ForEach(swatches,id:\.self){hex in
                        Button{appearance.primary=hex;appearance.secondary=nil}label:{
                            Circle().fill(ProfileAppearance.color(hex) ?? .white).frame(width:33,height:33).padding(2)
                                .overlay{Circle().strokeBorder(appearance.primary==hex ? Color.white:.clear,lineWidth:2)}
                        }.buttonStyle(.plain).accessibilityLabel(hex)
                    }
                }.frame(maxWidth:.infinity)
                ColorPicker("Primary color",selection:Binding(get:{ProfileAppearance.color(appearance.primary) ?? palette.accent},set:{appearance.primary=ProfileAppearance.hex($0)}),supportsOpacity:false)
                    .padding(12).background(Color.black.opacity(0.22),in:RoundedRectangle(cornerRadius:10))
                ColorPicker("Secondary color",selection:Binding(get:{ProfileAppearance.color(appearance.secondary) ?? palette.accentDeep},set:{appearance.secondary=ProfileAppearance.hex($0)}),supportsOpacity:false)
                    .padding(12).background(Color.black.opacity(0.22),in:RoundedRectangle(cornerRadius:10))
            }
            Toggle(isOn:Binding(get:{appearance.preset != "Off"},set:{appearance.preset=$0 ? "Classic":"Off"})){
                Label("Background effects",systemImage:"sparkles").font(.subheadline.weight(.semibold))
            }.tint(accent).padding(13).background(Color.black.opacity(0.24),in:RoundedRectangle(cornerRadius:12))
        }
    }
    private func option(_ title:String,_ subtitle:String,_ icon:String,_ selected:Bool,action:@escaping ()->Void)->some View{
        Button(action:action){
            HStack(spacing:12){
                Image(systemName:icon).font(.title2).foregroundStyle(accent).frame(width:30)
                VStack(alignment:.leading,spacing:4){
                    Text(title).font(.headline).foregroundStyle(.white)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName:selected ? "checkmark.circle.fill":"circle").foregroundStyle(selected ? accent:Color.white.opacity(0.25))
            }.padding(14).background(Color.black.opacity(0.24),in:RoundedRectangle(cornerRadius:12))
                .overlay{RoundedRectangle(cornerRadius:12).strokeBorder(selected ? accent.opacity(0.85):Color.white.opacity(0.10))}
        }.buttonStyle(.plain)
    }
}
struct VisitorProfileView:View {
    @ObservedObject var accounts:AccountStore
    let member:MPMember
    @Environment(\.dismiss) private var dismiss
    @State private var profile:AccountProfile?
    @State private var stats:AccountStats?
    @State private var palette=ThemeStyle.fallbackAdaptive
    @State private var error=""
    var body:some View {
        let appearance=ProfileAppearance.decode(profile?.appearance).simplified
        ScrollView{
            VStack(spacing:15){
                HStack{
                    Button{dismiss()}label:{Image(systemName:"chevron.left").frame(width:44,height:44)}.buttonStyle(.plain)
                    Spacer()
                    Text("PLAYER PROFILE").font(.caption.bold()).tracking(2)
                    Spacer()
                    Color.clear.frame(width:44,height:44)
                }
                ProfileAvatar(symbol:profile?.avatar ?? member.avatar,jpeg:profile == nil ? member.avatarJpeg:profile?.avatarJpeg,size:112)
                    .padding(5).overlay{Circle().strokeBorder(appearance.accent(palette),lineWidth:1.5)}
                Text(profile?.nickname ?? member.name).font(.custom("AvenirNext-Heavy",size:32))
                if let profile {
                    Text("@"+profile.username).foregroundStyle(appearance.accent(palette))
                    Text("Joined "+Date(timeIntervalSince1970:profile.createdMs/1000).formatted(date:.abbreviated,time:.omitted)).font(.caption).foregroundStyle(.secondary)
                    if let stats{ProfileSummary(stats:stats,accent:appearance.accent(palette)).padding(.top,15)}
                }else if error.isEmpty{ProgressView()}else{Text(error).font(.caption).foregroundStyle(.secondary)}
            }.padding(20).frame(maxWidth:580).frame(maxWidth:.infinity)
        }.background{ProfileBackdrop(palette:palette,appearance:appearance,seed:BackdropVariation.seed(member.id))}
            .preferredColorScheme(.dark)
            .tint(appearance.accent(palette))
            .task(id:member.id){
                palette=ThemeStyle.profilePalette(symbol:member.avatar,jpeg:member.avatarJpeg)
                do{
                    let loaded=try await accounts.visitorProfile(member.id)
                    guard !Task.isCancelled else{return}
                    profile=loaded.profile;stats=loaded.stats;palette=ThemeStyle.profilePalette(symbol:loaded.profile.avatar,jpeg:loaded.profile.avatarJpeg)
                }catch{if !Task.isCancelled{self.error="Profile unavailable. Try again later."}}
            }
    }
}

private struct ProfileSummary:View {
    let stats:AccountStats
    let accent:Color
    private var time:String{
        stats.seconds>=3600 ? String(format:"%.1f h",Double(stats.seconds)/3600):"\(stats.seconds/60) min"
    }
    var body:some View {
        HStack(spacing:8){
            cell("clock",time,"Play time")
            cell("music.note",stats.played.formatted(),"Played")
            cell("trophy",stats.wins.formatted(),"Online wins")
        }
    }
    private func cell(_ icon:String,_ value:String,_ title:String)->some View {
        VStack(spacing:7){
            Image(systemName:icon).font(.headline).foregroundStyle(accent)
            Text(value).font(.title3.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
            Text(title).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
        }.padding(.vertical,14).frame(maxWidth:.infinity)
         .background(Color.black.opacity(0.32),in:RoundedRectangle(cornerRadius:13))
         .overlay{RoundedRectangle(cornerRadius:13).strokeBorder(.white.opacity(0.10))}
    }
}
