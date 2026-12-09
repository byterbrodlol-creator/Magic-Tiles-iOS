import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit

struct ProfileAvatar: View {
    let symbol: String
    var jpeg: String? = nil
    var size: CGFloat = 44
    var nickname:String?=nil
    var accountID:String?=nil
    var body: some View {
        let hue=Double(BackdropVariation.seed(accountID ?? nickname ?? symbol)%360)/360
        let tint=Color(hue:hue,saturation:0.62,brightness:0.82)
        ZStack {
            LinearGradient(colors:[tint,tint.opacity(0.35)],startPoint:.topLeading,endPoint:.bottomTrailing)
            if let jpeg,let image=ProfileAvatarCache.image(jpeg){
                Image(uiImage:image).resizable().scaledToFill()
            }else if let initial=nickname?.trimmingCharacters(in:.whitespacesAndNewlines).first{
                Text(String(initial).uppercased()).font(.system(size:size*0.49,weight:.heavy,design:.rounded))
                    .minimumScaleFactor(0.5).lineLimit(1).foregroundStyle(.white)
            }else{
                Image(systemName:"person.crop.circle").font(.system(size:size*0.42,weight:.semibold)).foregroundStyle(.white)
            }
        }.frame(width:size,height:size).clipShape(Circle())
            .accessibilityHidden(true)
    }
}

enum ProfileAvatarCache {
    static let cache:NSCache<NSString,UIImage> = {
        let c=NSCache<NSString,UIImage>();c.countLimit=32;c.totalCostLimit=24*1024*1024;return c
    }()
    static func image(_ jpeg:String)->UIImage?{
        let key=jpeg as NSString
        if let image=cache.object(forKey:key){return image}
        guard let data=Data(base64Encoded:jpeg,options:.ignoreUnknownCharacters),let original=UIImage(data:data)else{return nil}
        let image=original.preparingForDisplay() ?? original
        cache.setObject(image,forKey:key,cost:Int(image.size.width*image.size.height*image.scale*image.scale*4))
        return image
    }
}
// A stable hit region owns the gesture; only the visual avatar deforms.
// Velocity is measured after rubber-banding, in visual points per second.
struct ElasticProfileAvatar<Label:View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var offset: CGSize = .zero
    @State private var pressed = false
    @State private var dragged = false
    @State private var gestureStarted:Date?
    @State private var sampleTime: Date?
    @State private var sampleOffset: CGSize = .zero
    @State private var velocity: CGSize = .zero
    let action: () -> Void
    @ViewBuilder var label: () -> Label

    private var distance: CGFloat { hypot(offset.width, offset.height) }
    private var angle: Angle { .radians(Double(atan2(offset.height, offset.width))) }
    private var stretch: CGFloat { distance / (distance + 18) }
    private var base: CGFloat { pressed ? 1.13 : 1 }

    var body: some View {
        label()
            .rotationEffect(-angle)
            .scaleEffect(x: reduced ? 1 : base + 0.16 * stretch,
                         y: reduced ? 1 : base - 0.07 * stretch)
            .rotationEffect(angle)
            .offset(reduced ? .zero : offset)
            .allowsHitTesting(false)
            .overlay {
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged(update).onEnded(finish))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Open profile")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default) { action() }
    }

    private func update(_ value: DragGesture.Value) {
        if !pressed {
            dragged = false; velocity = .zero;gestureStarted=value.time
            sampleTime = value.time; sampleOffset = offset
            withAnimation(reduced ? nil : .easeOut(duration: 0.10)) { pressed = true }
        }
        let d = hypot(value.translation.width, value.translation.height)
        if d > 4 { dragged = true }
        guard dragged else { return }
        let factor = d > 0 ? 28 * (1 - exp(-d / 48)) / d : 0
        let next = CGSize(width: value.translation.width * factor, height: value.translation.height * factor)
        if let time = sampleTime {
            let dt = value.time.timeIntervalSince(time)
            if dt >= 0.008 {
                let cap: (CGFloat) -> CGFloat = { min(650, max(-650, $0)) }
                velocity = CGSize(width: cap((next.width - sampleOffset.width) / dt),
                                  height: cap((next.height - sampleOffset.height) / dt))
                sampleTime = value.time; sampleOffset = next
            }
        }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { offset = next }
    }

    private func finish(_ value: DragGesture.Value) {
        let tap = !dragged && hypot(value.translation.width, value.translation.height) <= 4
            && value.time.timeIntervalSince(gestureStarted ?? value.time)<0.28
        let age = sampleTime.map { max(0, value.time.timeIntervalSince($0)) } ?? 1
        let decay = CGFloat(exp(-max(0, age - 0.035) / 0.028))
        let vx = velocity.width * decay, vy = velocity.height * decay
        // UIKit spring velocity is normalized by remaining displacement.
        // Project the release onto the return direction for SwiftUI's scalar
        // interpolating spring; outward releases have negative initial velocity.
        let squared = offset.width * offset.width + offset.height * offset.height
        let initial = squared > 1 ? -(vx * offset.width + vy * offset.height) / squared : 0
        let animation = Animation.interpolatingSpring(mass: 1, stiffness: 361, damping: 21.66,
                                                       initialVelocity: Double(min(20, max(-20, initial))))
        withAnimation(reduced ? nil : animation) { offset = .zero; pressed = false }
        dragged = false; sampleTime = nil; velocity = .zero;gestureStarted=nil
        if tap { action() }
    }
}

