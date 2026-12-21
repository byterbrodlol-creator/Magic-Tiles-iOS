import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit

private struct ProfileFriendsButtonStyle:ButtonStyle{
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration:Configuration)->some View{
        configuration.label
            .opacity(enabled ? (configuration.isPressed ? 0.84:1):0.48)
            .scaleEffect(configuration.isPressed && !reduced ? 0.975:1)
            .animation(reduced ? .easeOut(duration:0.10):ProfileMotion.pressAnimation(configuration.isPressed),value:configuration.isPressed)
            .contentShape(Rectangle())
    }
}
// Separate from the outer profile hero anchor: the photo morph uses the actual
// circular image bounds, not its padded ring or the profile opening animation.
struct ProfileView: View {
    @ObservedObject var accounts: AccountStore
    let game: Game
    var closeProfile:(()->Void)?=nil
    var transitionInProgress=false
    var initialPalette:ThemeStyle.Palette?=nil
    var entranceProgress:Double?=nil
    var heroInFlight=false
    var openFriends:(()->Void)?=nil
    var publicPreview=false
    @State private var privateControls=false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var viewingAvatar=false
    @State private var avatarPhotoFrame:CGRect = .zero
    @State private var avatarPhotoStart:CGRect = .zero
    @State private var cardEffect = ProfileCardEffect.inherit
    private var savedEffect: ProfileCardEffect {
        guard let id = accounts.profile?.id else { return .inherit }
        return .saved(id)
    }
    private func setEditing(_ value:Bool){
        if value { cardEffect = savedEffect }
        withAnimation(reduced ? nil:.easeInOut(duration:0.27)){editing=value}
    }
    private func showAvatar(_ value:Bool){
        if SpectrumStyle.enabled{
            if value{avatarPhotoStart=avatarPhotoFrame}
            var transaction=Transaction(animation:nil)
            transaction.disablesAnimations=true
            withTransaction(transaction){viewingAvatar=value}
        }else{
            withAnimation(reduced ? nil:.easeInOut(duration:0.24)){viewingAvatar=value}
        }
    }
    @Environment(\.dismiss) private var dismiss
    @AppStorage("MT.theme") private var theme="Classic"
    @State private var flow=Flow.login
    @State private var username=""
    @State private var password=""
    @State private var nickname=""
    @State private var recoveryCode=""
    @State private var transferLocal=true
    @State private var editing=false
    @State private var editUsername=""
    @State private var editNickname=""
    @State private var chosenAvatar="music.note"
    @State private var chosenPhoto:String?
    @State private var photo:PhotosPickerItem?
    @State private var cropSource:AvatarCropSource?
    @State private var loadingImage=false
    @State private var editingRevision=1
    @State private var avatarError=""
    @State private var appearance=ProfileAppearance()
    @State private var updatedPalette:ThemeStyle.Palette?
    private var palette:ThemeStyle.Palette{updatedPalette ?? initialPalette ?? ThemeStyle.fallbackAdaptive}
    @State private var securityExpanded=false
    @State private var securityPage=false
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

