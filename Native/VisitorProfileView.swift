import SwiftUI

struct VisitorProfileView:View {
    @ObservedObject var accounts:AccountStore
    let member:MPMember
    var social:SocialStore?=nil
    var onSocialInvite:((String)->Void)?=nil
    var onClose:(()->Void)?=nil
    var heroInFlight=false
    var onAppearanceLoaded:((ThemeStyle.Palette,ProfileAppearance)->Void)?=nil
    @Environment(\.dismiss) private var dismiss
    @State private var profile:AccountProfile?
    @State private var stats:AccountStats?
    @State private var palette=ThemeStyle.fallbackAdaptive
    @State private var error=""
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var viewingAvatar=false
    @State private var avatarPhotoFrame:CGRect = .zero
    @State private var avatarPhotoStart:CGRect = .zero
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
    private func visitorAvatar(_ appearance:ProfileAppearance)->some View{
                Button{showAvatar(true)}label:{
                    ProfileAvatar(symbol:profile?.avatar ?? member.avatar,jpeg:profile == nil ? member.avatarJpeg:profile?.avatarJpeg,size:112,nickname:profile?.nickname ?? member.name,accountID:member.id)
                        .avatarPhotoSource()
                        .padding(5).overlay{Circle().strokeBorder(appearance.accent(palette),lineWidth:1.5)}
                        .background{GeometryReader{geo in Color.clear.preference(key:ProfileDestinationKey.self,value:geo.frame(in:.global))}}
                        .opacity(heroInFlight || (SpectrumStyle.enabled && viewingAvatar) ? 0:1)
                }.buttonStyle(RippleButtonStyle(radius:61,color:appearance.accent(palette),springRelease:true)).accessibilityLabel("View avatar").modifier(ProfileArrival())
    }
    var body:some View {
        let appearance=ProfileAppearance.decode(profile?.appearance).simplified
        ScrollView{
            VStack(spacing:15){
                HStack{
                    Button{if let onClose{onClose()}else{dismiss()}}label:{Image(systemName:"chevron.left").frame(width:44,height:44)}.buttonStyle(MenuMotionButtonStyle())
                    if SpectrumStyle.enabled{
                        VStack(alignment:.leading,spacing:5){
                            Text("MAGIC TILES / SPECTRUM").font(.caption2.bold()).tracking(1).foregroundStyle(.secondary)
                            Text("PLAYER PROFILE").font(L10n.font("AvenirNext-Heavy", size: 25)).italic()
                        };Spacer(minLength:0)
                    }else{
                        Spacer()
                        Text("PLAYER PROFILE").font(.caption.bold()).tracking(2)
                        Spacer()
                        Color.clear.frame(width:44,height:44)
                    }
                }.modifier(ProfileArrival())
                if SpectrumStyle.enabled{
                    HStack(alignment:.center,spacing:12){
                        VStack(alignment:.leading,spacing:7){
                            Text(profile?.nickname ?? member.name).font(L10n.font("AvenirNext-Heavy", size: 40)).italic()
                                .lineLimit(2).minimumScaleFactor(0.55).modifier(ProfileArrival(delay:0.03,x:-18,y:0))
                            if let profile{
                                Text("@"+profile.username).font(.subheadline).foregroundStyle(SpectrumStyle.accent(appearance.accent(palette)))
                                    .lineLimit(1).minimumScaleFactor(0.65).modifier(ProfileArrival(delay:0.04))
                                Text(L10n.format("Joined %@", Date(timeIntervalSince1970:profile.createdMs/1000).formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: L10n.locale))))
                                    .font(.caption).foregroundStyle(.secondary).modifier(ProfileArrival(delay:0.06))
                            }
                        }.frame(maxWidth:.infinity,alignment:.leading).layoutPriority(1)
                        visitorAvatar(appearance)
                    }.padding(.vertical,10)
                    Rectangle().fill(Color.white.opacity(0.18)).frame(height:1)
                    if let profile{
                        if let stats{ProfileSummary(stats:stats,accent:appearance.accent(palette))}
                        if let social{SocialProfileActions(store:social,accounts:accounts,profile:profile,accent:appearance.accent(palette),invite:onSocialInvite)}
                    }else if error.isEmpty{ProgressView()}else{Text(L10n.notice(error)).font(.caption).foregroundStyle(.secondary)}
                }else{
                visitorAvatar(appearance)
                Text(profile?.nickname ?? member.name).font(L10n.font("AvenirNext-Heavy", size: 32)).modifier(ProfileArrival(delay:0.03))
                if let profile {
                    Text("@"+profile.username).foregroundStyle(appearance.accent(palette)).modifier(ProfileArrival(delay:0.04))
                    Text(L10n.format("Joined %@", Date(timeIntervalSince1970:profile.createdMs/1000).formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: L10n.locale)))).font(.caption).foregroundStyle(.secondary).modifier(ProfileArrival(delay:0.06))
                    if let social{SocialProfileActions(store:social,accounts:accounts,profile:profile,accent:appearance.accent(palette),invite:onSocialInvite)}
                    if let stats{ProfileSummary(stats:stats,accent:appearance.accent(palette)).padding(.top,15)}
                }else if error.isEmpty{ProgressView()}else{Text(L10n.notice(error)).font(.caption).foregroundStyle(.secondary)}
                }
            }.padding(20).frame(maxWidth:580).frame(maxWidth:.infinity)
        }.background{ProfileBackdrop(palette:palette,appearance:appearance,seed:BackdropVariation.seed(member.id),motionPaused:viewingAvatar)}
                .accessibilityHidden(viewingAvatar)
            .allowsHitTesting(!viewingAvatar)
            .onPreferenceChange(AvatarPhotoSourceKey.self){if !viewingAvatar{avatarPhotoFrame=$0}}
            .overlay {
                if viewingAvatar {
                    if SpectrumStyle.enabled{
                        SpectrumAvatarPhotoViewer(symbol:profile?.avatar ?? member.avatar,jpeg:profile == nil ? member.avatarJpeg:profile?.avatarJpeg,
                            nickname:profile?.nickname ?? member.name,username:profile?.username,accountID:member.id,
                            accent:SpectrumStyle.accent(appearance.accent(palette)),source:avatarPhotoStart,close:{showAvatar(false)})
                            .transition(.identity).zIndex(10)
                    }else{
                        AvatarPhotoViewer(symbol:profile?.avatar ?? member.avatar,jpeg:profile == nil ? member.avatarJpeg:profile?.avatarJpeg,nickname:profile?.nickname ?? member.name,accountID:member.id,close:{showAvatar(false)})
                            .transition(reduced ? .identity:.opacity).zIndex(10)
                    }
                }
            }
            .preferredColorScheme(.dark)
            .tint(appearance.accent(palette))
            .task(id:member.id){
                palette=ThemeStyle.profilePalette(symbol:member.avatar,jpeg:member.avatarJpeg,accountID:member.id)
                do{
                    let loaded=try await accounts.visitorProfile(member.id)
                    guard !Task.isCancelled else{return}
                    profile=loaded.profile;stats=loaded.stats;palette=ThemeStyle.profilePalette(symbol:loaded.profile.avatar,jpeg:loaded.profile.avatarJpeg,accountID:loaded.profile.id)
                    onAppearanceLoaded?(palette,ProfileAppearance.decode(loaded.profile.appearance).simplified)
                }catch{if !Task.isCancelled{self.error="Profile unavailable. Try again later."}}
            }
    }
}