struct ProfileDestinationKey:PreferenceKey{
    static var defaultValue:CGRect = .zero
    static func reduce(value:inout CGRect,nextValue:()->CGRect){let next=nextValue();if !next.isEmpty{value=next}}
}
struct AvatarAnchorKey:PreferenceKey {
    static var defaultValue:CGRect = .zero
    static func reduce(value:inout CGRect,nextValue:()->CGRect){let next=nextValue();if !next.isEmpty{value=next}}
}
extension View {
    func avatarAnchor()->some View{
        background(GeometryReader{geo in Color.clear.preference(key:AvatarAnchorKey.self,value:geo.frame(in:.global))})
    }
}
// One fast, profile-specific timeline. Ease out immediately on touch;
// reserve a small overshoot for content, never for the portal mask.
enum ProfileMotion {
    // One finite choreography clock; hero and mask finish before the
    // last card settles. The close clock is separate from all entrances.
    static let openDuration=0.38
    static let closeDuration=0.32
    static var motionClose:Animation{.timingCurve(0.16,0.76,0.25,1,duration:closeDuration)}
    static let pressDuration=0.14
    static let releaseDuration=0.26
    // Identical geometry in both directions, including interrupted reveals.
    static func flightPhase(_ value:Double,closing:Bool)->Double{
        clamp(value)
    }
    static func pressAnimation(_ pressed:Bool)->Animation{
        if pressed{return .easeOut(duration:pressDuration)}
        if #available(iOS 17.0,*){return .spring(duration:releaseDuration,bounce:0.22)}
        return .spring(response:releaseDuration,dampingFraction:0.73,blendDuration:0)
    }
    static let backgroundEpoch=Date(timeIntervalSinceNow:-12)
    static func clamp(_ value:Double)->Double{min(1,max(0,value))}
    static func ease(_ value:Double)->Double{
        let t=1-clamp(value)
        return 1-t*t*t
    }
    // A single, deliberate overshoot rather than several oscillations
    // compressed into a handful of display frames. Both segments meet
    // with zero velocity and the final transform is exactly identity.
    static func spring(_ value:Double,overshoot:Double=0.16)->Double{
        let t=clamp(value)
        if t<0.58{return (1+overshoot)*portal(t/0.58)}
        return 1+overshoot*(1-portal((t-0.58)/0.42))
    }
    static func bounce(_ value:Double)->Double{
        spring(value)
    }
    // General smoothstep is used by local opacity and spring phases.
    static func portal(_ value:Double)->Double{
        let t=clamp(value)
        return t*t*(3-2*t)
    }
    // Shared hero/portal geometry: immediate travel, then a short soft
    // settle. Unlike smoothstep, it does not spend the first frames waiting.
    static func reveal(_ value:Double)->Double{
        let t=clamp(value)
        return 1-pow(1-t,2.1)
    }
    // A brief, C1-continuous impulse, independent of the longer portal.
    // Peak after ~36 ms; the shape is round again after ~130 ms.
    static func stretch(_ value:Double)->Double{
        let t=clamp(value)
        if t<0.18{return portal(t/0.18)}
        if t<0.48{return 1-portal((t-0.18)/0.30)}
        return 0
    }
}
struct ProfilePortalMask:AnimatableModifier {
    let source:CGRect
    var progress:Double
    var closing=false
    var rectangular=false
    var animatableData:Double{get{progress}set{progress=newValue}}
    func body(content:Content)->some View{
        content.mask{
            GeometryReader{geo in
                let frame=geo.frame(in:.global)
                let origin=source.isEmpty ? CGPoint(x:frame.midX,y:frame.midY):CGPoint(x:source.midX,y:source.midY)
                let x=origin.x-frame.minX,y=origin.y-frame.minY
                let t=CGFloat(closing ? ProfileMotion.clamp(progress):ProfileMotion.reveal(progress))
                let start=max(1,source.width)
                let startHeight=rectangular ? max(1,source.height):start
                let w=start+(geo.size.width-start)*t
                let h=startHeight+(geo.size.height-startHeight)*t
                let cx=x+(geo.size.width/2-x)*t
                let cy=y+(geo.size.height/2-y)*t
                let rect=CGRect(x:cx-w/2,y:cy-h/2,width:w,height:h)
                Path(roundedRect:rect,cornerRadius:rectangular ? 0:start/2*(1-t))
                    .fill(Color.white).opacity(ProfileMotion.portal(Double(t)/0.24))
            }.ignoresSafeArea()
        }
    }
}
// Draw above the masked screen. Interpolate the actual measured avatar
// frames, not a second implicit position animation or a guessed target.
struct ProfileHeroFlight:View,Animatable{
    let profile:AccountProfile
    let source:CGRect
    let destination:CGRect
    var progress:Double
    let accent:Color
    var closing=false
    var animatableData:Double{get{progress}set{progress=newValue}}
    var body:some View{
        GeometryReader{geo in
            let flight=ProfileMotion.flightPhase(progress,closing:closing)
            let t=CGFloat(closing ? flight:ProfileMotion.reveal(flight))
            let frame=geo.frame(in:.global)
            let x=source.midX+(destination.midX-source.midX)*t-frame.minX
            let y=source.midY+(destination.midY-source.midY)*t-frame.minY
            let diameter=max(1,source.width+(destination.width-source.width)*t)
            // Keep the photograph circular and undistorted. A tiny, continuous
            // size impulse gives the travelling container a soft elastic feel.
            let elastic=closing ? 0:CGFloat(sin(Double.pi*flight)*sin(Double.pi*flight))
            ProfileAvatar(symbol:profile.avatar,jpeg:profile.avatarJpeg,size:112,nickname:profile.nickname,accountID:profile.id)
                .padding(5)
                .background{ProfileAvatarRing(accent:accent,progress:flight)}
                .scaleEffect((diameter/112)*(1+0.028*elastic))
                .position(x:x,y:y)
        }
    }
}
// The ring starts inside the opaque avatar, then emerges from underneath it.
// Both the travelling avatar and its resting counterpart use identical geometry.
private struct ProfileAvatarRing:View,Animatable{
    let accent:Color
    var progress:Double
    var animatableData:Double{get{progress}set{progress=newValue}}
    var body:some View{
        let t=ProfileMotion.clamp((progress-0.18)/0.56)
        Circle().strokeBorder(accent.opacity(0.85*ProfileMotion.ease(t)),lineWidth:1.5)
            .scaleEffect(0.82+0.18*CGFloat(ProfileMotion.bounce(t)))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
// Completion fallback for iOS 16. The presentation value, not a timer,
// determines when the travelling layer can be removed.
struct ProfileMotionCompletion:AnimatableModifier{
    let target:Double
    var progress:Double
    let completed:()->Void
    var animatableData:Double{
        get{progress}
        set{
            progress=newValue
            if abs(newValue-target)<0.000001{
                // Capture the callback by value, never the mutating modifier.
                let completion=completed
                DispatchQueue.main.async{completion()}
            }
        }
    }
    func body(content:Content)->some View{content}
}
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
private struct AvatarPhotoSourceKey:PreferenceKey{
    static var defaultValue:CGRect = .zero
    static func reduce(value:inout CGRect,nextValue:()->CGRect){
        let next=nextValue()
        if !next.isEmpty{value=next}
    }
}
private extension View{
    func avatarPhotoSource()->some View{
        background(GeometryReader{geo in
            Color.clear.preference(key:AvatarPhotoSourceKey.self,value:geo.frame(in:.global))
        })
    }
}
private struct SpectrumAvatarPhotoViewer:View{
    let symbol:String
    let jpeg:String?
    let nickname:String
    let username:String?
    let accountID:String
    let accent:Color
    let source:CGRect
    let close:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var progress=0.0
    @State private var closing=false

    private func requestClose(){
        guard !closing else{return}
        if reduced{close();return}
        closing=true
        withAnimation(.timingCurve(0.25,0.75,0.25,1,duration:0.24)){progress=0}
    }
    var body:some View{
        GeometryReader{geo in
            let origin=geo.frame(in:.global).origin
            let local=source.offsetBy(dx:-origin.x,dy:-origin.y)
            let side=max(1,min(geo.size.width-40,geo.size.height-176,540))
            let imageSize=jpeg.flatMap{ProfileAvatarCache.image($0)?.size}
            let aspect=imageSize.map{max(0.01,$0.width/max(1,$0.height))} ?? 1
            let width=side*min(1,aspect)
            let height=side*min(1,1/aspect)
            let target=CGRect(x:(geo.size.width-width)/2,y:(geo.size.height-height)/2,width:width,height:height)
            let valid=source.width>0 && source.height>0 && local.intersects(CGRect(origin:.zero,size:geo.size))
            let start=valid ? local:target
            ZStack{
                SpectrumStyle.base.opacity(progress).ignoresSafeArea()
                    .contentShape(Rectangle()).onTapGesture(perform:requestClose)
                VStack(spacing:0){
                    HStack(spacing:12){
                        Button(action:requestClose){
                            SpectrumToolbarIcon(symbol:"xmark",accent:accent)
                        }.buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Close avatar")
                        VStack(alignment:.leading,spacing:4){
                            Text("PLAYER PROFILE").font(.caption2.weight(.heavy)).tracking(1).foregroundStyle(.secondary)
                            Text("AVATAR").font(.custom("AvenirNext-Heavy",size:26)).italic()
                        };Spacer(minLength:0)
                    }.padding(.horizontal,16).padding(.vertical,8)
                    Spacer(minLength:0)
                }.opacity(reduced ? 1: max(0,min(1,(progress-0.45)/0.55)))
                    .allowsHitTesting(!closing)
                SpectrumAvatarMorph(symbol:symbol,jpeg:jpeg,nickname:nickname,accountID:accountID,
                    accent:accent,source:start,target:target,progress:progress)
                    .opacity(valid || reduced ? 1:progress)
                    .onTapGesture(perform:requestClose)
                VStack(spacing:4){
                    Text(nickname).font(.title2.weight(.heavy)).lineLimit(1)
                    if let username,!username.isEmpty{
                        Text("@"+username).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }.frame(maxWidth:max(1,geo.size.width-32))
                    .position(x:geo.size.width/2,y:min(geo.size.height-30,target.maxY+35))
                    .opacity(reduced ? 1:max(0,min(1,(progress-0.55)/0.45)))
                    .allowsHitTesting(false)
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }.accessibilityAddTraits(.isModal)
            .task{
                if reduced{progress=1;return}
                // Allow the initial image geometry to be committed before flight.
                try? await Task.sleep(nanoseconds:16_000_000)
                guard !Task.isCancelled,!closing else{return}
                withAnimation(.timingCurve(0.15,0.8,0.2,1,duration:0.38)){progress=1}
            }
            .task(id:closing){
                guard closing else{return}
                try? await Task.sleep(nanoseconds:240_000_000)
                guard !Task.isCancelled,closing else{return}
                close()
            }
    }
}
private struct SpectrumAvatarMorph:View,Animatable{
    let symbol:String
    let jpeg:String?
    let nickname:String
    let accountID:String
    let accent:Color
    let source:CGRect
    let target:CGRect
    var progress:Double
    var animatableData:Double{get{progress}set{progress=newValue}}
    var body:some View{
        let t=CGFloat(max(0,min(1,progress)))
        let width=source.width+(target.width-source.width)*t
        let height=source.height+(target.height-source.height)*t
        let x=source.midX+(target.midX-source.midX)*t
        let y=source.midY+(target.midY-source.midY)*t
        let radius=min(width,height)*0.5*(1-t)
        let hue=Double(BackdropVariation.seed(accountID)%360)/360
        let tint=Color(hue:hue,saturation:0.62,brightness:0.82)
        ZStack{
            LinearGradient(colors:[tint,tint.opacity(0.35)],startPoint:.topLeading,endPoint:.bottomTrailing)
            if let jpeg,let image=ProfileAvatarCache.image(jpeg){
                Image(uiImage:image).resizable().scaledToFill()
            }else if let initial=nickname.trimmingCharacters(in:.whitespacesAndNewlines).first{
                Text(String(initial).uppercased()).font(.system(size:min(width,height)*0.49,weight:.heavy,design:.rounded))
                    .foregroundStyle(.white).lineLimit(1)
            }else{
                Image(systemName:"person.crop.circle").font(.system(size:min(width,height)*0.42,weight:.semibold)).foregroundStyle(.white)
            }
        }.frame(width:max(1,width),height:max(1,height))
            .clipShape(RoundedRectangle(cornerRadius:radius,style:.circular))
            .overlay{RoundedRectangle(cornerRadius:radius,style:.circular).strokeBorder(Color.white,lineWidth:1).opacity(Double(t))}
            .overlay{RoundedRectangle(cornerRadius:radius+3,style:.circular).stroke(accent,lineWidth:1.5).padding(-3).opacity(Double(t))}
            .position(x:x,y:y).accessibilityLabel("Avatar of "+nickname)
    }
}
private struct AvatarPhotoViewer:View {
    let symbol:String
    let jpeg:String?
    let nickname:String
    let accountID:String
    let close:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var appeared=false
    var body:some View{
        GeometryReader{geo in
            ZStack{
                Color.black.ignoresSafeArea()
                Group{
                    if let jpeg,let image=ProfileAvatarCache.image(jpeg){
                        Image(uiImage:image).resizable().scaledToFit()
                            .frame(maxWidth:geo.size.width,maxHeight:geo.size.height)
                    }else{
                        ProfileAvatar(symbol:symbol,size:max(1,min(geo.size.width-40,320)),nickname:nickname,accountID:accountID)
                    }
                }.scaleEffect(reduced || appeared ? 1:0.90)
                    .animation(reduced ? nil:.timingCurve(0.33,0,0.2,1,duration:0.30),value:appeared)
                    .onAppear{appeared=true}
                VStack{
                    HStack{Spacer();Button(action:close){
                        Image(systemName:"xmark").font(.headline).frame(width:44,height:44)
                            .background(Color.white.opacity(0.14),in:Circle())
                    }.buttonStyle(RippleButtonStyle(radius:22,color:.white)).accessibilityLabel("Close avatar")}
                    Spacer()
                }.padding(16)
            }.contentShape(Rectangle()).onTapGesture(perform:close)
        }.accessibilityAddTraits(.isModal)
    }
}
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
    private func setEditing(_ value:Bool){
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
        .buttonStyle(RippleButtonStyle(radius:12,color:accent)).accessibilityLabel(editing ? "Cancel editing":"Close profile")
        .disabled(editing && accounts.busy)
        if SpectrumStyle.enabled && accounts.profile != nil && !editing{
        VStack(alignment:.leading,spacing:5){
        Text("MAGIC TILES / SPECTRUM").font(.caption2.bold()).tracking(1).foregroundStyle(.secondary)
        Text(publicPreview && !privateControls ? "PUBLIC PROFILE":"PROFILE").font(.custom("AvenirNext-Heavy",size:25)).italic().accessibilityAddTraits(.isHeader)
        }
        Spacer(minLength:0)
        }else{
        Spacer()
        Text(editing ? "Edit profile":accounts.profile == nil && SpectrumStyle.enabled ? "ACCOUNT":publicPreview && !privateControls ? "Public profile":"Profile").font(.title2.bold())
        .accessibilityAddTraits(.isHeader)
        Spacer()
        Color.clear.frame(width:44,height:44).accessibilityHidden(true)
        }
        }.modifier(ProfileArrival())
    }
    @ViewBuilder private func profileStatistics(_ profile:AccountProfile)->some View {
        overview(profile)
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
        if !accounts.records.isEmpty{profileDisclosure("Records",symbol:"chart.bar"){records}.modifier(ProfileArrival(delay:0.47,x:0,y:0,pop:true))}
        if !accounts.matches.isEmpty{profileDisclosure("Match history",symbol:"trophy.fill"){matches}.modifier(ProfileArrival(delay:0.51,x:0,y:0,pop:true))}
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
        if !accounts.status.isEmpty{Text(accounts.status).font(.subheadline).foregroundStyle(.secondary)}
        // Background synchronization must not insert/remove a spinner in the layout.
        ProgressView().accessibilityLabel("Account request in progress")
        .opacity(accounts.busy ? 1:0).accessibilityHidden(!accounts.busy)
    }
    private func profileOverview(_ profile:AccountProfile)->some View {
        VStack(alignment:.leading,spacing:16){
            profileStatistics(profile)
            profilePublicControls
            profilePrivateControls
        }.transition(.offset(x:-18,y:0).combined(with:.opacity))
    }
    @ViewBuilder private var profileContent:some View {
        if let profile=accounts.profile{
            if editing{editor.transition(.offset(x:18,y:0).combined(with:.opacity))}
            else{profileOverview(profile)}
        }else{entry.modifier(ProfileArrival(delay:0.04))}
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
        ProfileBackdrop(palette:palette,appearance:activeAppearance,seed:BackdropVariation.seed(accounts.profile?.id ?? "profile"),motionPaused:viewingAvatar)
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
                SecureField(flow == .recover ? "New password":"Password",text:$password)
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
                    Text(flow.rawValue.uppercased()).font(.headline.weight(.heavy)).italic()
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
                        Text("Joined "+Date(timeIntervalSince1970:p.createdMs/1000).formatted(date:.abbreviated,time:.omitted))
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
                            Text(editNickname.isEmpty ? "Your nickname":editNickname).font(.custom("AvenirNext-Heavy",size:25)).lineLimit(2)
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
                        if SpectrumStyle.enabled{ProfileBackdrop(palette:palette,appearance:appearance,seed:0,compact:true)}
                    }
                if !SpectrumStyle.enabled{Text(editNickname.isEmpty ? "Your nickname":editNickname).font(.custom("AvenirNext-Heavy",size:28)).lineLimit(1)}
                if loadingImage{ProgressView()}
                if !avatarError.isEmpty{Text(avatarError).font(.caption).foregroundStyle(.secondary)}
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
            ProfileAppearanceEditor(appearance:$appearance,palette:palette)
            if let current=accounts.profile,current.revision != editingRevision{
                Button("Use latest profile"){editUsername=current.username;editNickname=current.nickname;chosenAvatar=current.avatar;chosenPhoto=current.avatarJpeg;editingRevision=current.revision;appearance=ProfileAppearance.decode(current.appearance).simplified}
                    .buttonStyle(ProfileButton(theme:theme,primary:false))
            }
            Button{
                accounts.saveProfile(username:editUsername,nickname:editNickname,avatar:chosenAvatar,photo:chosenPhoto,revision:editingRevision,appearance:appearance)
            }label:{
                if SpectrumStyle.enabled{SpectrumReadyLabel(title:"SAVE CHANGES",accent:SpectrumStyle.accent(accent),animateOnAppear:false)}
                else{Text("Save changes").font(.headline).frame(maxWidth:.infinity).padding(15)
                    .foregroundStyle(.black).background(accent,in:RoundedRectangle(cornerRadius:12))}
            }.buttonStyle(MenuMotionButtonStyle()).disabled(accounts.busy || loadingImage || editUsername.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || editNickname.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
        }.disabled(accounts.busy)
    }
    @ViewBuilder private func profileDisclosure<Content:View>(_ title:String,symbol:String,@ViewBuilder content:@escaping ()->Content)->some View{
        if SpectrumStyle.enabled{
            DisclosureGroup(title,content:content).disclosureGroupStyle(SpectrumDisclosureStyle(symbol:symbol,accent:SpectrumStyle.accent(accent)))
        }else{DisclosureGroup(title,content:content).modifier(ProfileCard(theme:theme))}
    }
    private func stats(_ s:AccountStats)->some View{
        VStack(spacing:10){
            ProfileSummary(stats:s,accent:accent)
            profileDisclosure("Detailed statistics",symbol:"chart.bar"){
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:8){
                    metric("Completed",s.completed.formatted())
                    metric("Average accuracy",s.accuracy.formatted(.percent.precision(.fractionLength(1))))
                    metric("Best combo",s.bestCombo.formatted())
                }.padding(.top,8)
            }.modifier(ProfileArrival(delay:0.39,x:0,y:0,pop:true))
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
        }.frame(maxWidth:.infinity,alignment:.leading).modifier(SpectrumProfileInnerCard(theme:theme))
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
            if !SpectrumStyle.enabled{Text("Records").font(.headline)}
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
        }.modifier(SpectrumProfileInnerCard(theme:theme))
    }
    private var matches:some View{
        VStack(alignment:.leading,spacing:10){
            if !SpectrumStyle.enabled{Text("Match history").font(.headline)}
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
        }.modifier(SpectrumProfileInnerCard(theme:theme))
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
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(danger ? ink:.white)
                if !detail.isEmpty{Text(detail).font(.caption2).foregroundStyle(.secondary)}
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
                Text(title).font(.custom("AvenirNext-Heavy",size:26)).italic().lineLimit(2)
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
                if !accounts.status.isEmpty{Text(accounts.status).font(.caption).foregroundStyle(.secondary)}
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
                securityHeader(action.rawValue.uppercased(),back:{changeSecurity(nil)})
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
                    Text(action.rawValue.uppercased()).font(.headline.weight(.heavy)).italic()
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
        currentPassword="";newPassword=""
        withAnimation(SpectrumStyle.enabled && !reduced ? .linear(duration:0.58):nil){security=nil}
    }
}