    // Keep individual SwiftUI result builders and modifier chains small.
    // The full profile is still one scroll view with the original presentation and state.
    private var profileHeader:some View {
        HStack{
        Button {
        if editing{photo=nil;setEditing(false)}else if let closeProfile{closeProfile()}else{dismiss()}
        } label:{Image(systemName:"chevron.left").font(.headline).frame(width:44,height:44)}
        .buttonStyle(RippleButtonStyle(radius:12,color:accent)).accessibilityLabel(editing ? L10n.text("Cancel editing"):L10n.text("Close profile"))
        .disabled(editing && accounts.busy)
        if SpectrumStyle.enabled && accounts.profile != nil && !editing{
        VStack(alignment:.leading,spacing:5){
        Text("MAGIC TILES / SPECTRUM").font(.caption2.bold()).tracking(1).foregroundStyle(.secondary)
        Text(publicPreview && !privateControls ? L10n.text("PUBLIC PROFILE"):L10n.text("PROFILE")).font(L10n.font("AvenirNext-Heavy", size: 25)).italic().accessibilityAddTraits(.isHeader)
        }
        Spacer(minLength:0)
        }else{
        Spacer()
        Text(editing ? L10n.text("Edit profile"):accounts.profile == nil && SpectrumStyle.enabled ? L10n.text("ACCOUNT"):publicPreview && !privateControls ? L10n.text("Public profile"):L10n.text("Profile")).font(.title2.bold())
        .accessibilityAddTraits(.isHeader)
        Spacer()
        Color.clear.frame(width:44,height:44).accessibilityHidden(true)
        }
        }.modifier(ProfileArrival())
    }
    @ViewBuilder private func profileStatistics(_ profile:AccountProfile)->some View {
        if publicPreview && !privateControls {
            overview(profile)
        } else {
            overview(profile).weeklyBanner()
        }
        if let s=accounts.stats{
        if publicPreview && !privateControls{ProfileSummary(stats:s,accent:accent)}else{stats(s)}
        }
    }
    @ViewBuilder private var profilePublicControls:some View {
        if publicPreview && !privateControls{
        if SpectrumStyle.enabled{
        Button{withAnimation(reduced ? nil:.easeOut(duration:0.2)){privateControls=true}}label:{accountRow("Manage account",symbol:"lock")}
        .buttonStyle(MenuMotionButtonStyle()).modifier(ProfileArrival(delay:0.42,x:0,y:8))
        Text("View as others · account controls are private").font(.caption).foregroundStyle(.secondary)
        }else{
        Text("View as others · account controls are private").font(.caption).foregroundStyle(.secondary)
        Button{withAnimation(reduced ? nil:.easeOut(duration:0.2)){privateControls=true}}label:{Label("Manage account",systemImage:"lock").font(.headline)}.buttonStyle(ProfileButton(theme:theme,primary:false))
        }
        }
    }
    @ViewBuilder private var profilePrivateControls:some View {
        if !publicPreview || privateControls{
        if let openFriends{
        if SpectrumStyle.enabled{
            Button(action:openFriends){accountRow("Friends",symbol:"person.2.fill")}
                .buttonStyle(MenuMotionButtonStyle()).modifier(ProfileArrival(delay:0.42,x:0,y:8))
        }else{
            Button(action:openFriends){HStack{Label("Friends",systemImage:"person.2.fill").font(.headline);Spacer();Image(systemName:"chevron.right").font(.caption)}}
                .foregroundStyle(accent).modifier(ProfileCard(theme:theme))
                .buttonStyle(ProfileFriendsButtonStyle()).modifier(ProfileArrival(delay:0.42,x:0,y:8))
        }
        }
        if !accounts.recoveryCodes.isEmpty && !SpectrumStyle.enabled{codes.modifier(ProfileArrival(delay:0.10))}
        if !accounts.records.isEmpty{profileDisclosure("Records",symbol:"chart.bar"){ProfileRecords(records:accounts.records,titles:libraryTitles,accent:accent,theme:theme)}.modifier(ProfileArrival(delay:0.47,x:0,y:0,pop:true))}
        if !accounts.matches.isEmpty{profileDisclosure("Match history",symbol:"trophy.fill"){ProfileMatchHistory(matches:accounts.matches,accent:accent,theme:theme)}.modifier(ProfileArrival(delay:0.51,x:0,y:0,pop:true))}
        if SpectrumStyle.enabled{
        Button{
        openSecurityPage()
        }label:{accountRow("Account settings",detail:"Password and recovery codes",symbol:"lock")}
        .buttonStyle(MenuMotionButtonStyle())
        .modifier(ProfileArrival(delay:0.55,x:0,y:0,pop:true))
        }else{
        DisclosureGroup("Account settings",isExpanded:$securityExpanded){securityCard}.modifier(ProfileCard(theme:theme)).modifier(ProfileArrival(delay:0.55,x:0,y:0,pop:true))
        }
        if publicPreview{
            if SpectrumStyle.enabled{
                Button{withAnimation(reduced ? nil:.easeOut(duration:0.22)){privateControls=false}}label:{accountRow("Back to public preview",symbol:"chevron.left")}
                    .buttonStyle(MenuMotionButtonStyle())
            }else{Button("Back to public preview"){privateControls=false}.buttonStyle(ProfileButton(theme:theme,primary:false))}
        }
        }
    }
    @ViewBuilder private var profileStatus:some View {
        if accounts.offline{
        Label("Offline",systemImage:"wifi.slash").font(.subheadline.bold()).foregroundStyle(accent)
        }
        if !accounts.status.isEmpty{Text(L10n.notice(accounts.status)).font(.subheadline).foregroundStyle(.secondary)}
        // Background synchronization must not insert/remove a spinner in the layout.
        ProgressView().accessibilityLabel("Account request in progress")
        .opacity(accounts.busy ? 1:0).accessibilityHidden(!accounts.busy)
    }
    private func profileOverview(_ profile:AccountProfile)->some View {
        VStack(alignment:.leading,spacing:16){
            profileStatistics(profile)
            if !publicPreview || privateControls { WeeklyPersonal() }
            profilePublicControls
            profilePrivateControls
        }.transition(.offset(x:-18,y:0).combined(with:.opacity))
    }
    @ViewBuilder private var profileContent:some View {
        if let profile=accounts.profile{
            if editing{editor.transition(.offset(x:18,y:0).combined(with:.opacity))}
            else{profileOverview(profile)}
        }else{
            profileGuest
            entry.modifier(ProfileArrival(delay:0.04))
        }
    }
    private var profileGuest: some View {
        HStack {
            Text(L10n.text("Weekly music statistics")).font(.headline)
            Spacer()
            ProfileAvatar(symbol: "music.note", size: 52).weeklyFace()
        }.padding(16).background(SpectrumStyle.surface).weeklyBanner()
    }
    @ViewBuilder private var profileScroll:some View {
        if SpectrumStyle.enabled{
            VStack(spacing:0){
                profileHeader.padding(.horizontal,20).padding(.vertical,8)
                    .frame(maxWidth:580).frame(maxWidth:.infinity)
                    .background(SpectrumStyle.base)
                ScrollView{
                    VStack(alignment:.leading,spacing:16){
                        profileContent
                        profileStatus
                    }.padding(20).frame(maxWidth:580).frame(maxWidth:.infinity)
                }.clipped()
            }
        }else{
            ScrollView{
                VStack(alignment:.leading,spacing:16){
                    profileHeader
                    profileContent
                    profileStatus
                }.padding(20).frame(maxWidth:580).frame(maxWidth:.infinity)
            }
        }
    }
    @ViewBuilder private var profileBackground:some View {
        if accounts.profile != nil {
        ProfileBackdrop(palette:palette,appearance:activeAppearance,seed:BackdropVariation.seed(accounts.profile?.id ?? "profile"),
                        motionPaused:viewingAvatar,stars:(editing ? cardEffect : savedEffect) == .both)
        }else{
        if SpectrumStyle.enabled{SpectrumStyle.base.ignoresSafeArea()}
        else{ZStack{
        Color.black
        LinearGradient(colors:ThemeStyle.menu(theme),startPoint:.topLeading,endPoint:.bottomTrailing)
        }.ignoresSafeArea()}
        }
    }
    @ViewBuilder private var profileOverlays:some View {
        if securityPage,let profile=accounts.profile,SpectrumStyle.enabled{
        spectrumSecurityPage(profile)
        .transition(reduced ? .identity:.spectrumPageSweep(accent:SpectrumStyle.accent(accent))).zIndex(9)
        }
        if viewingAvatar,let profile=accounts.profile{
        if SpectrumStyle.enabled{
            SpectrumAvatarPhotoViewer(symbol:profile.avatar,jpeg:profile.avatarJpeg,nickname:profile.nickname,username:profile.username,
                accountID:profile.id,accent:SpectrumStyle.accent(accent),source:avatarPhotoStart,close:{showAvatar(false)})
                .transition(.identity).zIndex(10)
        }else{
            AvatarPhotoViewer(symbol:profile.avatar,jpeg:profile.avatarJpeg,nickname:profile.nickname,accountID:profile.id,close:{showAvatar(false)})
                .transition(reduced ? .identity:.opacity).zIndex(10)
        }
        }
    }
    private var profileSurface:some View {
        profileScroll
            .background{profileBackground}
            .weeklyReveal(profile: accounts.profile, enabled: !editing && (!publicPreview || privateControls))
            .environment(\.weeklyProfilePalette, palette)
            .accessibilityHidden(viewingAvatar || securityPage)
            .allowsHitTesting(!viewingAvatar && !securityPage)
            .onPreferenceChange(AvatarPhotoSourceKey.self){if !viewingAvatar{avatarPhotoFrame=$0}}
            .overlay{profileOverlays}
        .environment(\.profileSharedProgress,entranceProgress)
        .environment(\.profileAccent,accounts.profile == nil ? nil:activeAppearance.accent(palette))
        .tint(accent)
    }
    private var paletteTaskID:String {
        let owner=accounts.profile?.id ?? ""
        let photoKey=activePhoto ?? ""
        return [owner,activeAvatar,photoKey,String(editing)].joined(separator:"|")
    }
    @MainActor private func refreshProfilePalette(){
        let next:ThemeStyle.Palette?
        if initialPalette != nil && !editing{next=nil}
        else{next=ThemeStyle.profilePalette(symbol:activeAvatar,jpeg:activePhoto,accountID:accounts.profile?.id)}
        var transaction=Transaction(animation:nil)
        transaction.disablesAnimations=true
        withTransaction(transaction){updatedPalette=next}
    }
    private var profileLifecycle:some View {
        profileSurface
            .task(id:paletteTaskID){await refreshProfilePalette()}
        .preferredColorScheme(.dark)
        .task {
            // Let the first transition render before starting cloud synchronization.
            try? await Task.sleep(nanoseconds:650_000_000)
            guard !Task.isCancelled else{return}
            accounts.retry()
        }
        .onChange(of:accounts.profile?.revision){new in
            if editing,new == editingRevision+1,let current=accounts.profile,
               current.username==editUsername.trimmingCharacters(in:.whitespacesAndNewlines).lowercased(),
               current.nickname==editNickname.trimmingCharacters(in:.whitespacesAndNewlines),
               current.avatar==chosenAvatar,current.avatarJpeg==chosenPhoto,
               ProfileAppearance.decode(current.appearance)==appearance {
                setEditing(false)
            }
        }
        .onChange(of:accounts.owner){_ in password="";newPassword="";currentPassword="";editing=false;security=nil;securityPage=false}
    }
    private var profilePresentations:some View {
        profileLifecycle
        .fullScreenCover(isPresented:Binding(get:{SpectrumStyle.enabled && !accounts.recoveryCodes.isEmpty},set:{_ in})){
            SpectrumRecoveryCodesScreen(codes:accounts.recoveryCodes,username:accounts.profile?.username ?? "",accent:SpectrumStyle.accent(accent),created:flow == .register && !securityPage){
                accounts.recoveryCodes=[]
            }.interactiveDismissDisabled(true)
        }
        .confirmationDialog("Delete this account and cloud progress?",isPresented:$confirmDelete,titleVisibility:.visible) {
            Button("Delete account",role:.destructive){submitSecurity(.delete)}
        } message:{Text("The files and progress stored locally on this iPhone stay available.")}
        .sheet(item:$cropSource,onDismiss:{photo=nil}){source in
            AvatarCropEditor(image:source.image,accent:accent){value in
                chosenPhoto=value
            }
        }
    }
    var body:some View {
        profilePresentations
        .modifier(FirstExperienceSpotlight(accent:SpectrumStyle.accent(accent)))
        .task(id:photo){
            guard let photo else{return}
            loadingImage=true;avatarError=""
            defer{loadingImage=false}
            do{
                guard let data=try await photo.loadTransferable(type:Data.self)else{throw CocoaError(.fileReadCorruptFile)}
                let image=try await Task.detached(priority:.utility){try AccountAvatarImage.cropSource(data)}.value
                guard !Task.isCancelled,editing else{return}
                cropSource=AvatarCropSource(image:image)
            }catch{if !Task.isCancelled{avatarError=error.localizedDescription}}
        }
    }

