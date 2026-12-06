import SwiftUI
import PhotosUI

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
        }.frame(width:size,height:size).clipShape(RoundedRectangle(cornerRadius:size*0.30))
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
    @State private var security: SecurityAction?
    @State private var currentPassword=""
    @State private var newPassword=""
    @State private var confirmDelete=false
    private enum Flow:String,CaseIterable {case login="Sign In",register="Create Account",recover="Recover"}
    private enum SecurityAction:String {case password="Change password",codes="Replace recovery codes",delete="Delete account"}
    private var accent:Color {ThemeStyle.accent(theme)}

    var body:some View {
        ScrollView{
            VStack(alignment:.leading,spacing:16){
                HStack{
                    Text("Profile").font(.system(.largeTitle,design:.rounded).weight(.heavy))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button {dismiss()} label:{Image(systemName:"xmark").font(.headline).frame(width:44,height:44)}
                        .buttonStyle(ProfileButton(theme:theme,primary:false)).accessibilityLabel("Close profile")
                }
                if let profile=accounts.profile {
                    overview(profile)
                    if editing { editor }
                    if let s=accounts.stats{stats(s)}
                    if !accounts.recoveryCodes.isEmpty{codes}
                    if !accounts.records.isEmpty{records}
                    if !accounts.matches.isEmpty{matches}
                    securityCard
                }else{entry}
                if accounts.offline{
                    Label("Offline",systemImage:"wifi.slash").font(.subheadline.bold()).foregroundStyle(accent)
                }
                if !accounts.status.isEmpty{Text(accounts.status).font(.subheadline).foregroundStyle(.secondary)}
                if accounts.busy || accounts.syncing {ProgressView().accessibilityLabel("Synchronizing")}
            }.padding(20).frame(maxWidth:580).frame(maxWidth:.infinity)
        }
        .background(LinearGradient(colors:ThemeStyle.menu(theme),startPoint:.topLeading,endPoint:.bottomTrailing).ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear{accounts.retry()}
        .onChange(of:accounts.profile?.revision){new in
            if editing,new == editingRevision+1,accounts.profile?.nickname==editNickname.trimmingCharacters(in:.whitespacesAndNewlines) {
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
        HStack(spacing:14){
            ProfileAvatar(symbol:p.avatar,jpeg:p.avatarJpeg,size:74)
            VStack(alignment:.leading,spacing:3){
                Text(p.nickname).font(.title2.bold()).lineLimit(1)
                Text("@"+p.username).font(.subheadline.monospaced()).foregroundStyle(accent)
                Text("Joined "+Date(timeIntervalSince1970:p.createdMs/1000).formatted(date:.abbreviated,time:.omitted))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength:4)
            Button {
                editNickname=p.nickname;chosenAvatar=p.avatar;chosenPhoto=p.avatarJpeg;editingRevision=p.revision
                avatarError="";editing.toggle()
            }label:{Image(systemName:"pencil").frame(width:44,height:44)}
                .buttonStyle(ProfileButton(theme:theme,primary:false)).accessibilityLabel("Edit profile")
        }.modifier(ProfileCard(theme:theme))
    }
    private var editor:some View{
        VStack(alignment:.leading,spacing:12){
            Text("Edit profile").font(.headline)
            TextField("Display nickname",text:$editNickname).textContentType(.nickname).modifier(ProfileField(theme:theme))
            LazyVGrid(columns:[GridItem(.adaptive(minimum:48))],spacing:9){
                ForEach(MultiplayerClient.avatars,id:\.self){symbol in
                    Button{chosenAvatar=symbol;chosenPhoto=nil}label:{
                        ProfileAvatar(symbol:symbol).overlay {
                            RoundedRectangle(cornerRadius:13).strokeBorder(symbol==chosenAvatar && chosenPhoto==nil ? accent:.clear,lineWidth:2)
                        }
                    }.buttonStyle(.plain).accessibilityLabel(symbol)
                }
            }
            HStack{
                if isCustomAvatar{ProfileAvatar(symbol:chosenAvatar,jpeg:chosenPhoto)}
                PhotosPicker(selection:$photo,matching:.images){
                    Label("Choose photo",systemImage:"photo")
                }.buttonStyle(ProfileButton(theme:theme,primary:false))
                if loadingImage{ProgressView()}
            }
            if !avatarError.isEmpty{Text(avatarError).font(.caption).foregroundStyle(.secondary)}
            HStack{
                Button("Save profile"){
                    accounts.saveProfile(nickname:editNickname,avatar:chosenAvatar,photo:chosenPhoto,revision:editingRevision)
                }.buttonStyle(ProfileButton(theme:theme,primary:true)).disabled(accounts.busy || loadingImage || editNickname.isEmpty)
                Button("Cancel"){editing=false}.buttonStyle(ProfileButton(theme:theme,primary:false))
                if let current=accounts.profile,current.revision != editingRevision{
                    Button("Use latest"){editNickname=current.nickname;chosenAvatar=current.avatar;chosenPhoto=current.avatarJpeg;editingRevision=current.revision}
                        .buttonStyle(ProfileButton(theme:theme,primary:false))
                }
            }
        }.modifier(ProfileCard(theme:theme))
    }
    private var isCustomAvatar:Bool {chosenPhoto != nil}
    private func stats(_ s:AccountStats)->some View{
        LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:8){
            metric("Played",s.played.formatted());metric("Completed",s.completed.formatted())
            metric("Multiplayer wins",s.wins.formatted())
            metric("Average accuracy",s.accuracy.formatted(.percent.precision(.fractionLength(1))))
            metric("Best combo",s.bestCombo.formatted())
            metric("Time played",elapsed(s.seconds))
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
    func body(content:Content)->some View{
        content.padding(14).frame(maxWidth:.infinity,alignment:.leading)
            .background(ThemeStyle.panel(theme),in:RoundedRectangle(cornerRadius:15))
    }
}
private struct ProfileField: ViewModifier {
    let theme:String
    func body(content:Content)->some View{
        content.font(.body.weight(.medium)).padding(.horizontal,13).padding(.vertical,12)
            .background(ThemeStyle.accent(theme).opacity(0.10),in:RoundedRectangle(cornerRadius:10))
            .overlay {RoundedRectangle(cornerRadius:10).strokeBorder(ThemeStyle.accent(theme).opacity(0.26))}
    }
}
private struct ProfileButton: ButtonStyle {
    let theme:String
    let primary:Bool
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration:Configuration)->some View{
        configuration.label.font(.subheadline.weight(.semibold)).padding(.horizontal,12).padding(.vertical,8)
            .foregroundStyle(primary ? Color.black:ThemeStyle.accent(theme))
            .background(primary ? ThemeStyle.accent(theme):ThemeStyle.accent(theme).opacity(0.13),
                        in:RoundedRectangle(cornerRadius:10))
            .opacity(!enabled ? 0.48:configuration.isPressed ? 0.76:1)
    }
}