private struct ProfileSharedProgressKey:EnvironmentKey{
    static let defaultValue:Double?=nil
}
extension EnvironmentValues{
    var profileSharedProgress:Double?{
        get{self[ProfileSharedProgressKey.self]}
        set{self[ProfileSharedProgressKey.self]=newValue}
    }
}
// Keep the full line's final width and baseline while individual graphemes
// rise from below a fixed clip. A bounded stagger also handles long names.
private struct ProfileGlyphReveal:View,Animatable{
    let value:String
    let font:Font
    let ink:Color
    let lineHeight:CGFloat
    var progress:Double
    let delay:Double
    var leading=false
    var animatableData:Double{get{progress}set{progress=newValue}}
    var body:some View{
        Canvas{context,size in
            let letters=value.map{context.resolve(Text(String($0)).font(font).foregroundColor(ink))}
            guard !letters.isEmpty else{return}
            let sizes=letters.map{$0.measure(in:CGSize(width:1024,height:1024))}
            let width=max(1,sizes.reduce(CGFloat.zero){$0+$1.width})
            let height=max(1,sizes.map(\.height).max() ?? lineHeight)
            let scale=min(1,size.width/width)
            var layer=context
            layer.clip(to:Path(CGRect(origin:.zero,size:size)))
            layer.translateBy(x:leading ? 0:(size.width-width*scale)/2,y:(size.height-height*scale)/2)
            layer.scaleBy(x:scale,y:scale)
            var x:CGFloat=0
            let spread=min(0.15,Double(max(0,letters.count-1))*0.022)
            for i in letters.indices{
                let start=delay*0.72+spread*Double(i)/Double(max(1,letters.count-1))
                let t=ProfileMotion.clamp((progress-start)/0.40)
                if t>0{
                    var glyph=layer
                    glyph.opacity=ProfileMotion.ease(t/0.60)
                    let motion=ProfileMotion.spring(t,overshoot:0.09)
                    let lift=CGFloat(1-motion)*(height+6)
                    glyph.draw(letters[i],at:CGPoint(x:x,y:(height-sizes[i].height)/2+lift),anchor:.topLeading)
                }
                x+=sizes[i].width
            }
        }.frame(height:lineHeight).clipped()
         .accessibilityElement(children:.ignore).accessibilityLabel(Text(value))
    }
}
// Calendar text retains the system's localized date. Only numeric glyphs
// roll through a fixed-height window; punctuation and month names stay intact.
private struct ProfileCalendarDigit:View,Animatable{
    let digit:Int
    var position:Double
    var animatableData:Double{get{position}set{position=newValue}}
    var body:some View{
        let base=Int(floor(position))
        let fraction=position-Double(base)
        Text(String(digit)).font(.caption.monospacedDigit()).opacity(0)
            .overlay{
                GeometryReader{geo in
                    ZStack{
                        ForEach(-1...1,id:\.self){step in
                            Text(String(((base+step)%10+10)%10)).font(.caption.monospacedDigit())
                                .frame(width:geo.size.width,height:geo.size.height)
                                .offset(y:CGFloat(Double(step)-fraction)*geo.size.height)
                        }
                    }.frame(width:geo.size.width,height:geo.size.height).clipped()
                }
            }
    }
}
private struct ProfileJoinedDate:View,Animatable{
    let date:Date
    var progress:Double
    var animatableData:Double{get{progress}set{progress=newValue}}
    var body:some View{
        let value=date.formatted(date:.abbreviated,time:.omitted)
        let letters=Array(value)
        // Group contiguous numeric/non-numeric characters so the localized
        // month moves as one word, not as a sequence of individual letters.
        let chunks=letters.reduce(into:[String]()){parts,letter in
            let numeric=letter.wholeNumberValue != nil
            if let last=parts.last,let first=last.first,(first.wholeNumberValue != nil)==numeric{
                parts[parts.count-1].append(letter)
            }else{parts.append(String(letter))}
        }
        let lastNumber=chunks.lastIndex(where:{$0.first?.wholeNumberValue != nil}) ?? 0
        let labelPhase=ProfileMotion.clamp((progress-0.20)/0.45)
        let datePhase=ProfileMotion.clamp((progress-0.27)/0.64)
        HStack(spacing:4){
            Text("Joined").font(.caption)
                .opacity(ProfileMotion.ease(labelPhase))
                .offset(x:-22*CGFloat(1-ProfileMotion.bounce(labelPhase)))
            HStack(spacing:0){
                ForEach(chunks.indices,id:\.self){index in
                    let chunk=chunks[index]
                    if chunk.first?.wholeNumberValue != nil{
                        let digits=Array(chunk)
                        HStack(spacing:0){
                            ForEach(digits.indices,id:\.self){j in
                                if let digit=digits[j].wholeNumberValue,(0...9).contains(digit){
                                    let delay=Double(min(j,4))*0.035
                                    let t=ProfileMotion.ease((datePhase-delay)/max(0.01,1-delay))
                                    ProfileCalendarDigit(digit:digit,position:Double(digit)*t)
                                }else{Text(String(digits[j])).font(.caption)}
                            }
                        }
                    }else if index<lastNumber && chunk.contains(where:{$0.isLetter}){
                        let t=ProfileMotion.clamp((progress-0.23)/0.55)
                        Text(chunk).font(.caption)
                            .opacity(ProfileMotion.ease(t))
                            .offset(x:22*CGFloat(1-ProfileMotion.bounce(t)))
                    }else{
                        Text(chunk).font(.caption)
                    }
                }
            }.opacity(ProfileMotion.ease(datePhase/0.4))
        }.foregroundStyle(.secondary)
         .accessibilityElement(children:.ignore).accessibilityLabel(Text("Joined "+value))
    }
}
struct ProfileArrivalFrame:AnimatableModifier{
    var progress:Double
    var delay:Double=0
    var shared=false
    var x:CGFloat=0
    var y:CGFloat=18
    var pop=false
    var animatableData:Double{get{progress}set{progress=newValue}}
    func body(content:Content)->some View{
        if shared{
            // Fixed-layout transforms only: quick reveal, a visible
            // overshoot, then a short damped settle. Alpha is monotonic.
            let start=delay*0.72
            let span=min(pop ? 0.43:0.40,1-start)
            let phase=ProfileMotion.clamp((progress-start)/max(0.01,span))
            let lift=ProfileMotion.spring(phase,overshoot:pop ? 0.20:0.12)
            let travel=CGFloat(1-lift)
            content.opacity(ProfileMotion.portal(phase/0.58))
                .scaleEffect(pop ? 1-0.18*travel:1-0.035*travel)
                .offset(x:x*travel,y:y*travel)
        }else{
            let t=KineticMotion.curve(progress)
            content.opacity(t).offset(y:CGFloat(1-t)*10)
        }
    }
}
extension AnyTransition{
    static var roomArrival:AnyTransition{
        .asymmetric(insertion:.modifier(active:ProfileArrivalFrame(progress:0),identity:ProfileArrivalFrame(progress:1)),removal:.identity)
    }
}
// Profile children use the screen's phase; isolated visitor/lobby items
// retain one-shot animations without starting a second profile timeline.
struct ProfileArrival:ViewModifier {
    var delay:Double=0
    var x:CGFloat=0
    var y:CGFloat=18
    var pop=false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.profileSharedProgress) private var sharedProgress
    @State private var entered=0.0
    func body(content:Content)->some View{
        content.modifier(ProfileArrivalFrame(progress:reduced ? 1:(sharedProgress ?? entered),delay:sharedProgress == nil ? 0:delay,shared:sharedProgress != nil,x:x,y:y,pop:pop))
            .animation(reduced || sharedProgress != nil ? nil:.linear(duration:0.30).delay(delay),value:entered)
            .onAppear{if sharedProgress == nil && entered==0{entered=1}}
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
        guard (BackdropVariation.presets+["Auto","Off"]).contains(decoded.preset),
              [decoded.density,decoded.speed,decoded.opacity,decoded.size].allSatisfy({$0.isFinite && (0...1).contains($0)}) else{return Self()}
        return decoded
    }
    var simplified:Self{
        var result=self;result.preset=(BackdropVariation.presets+["Auto","Off"]).contains(preset) ? preset:"Classic";return result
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
struct ProfileBackdrop:View {
    let palette:ThemeStyle.Palette
    let appearance:ProfileAppearance
    let seed:Int
    var motionPaused=false
    var compact=false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    var body:some View {
        let accent=appearance.accent(palette)
        let second=ProfileAppearance.color(appearance.secondary) ?? palette.accentDeep
        ZStack{
            Color.black
            LinearGradient(colors:[ProfileAppearance.color(appearance.primary) ?? palette.accent,second,palette.screen],startPoint:.topLeading,endPoint:.bottomTrailing)
            Color.black.opacity(0.68)
            if appearance.preset != "Off" && appearance.density>0 && appearance.opacity>0 {
                TimelineView(.animation(minimumInterval:1.0/30,paused:motionPaused || reduced || phase != .active || appearance.speed==0)){timeline in
                    let time=reduced ? 0:max(0,timeline.date.timeIntervalSince(ProfileMotion.backgroundEpoch))*appearance.speed*2
                    Canvas{ctx,size in
                        var layer=ctx
                        layer.opacity=appearance.opacity
                        let scale=(0.55+appearance.size*0.9)*(compact ? 0.65:1)
                        let backdrop=TileBackdrop(clock:time,progress:0,combo:0,effect:nil,beatPulse:0,particleSeed:seed,
                            previewPreset:appearance.preset,previewTheme:"Classic",profileDensity:appearance.density*(compact ? 0.65:1),
                            profileTint:ProfileAppearance.color(appearance.particleColor) ?? accent,profileSize:scale)
                        backdrop.drawParticles(layer,size:size,time:time,theme:"Classic")
                    }
                }
            }
        }.ignoresSafeArea(edges:compact ? []:.all).allowsHitTesting(false).accessibilityHidden(true)
    }
}
private struct ProfileAppearanceEditor:View {
    @Binding var appearance:ProfileAppearance
    let palette:ThemeStyle.Palette
    @Environment(\.profileAccent) private var profileAccent
    private var accent:Color{profileAccent ?? palette.accent}
    private var automatic:Bool{appearance.primary==nil && appearance.secondary==nil}
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var effectsExpanded=false
    private let swatches=["#8BCBE7","#A98CF2","#ECA1C6","#9AD9AF","#EBC58B","#B6C5DA"]
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            Text(SpectrumStyle.enabled ? "APPEARANCE":"Appearance").font(.title3.bold()).modifier(SpectrumConditionalItalic(enabled:SpectrumStyle.enabled))
            if SpectrumStyle.enabled{
                SpectrumSegments(labels:["Adaptive","Custom colors"],icons:[],selected:automatic ? 0:1,accent:SpectrumStyle.accent(accent),height:52){i in
                    if i==0{appearance.primary=nil;appearance.secondary=nil}
                    else{appearance.primary=appearance.primary ?? ProfileAppearance.hex(palette.accent);appearance.secondary=appearance.secondary ?? ProfileAppearance.hex(palette.accentDeep)}
                }
                Text(automatic ? "Colors from your avatar":"Choose your own palette").font(.caption).foregroundStyle(.secondary)
            }else{
            option("Adaptive","Colors from your avatar","wand.and.stars",automatic){
                appearance.primary=nil;appearance.secondary=nil
            }
            option("Custom colors","Choose your own palette","paintpalette",!automatic){
                appearance.primary=appearance.primary ?? ProfileAppearance.hex(palette.accent)
                appearance.secondary=appearance.secondary ?? ProfileAppearance.hex(palette.accentDeep)
            }
            }
            if !automatic{
                HStack(spacing:8){
                    ForEach(swatches,id:\.self){hex in
                        Button{appearance.primary=hex;appearance.secondary=nil}label:{
                            Circle().fill(ProfileAppearance.color(hex) ?? .white).frame(width:33,height:33).padding(2)
                                .overlay{Circle().strokeBorder(appearance.primary==hex ? Color.white:.clear,lineWidth:2)}
                        }.buttonStyle(MenuMotionButtonStyle()).accessibilityLabel(hex)
                    }
                }.frame(maxWidth:.infinity)
                ColorPicker("Primary color",selection:Binding(get:{ProfileAppearance.color(appearance.primary) ?? palette.accent},set:{appearance.primary=ProfileAppearance.hex($0)}),supportsOpacity:false)
                    .padding(12).background(Color.black.opacity(0.22),in:RoundedRectangle(cornerRadius:10))
                ColorPicker("Secondary color",selection:Binding(get:{ProfileAppearance.color(appearance.secondary) ?? palette.accentDeep},set:{appearance.secondary=ProfileAppearance.hex($0)}),supportsOpacity:false)
                    .padding(12).background(Color.black.opacity(0.22),in:RoundedRectangle(cornerRadius:10))
            }
            VStack(alignment:.leading,spacing:10){
                Button{
                    withAnimation(reduced ? nil:.easeInOut(duration:0.25)){effectsExpanded.toggle()}
                }label:{
                    HStack(spacing:10){
                        Image(systemName:"sparkles").foregroundStyle(accent)
                        Text("Background effects").font(.subheadline.bold()).foregroundStyle(.white)
                        Spacer()
                        Text(appearance.preset).font(.caption.bold()).foregroundStyle(accent)
                        Image(systemName:"chevron.down").font(.caption.bold()).rotationEffect(.degrees(effectsExpanded ? 180:0)).foregroundStyle(.secondary)
                    }.padding(.horizontal,SpectrumStyle.enabled ? 10:0).frame(minHeight:44)
                        .background(SpectrumStyle.enabled ? SpectrumStyle.base:Color.clear)
                }.buttonStyle(MenuMotionButtonStyle())
                .accessibilityLabel("Background effects: "+appearance.preset)
                if effectsExpanded{
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:3),spacing:9){
                        ForEach(["Off","Auto"]+BackdropVariation.presets,id:\.self){preset in
                            Button{
                                withAnimation(reduced ? nil:.easeOut(duration:0.2)){appearance.preset=preset}
                            }label:{
                                VStack(spacing:5){
                                    ZStack{
                                        Color.black.opacity(0.25)
                                        if preset=="Off"{Image(systemName:"nosign").font(.title3).foregroundStyle(.secondary)}
                                        else{
                                            TileBackdrop(clock:9.4,progress:0,combo:0,effect:nil,beatPulse:0,particleSeed:preset=="Auto" ? 11:0,previewPreset:preset,previewTheme:"Classic",profileDensity:0.6,profileTint:accent)
                                            if preset=="Auto"{Image(systemName:"shuffle").font(.headline).foregroundStyle(.white)}
                                        }
                                    }.frame(height:54).clipShape(RoundedRectangle(cornerRadius:SpectrumStyle.enabled ? 0:7)).allowsHitTesting(false)
                                    if SpectrumStyle.enabled{
                                        SpectrumSettingCaption(title:preset,selected:appearance.preset==preset,accent:SpectrumStyle.accent(accent))
                                    }else{
                                        Text(preset).font(.caption2.bold()).foregroundStyle(appearance.preset==preset ? accent:.white)
                                    }
                                }.modifier(SpectrumSettingsCardModifier(selected:appearance.preset==preset,accent:SpectrumStyle.accent(accent),spectrum:SpectrumStyle.enabled))
                            }.buttonStyle(MenuMotionButtonStyle())
                             .accessibilityAddTraits(appearance.preset==preset ? .isSelected:[])
                        }
                    }.transition(.opacity.combined(with:.offset(y:-6)))
                    ColorPicker("Particle color",selection:Binding(get:{ProfileAppearance.color(appearance.particleColor) ?? accent},set:{appearance.particleColor=ProfileAppearance.hex($0)}),supportsOpacity:false)
                    Button("Use automatic particle color"){appearance.particleColor=nil}.font(.caption)
                    VStack(alignment:.leading,spacing:8){
                        LabeledContent("Density",value:"\(Int(appearance.density*100))%");SpectrumValueSlider(value:$appearance.density,bounds:0...1,accent:accent,label:"density")
                        LabeledContent("Speed",value:"\(Int(appearance.speed*100))%");SpectrumValueSlider(value:$appearance.speed,bounds:0...1,accent:accent,label:"speed")
                        LabeledContent("Size",value:"\(Int(appearance.size*100))%");SpectrumValueSlider(value:$appearance.size,bounds:0...1,accent:accent,label:"size")
                        LabeledContent("Opacity",value:"\(Int(appearance.opacity*100))%");SpectrumValueSlider(value:$appearance.opacity,bounds:0...1,accent:accent,label:"opacity")
                    }.tint(accent)
                }
            }.padding(13).background(SpectrumStyle.enabled ? SpectrumStyle.surface:Color.black.opacity(0.24),in:RoundedRectangle(cornerRadius:SpectrumStyle.enabled ? 0:12))

        }
    }
    private func option(_ title:String,_ subtitle:String,_ icon:String,_ selected:Bool,action:@escaping ()->Void)->some View{
        Button{withAnimation(reduced ? nil:.easeInOut(duration:0.22)){action()}}label:{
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
        }.buttonStyle(RippleButtonStyle(color:accent))
    }
}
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
                            Text("PLAYER PROFILE").font(.custom("AvenirNext-Heavy",size:25)).italic()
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
                            Text(profile?.nickname ?? member.name).font(.custom("AvenirNext-Heavy",size:40)).italic()
                                .lineLimit(2).minimumScaleFactor(0.55).modifier(ProfileArrival(delay:0.03,x:-18,y:0))
                            if let profile{
                                Text("@"+profile.username).font(.subheadline).foregroundStyle(SpectrumStyle.accent(appearance.accent(palette)))
                                    .lineLimit(1).minimumScaleFactor(0.65).modifier(ProfileArrival(delay:0.04))
                                Text("Joined "+Date(timeIntervalSince1970:profile.createdMs/1000).formatted(date:.abbreviated,time:.omitted))
                                    .font(.caption).foregroundStyle(.secondary).modifier(ProfileArrival(delay:0.06))
                            }
                        }.frame(maxWidth:.infinity,alignment:.leading).layoutPriority(1)
                        visitorAvatar(appearance)
                    }.padding(.vertical,10)
                    Rectangle().fill(Color.white.opacity(0.18)).frame(height:1)
                    if let profile{
                        if let stats{ProfileSummary(stats:stats,accent:appearance.accent(palette))}
                        if let social{SocialProfileActions(store:social,accounts:accounts,profile:profile,accent:appearance.accent(palette),invite:onSocialInvite)}
                    }else if error.isEmpty{ProgressView()}else{Text(error).font(.caption).foregroundStyle(.secondary)}
                }else{
                visitorAvatar(appearance)
                Text(profile?.nickname ?? member.name).font(.custom("AvenirNext-Heavy",size:32)).modifier(ProfileArrival(delay:0.03))
                if let profile {
                    Text("@"+profile.username).foregroundStyle(appearance.accent(palette)).modifier(ProfileArrival(delay:0.04))
                    Text("Joined "+Date(timeIntervalSince1970:profile.createdMs/1000).formatted(date:.abbreviated,time:.omitted)).font(.caption).foregroundStyle(.secondary).modifier(ProfileArrival(delay:0.06))
                    if let social{SocialProfileActions(store:social,accounts:accounts,profile:profile,accent:appearance.accent(palette),invite:onSocialInvite)}
                    if let stats{ProfileSummary(stats:stats,accent:appearance.accent(palette)).padding(.top,15)}
                }else if error.isEmpty{ProgressView()}else{Text(error).font(.caption).foregroundStyle(.secondary)}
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

// Own-profile counters use the transition phase directly. Other screens
// retain their original RollingNumber behavior.
private struct ProfileRollingValue:View{
    let value:Int
    var grouped=false
    let delay:Double
    private var size:CGFloat{SpectrumStyle.enabled ? 25:17}
    @Environment(\.profileSharedProgress) private var progress
    var body:some View{
        if let progress{
            ProfileRollingFrame(value:value,grouped:grouped,delay:delay,progress:progress,size:size)
        }else{
            RollingNumber(value:value,size:size,grouped:grouped,animateEntry:true)
        }
    }
}
private struct ProfileRollingFrame:View,Animatable{
    let value:Int
    let grouped:Bool
    let delay:Double
    var progress:Double
    var size:CGFloat=17
    var animatableData:Double{get{progress}set{progress=newValue}}
    var body:some View{
            let digits=Array(String(max(0,value)).reversed()).compactMap{$0.wholeNumberValue}
            HStack(spacing:0){
                ForEach(Array(digits.indices.reversed()),id:\.self){i in
                    let start=delay+0.07+Double(min(5,i))*0.018
                    let t=ProfileMotion.portal((progress-start)/max(0.01,min(0.43,1-start)))
                    RollingDigit(position:Double(digits[i])*t,size:size)
                    if grouped && i>0 && i%3==0{Text(",").font(.system(size:size,weight:.heavy,design:.rounded))}
                }
            }.fixedSize(horizontal:true,vertical:false)
             .transaction{$0.animation=nil}
    }
}
private struct ProfileSummary:View {
    let stats:AccountStats
    let accent:Color
    private var time:String{
        stats.seconds>=3600 ? String(format:"%.1f h",Double(stats.seconds)/3600):"\(stats.seconds/60) min"
    }
    private var editorial:Bool{SpectrumStyle.enabled}
    var body:some View {
        VStack(spacing:10){
            if let xp=stats.xp{ProfileLevelCard(xp:xp,today:stats.xpToday,accent:accent)}
            let layout:AnyLayout=editorial ? AnyLayout(VStackLayout(spacing:0)):AnyLayout(HStackLayout(spacing:8))
            layout{
            cell("clock",time,"Play time",delay:0.23,x:-28,y:0){
                HStack(spacing:1){
                    if stats.seconds>=3600{
                        let tenths=Int((Double(stats.seconds)/360).rounded())
                        ProfileRollingValue(value:tenths/10,delay:0.23)
                        Text(".").font(.system(size:editorial ? 25:17,weight:.heavy,design:.rounded))
                        ProfileRollingValue(value:tenths%10,delay:0.23)
                        Text(" h").font(.system(size:editorial ? 17:14,weight:.bold))
                    }else{
                        ProfileRollingValue(value:max(0,stats.seconds/60),delay:0.23)
                        Text(" min").font(.system(size:editorial ? 17:14,weight:.bold))
                    }
                }
            }
            cell("music.note",stats.played.formatted(),"Played",delay:0.29,x:0,y:24){
                ProfileRollingValue(value:stats.played,grouped:true,delay:0.29)
            }
            cell("trophy",stats.wins.formatted(),"Online wins",delay:0.35,x:28,y:0){
                ProfileRollingValue(value:stats.wins,grouped:true,delay:0.35)
            }
            }.padding(.horizontal,editorial ? 12:0).padding(.vertical,editorial ? 6:0)
                .background(editorial ? Color(red:0.941,green:0.937,blue:0.906):Color.clear)
        }
    }
    @ViewBuilder private func cell<Value:View>(_ icon:String,_ value:String,_ title:String,delay:Double,x:CGFloat,y:CGFloat,@ViewBuilder number:()->Value)->some View {
        if editorial{
            let dark=Color(red:0.067,green:0.075,blue:0.063)
            HStack(spacing:12){
                SpectrumIcon(symbol:icon,size:19).foregroundStyle(dark).frame(width:22)
                Text(title.uppercased()).font(.caption.weight(.semibold))
                    .foregroundStyle(Color(red:0.27,green:0.29,blue:0.25)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength:4)
                ViewThatFits(in:.horizontal){
                    number()
                    Text(value).font(.system(size:25,weight:.heavy)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                }.foregroundStyle(dark)
            }.frame(minHeight:55)
                .overlay(alignment:.bottom){
                    if icon != "trophy"{Rectangle().fill(dark.opacity(0.13)).frame(height:1)}
                }
                .accessibilityElement(children:.ignore).accessibilityLabel(title+": "+value)
                .modifier(ProfileArrival(delay:delay,x:16,y:0))
        }else{
        VStack(spacing:7){
            Image(systemName:icon).font(.headline).foregroundStyle(accent)
            ViewThatFits(in:.horizontal){
                number()
                Text(value).font(.title3.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
            }
            Text(title).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
        }.padding(.vertical,14).frame(maxWidth:.infinity)
         .background(Color.black.opacity(0.32),in:RoundedRectangle(cornerRadius:13))
         .overlay{RoundedRectangle(cornerRadius:13).strokeBorder(.white.opacity(0.10))}
         .accessibilityElement(children:.ignore).accessibilityLabel(title+": "+value)
         .modifier(ProfileArrival(delay:delay,x:x,y:y))
        }
    }
}


private struct ProfileLevelCard:View {
    let xp:Int
    let today:Int?
    let accent:Color
    @Environment(\.profileSharedProgress) private var sharedProgress
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var entered=false
    private var displayedFraction:Double{
        guard SpectrumStyle.enabled && !reduced else{return fraction}
        if let sharedProgress{return fraction*ProfileMotion.ease(max(0,min(1,(sharedProgress-0.16)/0.70)))}
        return entered ? fraction:0
    }
    private var level:Int{PlayerLevel.level(xp)}
    private var start:Int{PlayerLevel.threshold(level)}
    private var end:Int{PlayerLevel.threshold(min(100,level+1))}
    private var fraction:Double{level>=100 ? 1:min(1,max(0,Double(xp-start)/Double(max(1,end-start))))}
    var body:some View {
        VStack(alignment:.leading,spacing:9){
            HStack{
                if SpectrumStyle.enabled{
                    Text("LEVEL "+String(format:"%02d",level)).font(.custom("AvenirNext-Heavy",size:22)).italic()
                        .foregroundStyle(SpectrumStyle.accent(accent))
                }else{Label("LEVEL \(level)",systemImage:"bolt.fill").font(.headline.weight(.heavy)).foregroundStyle(accent)}
                Spacer()
                Text("\(xp.formatted()) XP").font(.subheadline.bold().monospacedDigit())
            }
            GeometryReader{geo in
                ZStack(alignment:.leading){
                    if SpectrumStyle.enabled{
                        Rectangle().fill(SpectrumStyle.base)
                        SpectrumSlant(left:0,right:0.12).fill(SpectrumStyle.accent(accent))
                            .frame(width:geo.size.width*CGFloat(displayedFraction))
                    }else{
                        Capsule().fill(Color.white.opacity(0.12))
                        Capsule().fill(LinearGradient(colors:[accent.opacity(0.55),accent],startPoint:.leading,endPoint:.trailing))
                            .frame(width:geo.size.width*CGFloat(fraction))
                    }
                }
            }.frame(height:SpectrumStyle.enabled ? 8:7)
            HStack{
                Text(level>=100 ? "Maximum level":"\(max(0,end-xp).formatted()) XP to level \(level+1)")
                Spacer()
                if let today{Text("\(today)/600 today")}
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }.padding(14)
        .background(SpectrumStyle.enabled ? SpectrumStyle.surface:Color.black.opacity(0.32),in:RoundedRectangle(cornerRadius:SpectrumStyle.enabled ? 0:13))
        .overlay{if !SpectrumStyle.enabled{RoundedRectangle(cornerRadius:13).strokeBorder(.white.opacity(0.10))}}
        .modifier(ProfileArrival(delay:0.21,x:0,y:8))
        .onAppear{
            guard SpectrumStyle.enabled && sharedProgress == nil && !reduced else{entered=true;return}
            withAnimation(SpectrumStyle.motion(0.70)){entered=true}
        }
        .animation(SpectrumStyle.enabled && sharedProgress == nil && !reduced ? SpectrumStyle.motion(0.35):nil,value:fraction)
    }
}

private struct AvatarCropSource:Identifiable {
    let id=UUID()
    let image:UIImage
}

// Transform in normalized crop coordinates so the preview and the 256px
// export agree on every screen size. A circle fits if its center stays at
// least one radius from each edge of the rotated image.
private struct AvatarCropEditor:View {
    let image:UIImage
    let accent:Color
    let onSave:(String)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var zoom=1.0
    @State private var angle=0.0
    @State private var mirrorX=false
    @State private var mirrorY=false
    @State private var offset=CGSize.zero
    @GestureState private var drag=CGSize.zero
    @GestureState private var pinch:CGFloat=1
    @State private var error=""
    private func dimensions(_ z:Double)->CGSize {
        let width=max(1,image.size.width),height=max(1,image.size.height)
        let base=CGFloat(z)/min(width,height)
        return CGSize(width:width*base,height:height*base)
    }
    private func bounded(_ value:CGSize,_ z:Double)->CGSize{
        let d=dimensions(z),r=CGFloat(angle*Double.pi/180)
        let c=cos(r),s=sin(r)
        let x=value.width*c+value.height*s,y = -value.width*s+value.height*c
        let bx=max(0,(d.width-1)/2),by=max(0,(d.height-1)/2)
        let xx=max(-bx,min(bx,x)),yy=max(-by,min(by,y))
        return CGSize(width:xx*c-yy*s,height:xx*s+yy*c)
    }
    private func normalizedAngle(_ value:Double)->Double{
        var v=value.truncatingRemainder(dividingBy:360)
        if v>180{v-=360};if v < -180{v+=360}
        return v
    }
    private func save(){
        do{
            let d=dimensions(zoom),o=bounded(offset,zoom),side:CGFloat=256
            let format=UIGraphicsImageRendererFormat();format.scale=1;format.opaque=true
            let rendered=UIGraphicsImageRenderer(size:CGSize(width:side,height:side),format:format).image{renderer in
                let ctx=renderer.cgContext
                ctx.setFillColor(UIColor.black.cgColor)
                ctx.fill(CGRect(x:0,y:0,width:side,height:side))
                ctx.addEllipse(in:CGRect(x:0,y:0,width:side,height:side));ctx.clip()
                ctx.translateBy(x:side*(0.5+o.width),y:side*(0.5+o.height))
                ctx.rotate(by:CGFloat(angle*Double.pi/180))
                ctx.scaleBy(x:mirrorX ? -1:1,y:mirrorY ? -1:1)
                image.draw(in:CGRect(x:-side*d.width/2,y:-side*d.height/2,width:side*d.width,height:side*d.height))
            }
            guard let data=rendered.jpegData(compressionQuality:0.95)else{throw CocoaError(.fileWriteUnknown)}
            let value=try AccountAvatarImage.encode(data)
            onSave(value);dismiss()
        }catch{self.error=error.localizedDescription}
    }
    private func preview(_ side:CGFloat)->some View {
        let z=min(5,max(1,zoom*Double(pinch))),d=dimensions(z)
        let o=bounded(CGSize(width:offset.width+drag.width/side,height:offset.height+drag.height/side),z)
        return ZStack{
            Color.black
            Image(uiImage:image).resizable()
                .frame(width:side*d.width,height:side*d.height)
                .scaleEffect(x:mirrorX ? -1:1,y:mirrorY ? -1:1)
                .rotationEffect(.degrees(angle))
                .offset(x:side*o.width,y:side*o.height)
                .frame(width:side,height:side).clipped()
        }.frame(width:side,height:side).clipShape(Circle())
            .overlay{Circle().strokeBorder(accent,lineWidth:2).allowsHitTesting(false)}
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance:0).updating($drag){v,state,_ in state=v.translation}
                .onEnded{v in
                    offset=bounded(CGSize(width:offset.width+v.translation.width/side,height:offset.height+v.translation.height/side),zoom)
                })
            .simultaneousGesture(MagnificationGesture().updating($pinch){v,state,_ in state=v}
                .onEnded{v in zoom=min(5,max(1,zoom*Double(v)));offset=bounded(offset,zoom)})
            .accessibilityLabel("Circular avatar crop")
    }
    var body:some View {
        NavigationStack {
            ScrollView{
                VStack(spacing:22){
                    GeometryReader{geo in
                        preview(max(1,min(geo.size.width,geo.size.height))).frame(maxWidth:.infinity,maxHeight:.infinity)
                    }.frame(height:300).background(SpectrumStyle.enabled ? SpectrumStyle.surface:Color.clear)
                    Text("Drag to move · Pinch to zoom").font(.caption).foregroundStyle(.secondary)
                    VStack(alignment:.leading,spacing:8){
                        HStack{Text("Zoom");Spacer();Text(String(format:"%.1f×",zoom)).monospacedDigit()}
                        SpectrumValueSlider(value:$zoom,bounds:1...5,accent:accent,label:"Zoom")
                        HStack{Text("Rotation");Spacer();Text("\(Int(angle.rounded()))°").monospacedDigit()}
                        SpectrumValueSlider(value:$angle,bounds:-180...180,step:1,accent:accent,label:"Rotation")
                    }
                    HStack(spacing:12){
                        tool("Rotate left","rotate.left"){angle=normalizedAngle(angle-90)}
                        tool("Rotate right","rotate.right"){angle=normalizedAngle(angle+90)}
                        tool("Flip horizontal","arrow.left.and.right",selected:mirrorX){mirrorX.toggle()}
                        tool("Flip vertical","arrow.up.and.down",selected:mirrorY){mirrorY.toggle()}
                    }
                    Button("Reset crop"){zoom=1;angle=0;mirrorX=false;mirrorY=false;offset = .zero}
                        .font(.subheadline.bold()).frame(minHeight:44).buttonStyle(MenuMotionButtonStyle())
                    if SpectrumStyle.enabled{
                        Button(action:save){SpectrumReadyLabel(title:"DONE",accent:SpectrumStyle.accent(accent),animateOnAppear:false)}.buttonStyle(MenuMotionButtonStyle())
                    }
                    if !error.isEmpty{Text(error).font(.caption).foregroundStyle(.red)}
                }.padding(20)
            }.background((SpectrumStyle.enabled ? SpectrumStyle.base:Color.clear).ignoresSafeArea()).navigationTitle(SpectrumStyle.enabled ? "CROP AVATAR":"Crop avatar").navigationBarTitleDisplayMode(.inline)
            .toolbar{
                ToolbarItem(placement:.cancellationAction){Button("Cancel"){dismiss()}}
                ToolbarItem(placement:.confirmationAction){if !SpectrumStyle.enabled{Button("Done",action:save).bold()}}
            }
            .onChange(of:zoom){_ in offset=bounded(offset,zoom)}
            .onChange(of:angle){_ in offset=bounded(offset,zoom)}
        }.tint(accent).preferredColorScheme(.dark)
    }
    private func tool(_ title:String,_ symbol:String,selected:Bool=false,action:@escaping()->Void)->some View {
        Button(action:action){
            VStack(spacing:6){
                Image(systemName:symbol).font(.title2)
                Text(title).font(.caption2).lineLimit(2).multilineTextAlignment(.center)
            }.frame(maxWidth:.infinity).frame(height:66)
                .foregroundStyle(selected ? Color.black:Color.white)
                .background(selected ? accent:(SpectrumStyle.enabled ? SpectrumStyle.surface:Color.white.opacity(0.09)),in:RoundedRectangle(cornerRadius:SpectrumStyle.enabled ? 0:10))
        }.buttonStyle(MenuMotionButtonStyle())
    }
}


// Recovery codes are server-issued, one-time secrets. Never persist them in
// settings, logs, analytics or a temporary export directory.
private enum SpectrumRecoveryFormat:String,CaseIterable,Identifiable{
    case txt="TXT",pdf="PDF",png="PNG"
    var id:String{rawValue}
    var detail:String{switch self{case .txt:return "Text file";case .pdf:return "Document";case .png:return "Image"}}
    var type:UTType{switch self{case .txt:return .plainText;case .pdf:return .pdf;case .png:return .png}}
    var symbol:String{self == .png ? "photo":"doc.text"}
}
private struct SpectrumRecoveryDocument:FileDocument{
    static var readableContentTypes:[UTType]{[.plainText,.pdf,.png]}
    var data:Data
    init(data:Data){self.data=data}
    init(configuration:ReadConfiguration)throws{
        guard let data=configuration.file.regularFileContents else{throw CocoaError(.fileReadCorruptFile)}
        self.data=data
    }
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper{FileWrapper(regularFileWithContents:data)}
}
private enum SpectrumRecoveryExport{
    static func text(_ codes:[String],username:String)->String{
        "MAGIC TILES — RECOVERY CODES\n@"+username+"\n\n"+codes.joined(separator:"\n")+"\n\nEach code works once. Keep these private.\n"
    }
    @MainActor static func data(_ format:SpectrumRecoveryFormat,codes:[String],username:String)throws->Data{
        let content=text(codes,username:username)
        if format == .txt{return Data(content.utf8)}
        let font=UIFont.monospacedSystemFont(ofSize:14,weight:.medium)
        let attributes:[NSAttributedString.Key:Any]=[.font:font,.foregroundColor:UIColor.black]
        let paragraphs=content.components(separatedBy:"\n")
        // PDF paginates without truncating; PNG expands to fit all issued codes.
        let width:CGFloat=612,margin:CGFloat=36,line:CGFloat=22
        func draw(_ lines:ArraySlice<String>,at startY:CGFloat){
            for (i,value) in lines.enumerated(){
                (value as NSString).draw(at:CGPoint(x:margin,y:startY+CGFloat(i)*line),withAttributes:attributes)
            }
        }
        if format == .pdf{
            let bounds=CGRect(x:0,y:0,width:width,height:792)
            return UIGraphicsPDFRenderer(bounds:bounds).pdfData{ctx in
                let rows=max(1,Int((bounds.height-margin*2)/line))
                for start in stride(from:0,to:paragraphs.count,by:rows){
                    ctx.beginPage()
                    UIColor.white.setFill();ctx.cgContext.fill(bounds)
                    draw(paragraphs[start..<min(start+rows,paragraphs.count)],at:margin)
                }
            }
        }
        let bounds=CGRect(x:0,y:0,width:width,height:max(180,margin*2+CGFloat(paragraphs.count)*line))
        let config=UIGraphicsImageRendererFormat();config.scale=2;config.opaque=true
        let image=UIGraphicsImageRenderer(size:bounds.size,format:config).image{ctx in
            UIColor.white.setFill();ctx.fill(bounds)
            draw(paragraphs[...],at:margin)
        }
        guard let bytes=image.pngData() else{throw CocoaError(.fileWriteUnknown)}
        return bytes
    }
}
private struct SpectrumRecoveryCodesScreen:View{
    let codes:[String]
    let username:String
    let accent:Color
    let created:Bool
    let finish:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var format:SpectrumRecoveryFormat = .pdf
    @State private var acknowledged=false
    @State private var exporting=false
    @State private var document:SpectrumRecoveryDocument?
    @State private var message=""
    @State private var error=false
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:12){
                Text("MAGIC TILES / SPECTRUM").font(.caption2.bold()).tracking(1).foregroundStyle(.secondary)
                Text("RECOVERY CODES").font(.custom("AvenirNext-Heavy",size:29)).italic()
                HStack(alignment:.top,spacing:10){
                    SpectrumIcon(symbol:"checkmark.shield",size:22).foregroundStyle(accent)
                    VStack(alignment:.leading,spacing:5){
                        Text(created ? "Account created":"Recovery codes issued").font(.subheadline.bold())
                        Text("Save your recovery codes now. Each code works only once.").font(.caption).foregroundStyle(.secondary)
                    };Spacer(minLength:0)
                }.padding(12).background(SpectrumStyle.surface).overlay(alignment:.leading){Rectangle().fill(accent).frame(width:2)}
                LazyVGrid(columns:[GridItem(.adaptive(minimum:135),spacing:6)],spacing:6){
                    ForEach(Array(codes.enumerated()),id:\.offset){entry in
                        HStack(spacing:6){
                            Text(String(format:"%02d",entry.offset+1)).font(.caption2).foregroundStyle(.secondary)
                            Text(entry.element).font(.system(.caption,design:.monospaced).weight(.semibold))
                                .lineLimit(2).minimumScaleFactor(0.65).textSelection(.enabled).privacySensitive()
                            Spacer(minLength:0)
                        }.padding(8).frame(minHeight:44).background(SpectrumStyle.base)
                    }
                }.padding(8).background(SpectrumStyle.surface)
                Text("SAVE YOUR CODES").font(.headline.weight(.heavy)).italic().padding(.top,6)
                HStack(spacing:8){
                    ForEach(SpectrumRecoveryFormat.allCases){item in
                        Button{format=item}label:{
                            VStack(spacing:7){
                                SpectrumIcon(symbol:item.symbol,size:28).foregroundStyle(accent).frame(height:34)
                                SpectrumSettingCaption(title:item.rawValue,selected:format==item,accent:accent,large:true)
                                Text(item.detail).font(.caption2).foregroundStyle(.secondary)
                            }.padding(.vertical,6).frame(maxWidth:.infinity)
                                .modifier(SpectrumSettingsChoice(selected:format==item,accent:accent))
                        }.buttonStyle(MenuMotionButtonStyle()).disabled(exporting)
                            .accessibilityAddTraits(format==item ? .isSelected:[])
                    }
                }
                Button{
                    // Local-only pasteboard, short expiry, no Universal Clipboard transfer.
                    UIPasteboard.general.setItems([[UTType.plainText.identifier:codes.joined(separator:"\n")]],
                        options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(120)])
                    error=false;message="Codes copied. Clipboard expires in two minutes."
                }label:{
                    HStack{SpectrumIcon(symbol:"doc.on.doc",size:18);Text("Copy all codes").font(.subheadline.bold());Spacer()}
                        .foregroundStyle(.white).padding(12).frame(minHeight:44).background(SpectrumStyle.surface)
                }.buttonStyle(MenuMotionButtonStyle()).disabled(codes.isEmpty)
                Button{
                    do{
                        document=SpectrumRecoveryDocument(data:try SpectrumRecoveryExport.data(format,codes:codes,username:username))
                        message="";error=false;exporting=true
                    }catch{self.error=true;message="Could not create the file."}
                }label:{SpectrumReadyLabel(title:"SAVE AS "+format.rawValue,accent:accent,animateOnAppear:false)}
                    .buttonStyle(MenuMotionButtonStyle()).disabled(exporting || codes.isEmpty)
                if !message.isEmpty{Text(message).font(.caption).foregroundStyle(error ? ThemeStyle.miss:.secondary)}
                Button{
                    withAnimation(reduced ? nil:.spring(response:0.26,dampingFraction:0.73)){acknowledged.toggle()}
                }label:{
                    HStack(spacing:10){
                        ZStack{
                            Rectangle().fill(acknowledged ? accent:SpectrumStyle.surface)
                            Rectangle().strokeBorder(acknowledged ? accent:.white.opacity(0.3))
                            Image(systemName:"checkmark").font(.caption.bold()).foregroundStyle(SpectrumStyle.ink(accent))
                                .opacity(acknowledged ? 1:0).scaleEffect(acknowledged ? 1:0.6)
                        }.frame(width:24,height:24)
                        Text("I have saved my recovery codes").font(.subheadline.weight(.medium))
                        Spacer(minLength:0)
                    }.foregroundStyle(.white).frame(minHeight:44).contentShape(Rectangle())
                }.buttonStyle(MenuMotionButtonStyle()).accessibilityAddTraits(acknowledged ? .isSelected:[])
                Button(action:finish){SpectrumReadyLabel(title:"CONTINUE",accent:accent,animateOnAppear:false)}
                    .buttonStyle(MenuMotionButtonStyle()).disabled(!acknowledged || exporting)
                    .opacity(acknowledged && !exporting ? 1:0.4)
                Text("Keep the exported file private. It contains recovery credentials in plain text.").font(.caption).foregroundStyle(.secondary)
            }.padding(16).frame(maxWidth:580).frame(maxWidth:.infinity,alignment:.center)
        }.background(SpectrumStyle.base.ignoresSafeArea()).preferredColorScheme(.dark)
        .fileExporter(isPresented:$exporting,document:document,contentType:format.type,defaultFilename:"MagicTiles-Recovery"){result in
            document=nil
            switch result{
            case .success:error=false;message="Recovery file saved."
            case .failure(let failure):
                if (failure as NSError).code == NSUserCancelledError{message="";error=false}
                else{error=true;message="Could not save the recovery file."}
            }
        }
        .onChange(of:exporting){active in if !active{document=nil}}
        .onChange(of:codes){_ in acknowledged=false;document=nil;message=""}
    }
}

private struct SpectrumProfileInnerCard:ViewModifier{
    let theme:String
    @ViewBuilder func body(content:Content)->some View{
        if SpectrumStyle.enabled{content.padding(10).background(SpectrumStyle.base)}
        else{content.modifier(ProfileCard(theme:theme))}
    }
}