    @ViewBuilder private var entry:some View {
        if SpectrumStyle.enabled{spectrumEntry}else{legacyEntry}
    }
    private var spectrumEntry:some View{
        let ink=SpectrumStyle.accent(accent)
        return VStack(alignment:.leading,spacing:12){
            SpectrumSegments(labels:Flow.allCases.map(\.rawValue),icons:[],selected:Flow.allCases.firstIndex(of:flow) ?? 0,accent:ink,height:52){i in
                withAnimation(reduced ? nil:.easeOut(duration:0.22)){flow=Flow.allCases[i];password="";recoveryCode=""}
            }.disabled(accounts.busy)
            accountField("Username",symbol:"person"){
                TextField("Username",text:$username).textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            if flow == .register{
                accountField("Display nickname",symbol:"person"){
                    TextField("Display nickname",text:$nickname).textContentType(.nickname)
                }.transition(.opacity.combined(with:.offset(y:6)))
                Toggle("Import local progress",isOn:$transferLocal).toggleStyle(SpectrumToggleStyle(accent:ink))
                    .padding(.horizontal,12).background(SpectrumStyle.surface)
            }
            if flow == .recover{
                accountField("One-time recovery code",symbol:"key"){
                    TextField("One-time recovery code",text:$recoveryCode).textInputAutocapitalization(.never).autocorrectionDisabled()
                }.transition(.opacity.combined(with:.offset(y:6)))
            }
            accountField(flow == .recover ? "New password":"Password",symbol:"lock"){
                SecureField(flow == .recover ? L10n.text("New password"):L10n.text("Password"),text:$password)
                    .textContentType(flow == .login ? .password:.newPassword)
            }
            if flow != .login{Text("Use at least 12 characters.").font(.caption).foregroundStyle(.secondary)}
            let disabled=accounts.busy || username.isEmpty || password.isEmpty
            Button{
                accounts.signIn(flow == .login ? "login":flow == .register ? "register":"recover",
                                username:username,password:password,nickname:nickname,code:recoveryCode,transfer:transferLocal)
                password="";recoveryCode=""
            }label:{
                HStack{
                    Text(L10n.text(flow.rawValue).uppercased()).font(.headline.weight(.heavy)).italic()
                    Spacer()
                    if accounts.busy{ProgressView().tint(SpectrumStyle.ink(ink))}
                    else{SpectrumIcon(symbol:"arrow.right",size:20)}
                }.foregroundStyle(SpectrumStyle.ink(ink)).padding(.horizontal,14).frame(height:52)
                    .background{SpectrumSlant(left:0,right:0.15).fill(ink)}
            }.buttonStyle(MenuMotionButtonStyle()).disabled(disabled).opacity(disabled && !accounts.busy ? 0.4:1)
        }
    }
    private func accountField<Content:View>(_ title:String,symbol:String,@ViewBuilder content:()->Content)->some View{
        VStack(alignment:.leading,spacing:5){
            Text(title.uppercased()).font(.caption2.bold()).tracking(0.7).foregroundStyle(.secondary)
            HStack(spacing:10){
                SpectrumIcon(symbol:symbol,size:17).foregroundStyle(.secondary).accessibilityHidden(true)
                content().font(.subheadline).frame(minHeight:34)
            }
        }.padding(12).background(SpectrumStyle.surface)
    }
    private var legacyEntry:some View {
        VStack(alignment:.leading,spacing:13){
            HStack(spacing:6){
                ForEach(Flow.allCases,id:\.self){option in
                    Button(L10n.text(option.rawValue)){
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
            SecureField(flow == .recover ? L10n.text("New password"):L10n.text("Password"),text:$password)
                .textContentType(flow == .login ? .password:.newPassword).modifier(ProfileField(theme:theme))
            if flow != .login {Text("Use at least 12 characters.").font(.caption).foregroundStyle(.secondary)}
            Button(L10n.text(flow.rawValue)){
                accounts.signIn(flow == .login ? "login":flow == .register ? "register":"recover",
                                username:username,password:password,nickname:nickname,code:recoveryCode,
                                transfer:transferLocal)
                password="";recoveryCode=""
            }.buttonStyle(ProfileButton(theme:theme,primary:true))
                .disabled(accounts.busy || username.isEmpty || password.isEmpty)
        }.modifier(ProfileCard(theme:theme))
    }

    @ViewBuilder private func overview(_ p:AccountProfile)->some View {
        if SpectrumStyle.enabled{editorialOverview(p)}else{legacyOverview(p)}
    }
    private func editorialOverview(_ p:AccountProfile)->some View{
        let ink=SpectrumStyle.accent(activeAppearance.accent(palette))
        let phase=reduced ? 1:(entranceProgress ?? 1)
        return VStack(alignment:.leading,spacing:10){
            HStack(alignment:.center,spacing:12){
                VStack(alignment:.leading,spacing:5){
                    ProfileGlyphReveal(value:p.nickname,font:.custom("AvenirNext-Heavy",size:40).italic(),ink:.white,lineHeight:48,
                                       progress:phase,delay:0.09,leading:true)
                    ProfileGlyphReveal(value:"@"+p.username,font:.subheadline,ink:ink,lineHeight:23,
                                       progress:phase,delay:0.19,leading:true)
                    ViewThatFits(in:.horizontal){
                        ProfileJoinedDate(date:Date(timeIntervalSince1970:p.createdMs/1000),progress:phase)
                        Text(L10n.format("Joined %@", Date(timeIntervalSince1970:p.createdMs/1000).formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: L10n.locale))))
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    }
                    if !editing{
                        Button{
                            editUsername=p.username;editNickname=p.nickname;chosenAvatar=p.avatar;chosenPhoto=p.avatarJpeg;editingRevision=p.revision
                            appearance=savedAppearance;avatarError="";photo=nil;setEditing(true)
                        }label:{
                            Label("EDIT PROFILE",systemImage:"pencil").font(.caption.weight(.heavy)).italic()
                                .foregroundStyle(SpectrumStyle.ink(ink)).padding(.horizontal,13).frame(minHeight:44)
                                .background{SpectrumSlant(left:0,right:0.13).fill(ink)}
                        }.buttonStyle(MenuMotionButtonStyle())
                            .modifier(ProfileArrival(delay:0.24,x:-24,y:0))
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).layoutPriority(1)
                Button{showAvatar(true)}label:{
                    ProfileAvatar(symbol:activeAvatar,jpeg:activePhoto,size:112,nickname:p.nickname,accountID:p.id)
                        .avatarPhotoSource()
                        .background(GeometryReader{geo in Color.clear.preference(key:ProfileDestinationKey.self,value:geo.frame(in:.global))})
                        .padding(5).background{ProfileAvatarRing(accent:activeAppearance.accent(palette),progress:phase)}
                        .weeklyFace()
                        .opacity(heroInFlight || viewingAvatar ? 0:1)
                }.buttonStyle(RippleButtonStyle(radius:61,color:accent)).accessibilityLabel("View avatar")
            }
            if p.usernameRenameRequired == true || p.displayNameRenameRequired == true {
                Text(p.usernameRenameRequired == true
                     ? (p.displayNameRenameRequired == true ? "Choose a new username and display name." : "Choose a new username.")
                     : "Choose a new display name.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Rectangle().fill(Color.white.opacity(0.18)).frame(height:1).padding(.top,10)
        }.padding(.vertical,10)
    }
    private func legacyOverview(_ p:AccountProfile)->some View {
        VStack(spacing:9){
            Button{showAvatar(true)}label:{
                ProfileAvatar(symbol:activeAvatar,jpeg:activePhoto,size:112,nickname:p.nickname,accountID:p.id)
                    .background(GeometryReader{geo in Color.clear.preference(key:ProfileDestinationKey.self,value:geo.frame(in:.global))})
                    .padding(5).background{ProfileAvatarRing(accent:activeAppearance.accent(palette),progress:reduced ? 1:(entranceProgress ?? 1))}
                    .weeklyFace()
                    .opacity(heroInFlight ? 0:1)
            }.buttonStyle(RippleButtonStyle(radius:61,color:accent)).accessibilityLabel("View avatar")
            ProfileGlyphReveal(value:p.nickname,font:.custom("AvenirNext-Heavy",size:32),ink:.white,lineHeight:42,
                               progress:reduced ? 1:(entranceProgress ?? 1),delay:0.09)
            ProfileGlyphReveal(value:"@"+p.username,font:.subheadline,ink:activeAppearance.accent(palette),lineHeight:24,
                               progress:reduced ? 1:(entranceProgress ?? 1),delay:0.19)
            ProfileJoinedDate(date:Date(timeIntervalSince1970:p.createdMs/1000),progress:reduced ? 1:(entranceProgress ?? 1))
            if p.usernameRenameRequired == true || p.displayNameRenameRequired == true {
                Text(p.usernameRenameRequired == true
                     ? (p.displayNameRenameRequired == true ? "Choose a new username and display name." : "Choose a new username.")
                     : "Choose a new display name.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if !editing {
                Button {
                    editUsername=p.username;editNickname=p.nickname;chosenAvatar=p.avatar;chosenPhoto=p.avatarJpeg;editingRevision=p.revision
                    appearance=savedAppearance;avatarError="";photo=nil;setEditing(true)
                }label:{Label("Edit profile",systemImage:"pencil").padding(.horizontal,12)}
                    .buttonStyle(ProfileButton(theme:theme,primary:false))
                    .modifier(ProfileArrival(delay:0.24,x:-24,y:0))
            }
        }.frame(maxWidth:.infinity).padding(.vertical,15)
    }
    private var editor:some View{
        VStack(alignment:.leading,spacing:22){
            VStack(spacing:10){
                HStack(spacing:12){
                    if SpectrumStyle.enabled{
                        VStack(alignment:.leading,spacing:6){
                            Text("PLAYER PROFILE").font(.caption2.bold()).tracking(1).foregroundStyle(.secondary)
                            Text(editNickname.isEmpty ? L10n.text("Your nickname"):editNickname).font(L10n.font("AvenirNext-Heavy", size: 25)).lineLimit(2)
                            Text("@"+editUsername).font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }
                PhotosPicker(selection:$photo,matching:.images){
                    ZStack(alignment:.bottomTrailing){
                        ProfileAvatar(symbol:chosenAvatar,jpeg:chosenPhoto,size:112,nickname:editNickname,accountID:accounts.profile?.id)
                            .padding(4).overlay{Circle().strokeBorder(accent,lineWidth:1.5)}
                        Image(systemName:"camera.fill").font(.system(size:15,weight:.semibold))
                            .foregroundStyle(.black).frame(width:34,height:34).background(accent,in:Circle())
                    }
                }.buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Change avatar")
                }.padding(SpectrumStyle.enabled ? 16:0)
                    .background{
                        if SpectrumStyle.enabled{ProfileBackdrop(palette:palette,appearance:appearance,seed:BackdropVariation.seed(accounts.profile?.id ?? "profile"),compact:true,stars:cardEffect == .both)}
                    }
                if !SpectrumStyle.enabled{Text(editNickname.isEmpty ? L10n.text("Your nickname"):editNickname).font(L10n.font("AvenirNext-Heavy", size: 28)).lineLimit(1)}
                if loadingImage{ProgressView()}
                if !avatarError.isEmpty{Text(L10n.notice(avatarError)).font(.caption).foregroundStyle(.secondary)}
            }.frame(maxWidth:.infinity).padding(.vertical,8)
            if chosenPhoto != nil {
                HStack{
                    Button {
                        if let chosenPhoto,let image=ProfileAvatarCache.image(chosenPhoto){
                            cropSource=AvatarCropSource(image:image)
                        }
                    }label:{Label("Edit crop",systemImage:"crop")}
                    .font(.caption.bold()).foregroundStyle(accent).buttonStyle(RippleButtonStyle(color:accent))
                    Spacer()
                    Button("Remove photo"){photo=nil;chosenPhoto=nil}
                        .font(.caption.bold()).foregroundStyle(accent).buttonStyle(RippleButtonStyle(color:accent))
                }.padding(.horizontal,12)
            }
            VStack(alignment:.leading,spacing:8){
                Text("USERNAME").font(.caption.bold()).tracking(1).foregroundStyle(accent)
                TextField("Username",text:$editUsername).textContentType(.username)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().modifier(ProfileField(theme:theme))
                Text("DISPLAY NAME").font(.caption.bold()).tracking(1).foregroundStyle(accent)
                TextField("Nickname",text:$editNickname).textContentType(.nickname).modifier(ProfileField(theme:theme))
            }
            ProfileAppearanceEditor(appearance:$appearance,cardEffect:$cardEffect,owner:accounts.profile?.id ?? "profile",palette:palette)
            if let current=accounts.profile,current.revision != editingRevision{
                Button("Use latest profile"){editUsername=current.username;editNickname=current.nickname;chosenAvatar=current.avatar;chosenPhoto=current.avatarJpeg;editingRevision=current.revision;appearance=ProfileAppearance.decode(current.appearance).simplified;cardEffect=savedEffect}
                    .buttonStyle(ProfileButton(theme:theme,primary:false))
            }
            Button{
                accounts.saveProfile(username:editUsername,nickname:editNickname,avatar:chosenAvatar,photo:chosenPhoto,revision:editingRevision,appearance:appearance,cardEffect:cardEffect)
            }label:{
                if SpectrumStyle.enabled{SpectrumReadyLabel(title:"SAVE CHANGES",accent:SpectrumStyle.accent(accent),animateOnAppear:false)}
                else{Text("Save changes").font(.headline).frame(maxWidth:.infinity).padding(15)
                    .foregroundStyle(.black).background(accent,in:RoundedRectangle(cornerRadius:12))}
            }.buttonStyle(MenuMotionButtonStyle()).disabled(accounts.busy || loadingImage || editUsername.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || editNickname.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
        }.disabled(accounts.busy)
    }
    @ViewBuilder private func profileDisclosure<Content:View>(_ title:String,symbol:String,@ViewBuilder content:@escaping ()->Content)->some View{
        if SpectrumStyle.enabled{
            DisclosureGroup(L10n.text(title),content:content).disclosureGroupStyle(SpectrumDisclosureStyle(symbol:symbol,accent:SpectrumStyle.accent(accent)))
        }else{DisclosureGroup(L10n.text(title),content:content).modifier(ProfileCard(theme:theme))}
    }
    private func stats(_ s:AccountStats)->some View{
        VStack(spacing:10){
            ProfileSummary(stats:s,accent:accent)
            profileDisclosure("Detailed statistics",symbol:"chart.bar"){
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:8){
                    metric("Completed",s.completed.formatted(.number.locale(L10n.locale)))
                    metric("Average accuracy",s.accuracy.formatted(.percent.precision(.fractionLength(1)).locale(L10n.locale)))
                    metric("Best combo",s.bestCombo.formatted(.number.locale(L10n.locale)))
                }.padding(.top,8)
            }.modifier(ProfileArrival(delay:0.39,x:0,y:0,pop:true))
        }
    }
    private func metric(_ label:String,_ value:String)->some View{
        VStack(alignment:.leading,spacing:3){
            Text(value).font(.title3.bold().monospacedDigit()).foregroundStyle(accent)
            Text(L10n.text(label)).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity,alignment:.leading).modifier(SpectrumProfileInnerCard(theme:theme))
    }

    private var libraryTitles: [String: String] {
        Dictionary(game.library.lazy.map { ($0.fingerprint, $0.displayTitle) }, uniquingKeysWith: { first, _ in first })
    }

    private var codes:some View{
        VStack(alignment:.leading,spacing:10){
            Text("Recovery codes").font(.headline).experienceTip("security")
            Text("Save these securely. Each code works once.").font(.subheadline).foregroundStyle(.secondary)
            ForEach(accounts.recoveryCodes,id:\.self){Text($0).font(.system(.caption,design:.monospaced)).textSelection(.enabled)}
            Button("Done"){accounts.recoveryCodes=[]}.buttonStyle(ProfileButton(theme:theme,primary:false))
        }.modifier(ProfileCard(theme:theme))
    }
    private func openSecurityPage(){
        currentPassword="";newPassword="";security=nil
        withAnimation(reduced ? nil:.linear(duration:0.58)){securityPage=true}
    }
    private func closeSecurityPage(){
        currentPassword="";newPassword=""
        withAnimation(reduced ? nil:.linear(duration:0.58)){security=nil;securityPage=false}
    }
    private func accountRow(_ title:String,detail:String="",symbol:String,danger:Bool=false)->some View{
        let ink=danger ? ThemeStyle.miss:SpectrumStyle.accent(accent)
        return HStack(spacing:10){
            SpectrumIcon(symbol:symbol,size:20).foregroundStyle(ink).frame(width:36,height:36).background(SpectrumStyle.base)
            VStack(alignment:.leading,spacing:4){
                Text(L10n.text(title)).font(.subheadline.weight(.semibold)).foregroundStyle(danger ? ink:.white)
                if !detail.isEmpty{Text(L10n.text(detail)).font(.caption2).foregroundStyle(.secondary)}
            }.frame(maxWidth:.infinity,alignment:.leading)
            SpectrumIcon(symbol:"chevron.right",size:15).foregroundStyle(ink)
        }.padding(10).frame(minHeight:60).background(SpectrumStyle.surface).contentShape(Rectangle())
    }
    private func securityHeader(_ title:String,back:@escaping()->Void)->some View{
        HStack(spacing:12){
            Button(action:back){SpectrumIcon(symbol:"chevron.left",size:20).frame(width:44,height:44).background(SpectrumStyle.surface)}
                .buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Back")
            VStack(alignment:.leading,spacing:5){
                Text("MAGIC TILES / SPECTRUM").font(.caption2.bold()).tracking(1).foregroundStyle(.secondary)
                Text(L10n.text(title)).font(L10n.font("AvenirNext-Heavy", size: 26)).italic().lineLimit(2)
            };Spacer(minLength:0)
        }
    }
    private func changeSecurity(_ action:SecurityAction?){
        currentPassword="";newPassword=""
        withAnimation(reduced ? nil:.linear(duration:0.58)){security=action}
    }
    private func spectrumSecurityPage(_ profile:AccountProfile)->some View{
        let ink=SpectrumStyle.accent(accent)
        return ScrollView{
            VStack(alignment:.leading,spacing:10){
                securityHeader("ACCOUNT SETTINGS",back:closeSecurityPage)
                HStack(spacing:10){
                    ProfileAvatar(symbol:profile.avatar,jpeg:profile.avatarJpeg,size:42,nickname:profile.nickname,accountID:profile.id)
                    VStack(alignment:.leading,spacing:4){
                        Text(profile.nickname).font(.headline)
                        Text("@"+profile.username).font(.caption).foregroundStyle(.secondary)
                    };Spacer(minLength:0)
                }.padding(12).background(SpectrumStyle.surface)
                if !accounts.status.isEmpty{Text(L10n.notice(accounts.status)).font(.caption).foregroundStyle(.secondary)}
                if accounts.busy{ProgressView().tint(ink).frame(maxWidth:.infinity)}
                Text("SECURITY").font(.headline.weight(.heavy)).italic().padding(.top,12)
                Button{changeSecurity(.password)}label:{accountRow("Change password",detail:"Update your password",symbol:"lock")}
                    .buttonStyle(MenuMotionButtonStyle()).disabled(accounts.busy)
                Button{changeSecurity(.codes)}label:{accountRow("Replace recovery codes",detail:"Generate new one-time codes",symbol:"key")}
                    .buttonStyle(MenuMotionButtonStyle()).disabled(accounts.busy)
                Text("ACCOUNT").font(.headline.weight(.heavy)).italic().padding(.top,12)
                Button(action:accounts.signOut){accountRow("Sign out",symbol:"rectangle.portrait.and.arrow.right")}
                    .buttonStyle(MenuMotionButtonStyle()).disabled(accounts.busy)
                Button{changeSecurity(.delete)}label:{accountRow("Delete account",detail:"Account and cloud progress",symbol:"trash",danger:true)}
                    .buttonStyle(MenuMotionButtonStyle()).disabled(accounts.busy)
            }.padding(16)
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(SpectrumStyle.base.ignoresSafeArea())
        .accessibilityHidden(security != nil).allowsHitTesting(security==nil)
        .overlay{
            if let security{
                spectrumSecurityAction(security)
                    .transition(reduced ? .identity:.spectrumPageSweep(accent:ink))
            }
        }
    }
    private func spectrumSecurityAction(_ action:SecurityAction)->some View{
        let ink=action == .delete ? ThemeStyle.miss:SpectrumStyle.accent(accent)
        return ScrollView{
            VStack(alignment:.leading,spacing:12){
                securityHeader(L10n.text(action.rawValue).uppercased(),back:{changeSecurity(nil)})
                if action == .delete{
                    Text("Your account and cloud progress will be deleted. Music and locally stored progress remain on this iPhone.")
                        .font(.subheadline).padding(12).frame(maxWidth:.infinity,alignment:.leading).background(SpectrumStyle.surface)
                        .overlay(alignment:.leading){Rectangle().fill(ink).frame(width:2)}
                }else if action == .codes{
                    Text("Replace existing recovery codes with a new set.").font(.caption).foregroundStyle(.secondary)
                }
                accountField("Current password",symbol:"lock"){
                    SecureField("Current password",text:$currentPassword).textContentType(.password)
                }
                if action == .password{
                    accountField("New password",symbol:"lock"){
                        SecureField("New password",text:$newPassword).textContentType(.newPassword)
                    }
                    Text("Use at least 12 characters.").font(.caption).foregroundStyle(.secondary)
                }
                Button{
                    if action == .delete{confirmDelete=true}else{submitSecurity(action)}
                }label:{
                    Text(L10n.text(action.rawValue).uppercased()).font(.headline.weight(.heavy)).italic()
                        .foregroundStyle(SpectrumStyle.ink(ink)).frame(maxWidth:.infinity,minHeight:52)
                        .background{SpectrumSlant(left:0,right:0.15).fill(ink)}
                }.buttonStyle(MenuMotionButtonStyle()).disabled(currentPassword.isEmpty || accounts.busy)
                    .opacity(currentPassword.isEmpty || accounts.busy ? 0.4:1)
                Button{changeSecurity(nil)}label:{Text("Cancel").font(.subheadline.bold()).frame(maxWidth:.infinity,minHeight:44).background(SpectrumStyle.surface)}
                    .buttonStyle(MenuMotionButtonStyle())
            }.padding(16)
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(SpectrumStyle.base.ignoresSafeArea())
    }
    private var securityCard:some View{
        VStack(alignment:.leading,spacing:10){
            Text("Account security").font(.headline)
            if let security{
                Text(L10n.text(security.rawValue)).font(.subheadline.bold())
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
                    Button(L10n.text(action.rawValue)){security=action}.buttonStyle(ProfileButton(theme:theme,primary:false))
                }
                Button("Sign out",action:accounts.signOut).buttonStyle(ProfileButton(theme:theme,primary:false))
                    .disabled(accounts.busy)
            }
        }.modifier(ProfileCard(theme:theme))
    }
    private func submitSecurity(_ action:SecurityAction){
        accounts.secureAction(action == .password ? "password":action == .codes ? "codes":"delete",
                              password:currentPassword,newPassword:newPassword)
        currentPassword="";newPassword=""
        withAnimation(SpectrumStyle.enabled && !reduced ? .linear(duration:0.58):nil){security=nil}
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
            .background(SpectrumStyle.enabled ? SpectrumStyle.surface:(profileAccent ?? ThemeStyle.accent(theme)).opacity(0.10),in:RoundedRectangle(cornerRadius:SpectrumStyle.enabled ? 0:10))
            .overlay {RoundedRectangle(cornerRadius:SpectrumStyle.enabled ? 0:10).strokeBorder((profileAccent ?? ThemeStyle.accent(theme)).opacity(0.26))}
    }
}
private struct ProfileButton: ButtonStyle {
    let theme:String
    let primary:Bool
    @Environment(\.profileAccent) private var profileAccent
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration:Configuration)->some View{
        let accent=profileAccent ?? ThemeStyle.accent(theme)
        configuration.label.font(.subheadline.weight(.semibold)).padding(.horizontal,12).padding(.vertical,8)
            .foregroundStyle(primary ? Color.black:accent)
            .background(primary ? accent:accent.opacity(0.13),
                        in:RoundedRectangle(cornerRadius:10))
            .opacity(!enabled ? 0.48:configuration.isPressed ? 0.76:1)
            .scaleEffect(configuration.isPressed && !reduced ? 0.96:1)
            .animation(reduced ? nil:.easeOut(duration:0.14),value:configuration.isPressed)
    }
}

struct SpectrumProfileInnerCard:ViewModifier{
    let theme:String
    @ViewBuilder func body(content:Content)->some View{
        if SpectrumStyle.enabled{content.padding(10).background(SpectrumStyle.base)}
        else{content.modifier(ProfileCard(theme:theme))}
    }
}
