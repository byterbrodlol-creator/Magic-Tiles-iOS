import SwiftUI
import UIKit

private struct ProfileAccentKey:EnvironmentKey {static let defaultValue:Color?=nil}
extension EnvironmentValues {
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
/// Per-device rendering choice. Keep the public profile's preset unchanged
/// so older clients and the server continue to understand its appearance.
enum ProfileCardEffect: String, CaseIterable {
    case inherit = "Card matches profile"
    case stars = "Card stars"
    case both = "Card and profile stars"
    case off = "Card effects off"

    static func key(_ owner: String) -> String { "MT.profile.cardEffect." + owner }
    static func saved(_ owner: String) -> Self {
        Self(rawValue: UserDefaults.standard.string(forKey: key(owner)) ?? "") ?? .inherit
    }
    var starsOnCard: Bool { self == .stars || self == .both }
    func card(_ appearance: ProfileAppearance) -> ProfileAppearance {
        var result = appearance
        if self == .off { result.preset = "Off" }
        return result
    }
}

/// The music and game cards follow the same preference, even if the
/// user only changed the local effect and kept all public colors.
struct ProfileCardBackdrop: View {
    let profile: AccountProfile
    let palette: ThemeStyle.Palette
    let motionPaused: Bool
    @AppStorage private var choice: ProfileCardEffect

    init(profile: AccountProfile, palette: ThemeStyle.Palette, motionPaused: Bool) {
        self.profile = profile
        self.palette = palette
        self.motionPaused = motionPaused
        _choice = AppStorage(wrappedValue: .inherit, ProfileCardEffect.key(profile.id))
    }

    var body: some View {
        ProfileBackdrop(palette: palette, appearance: choice.card(ProfileAppearance.decode(profile.appearance)),
                        seed: BackdropVariation.seed(profile.id), motionPaused: motionPaused,
                        compact: true, stars: choice.starsOnCard)
    }
}

struct ProfileBackdrop:View {
    let palette:ThemeStyle.Palette
    let appearance:ProfileAppearance
    let seed:Int
    var motionPaused=false
    var compact=false
    var stars=false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    var body:some View {
        let accent=appearance.accent(palette)
        let second=ProfileAppearance.color(appearance.secondary) ?? palette.accentDeep
        ZStack{
            Color.black
            LinearGradient(colors:[ProfileAppearance.color(appearance.primary) ?? palette.accent,second,palette.screen],startPoint:.topLeading,endPoint:.bottomTrailing)
            Color.black.opacity(0.68)
            if stars && appearance.density > 0 && appearance.opacity > 0 {
                ProfileStars(moving: !motionPaused && !reduced && phase == .active, appearance: appearance,
                             tint: ProfileAppearance.color(appearance.particleColor) ?? .white)
            } else if appearance.preset != "Off" && appearance.density>0 && appearance.opacity>0 {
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
struct ProfileAppearanceEditor:View {
    @Binding var appearance:ProfileAppearance
    @Binding var cardEffect: ProfileCardEffect
    let owner: String
    let palette:ThemeStyle.Palette
    @Environment(\.profileAccent) private var profileAccent
    private var accent:Color{profileAccent ?? palette.accent}
    private var automatic:Bool{appearance.primary==nil && appearance.secondary==nil}
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var effectsExpanded=false
    private let swatches=["#8BCBE7","#A98CF2","#ECA1C6","#9AD9AF","#EBC58B","#B6C5DA"]
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            Text(SpectrumStyle.enabled ? L10n.text("APPEARANCE"):L10n.text("Appearance")).font(.title3.bold()).modifier(SpectrumConditionalItalic(enabled:SpectrumStyle.enabled))
            if SpectrumStyle.enabled{
                SpectrumSegments(labels:["Adaptive","Custom colors"],icons:[],selected:automatic ? 0:1,accent:SpectrumStyle.accent(accent),height:52){i in
                    if i==0{appearance.primary=nil;appearance.secondary=nil}
                    else{appearance.primary=appearance.primary ?? ProfileAppearance.hex(palette.accent);appearance.secondary=appearance.secondary ?? ProfileAppearance.hex(palette.accentDeep)}
                }
                Text(automatic ? L10n.text("Colors from your avatar"):L10n.text("Choose your own palette")).font(.caption).foregroundStyle(.secondary)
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
            cardStyle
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
                        LabeledContent("Density",value:L10n.format("%lld%%", Int64(Int(appearance.density*100))));SpectrumValueSlider(value:$appearance.density,bounds:0...1,accent:accent,label:"density")
                        LabeledContent("Speed",value:L10n.format("%lld%%", Int64(Int(appearance.speed*100))));SpectrumValueSlider(value:$appearance.speed,bounds:0...1,accent:accent,label:"speed")
                        LabeledContent("Size",value:L10n.format("%lld%%", Int64(Int(appearance.size*100))));SpectrumValueSlider(value:$appearance.size,bounds:0...1,accent:accent,label:"size")
                        LabeledContent("Opacity",value:L10n.format("%lld%%", Int64(Int(appearance.opacity*100))));SpectrumValueSlider(value:$appearance.opacity,bounds:0...1,accent:accent,label:"opacity")
                    }.tint(accent)
                }
            }.padding(13).background(SpectrumStyle.enabled ? SpectrumStyle.surface:Color.black.opacity(0.24),in:RoundedRectangle(cornerRadius:SpectrumStyle.enabled ? 0:12))

        }
    }
    private var cardStyle: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .leading) {
                ProfileBackdrop(palette: palette, appearance: cardEffect.card(appearance),
                                seed: BackdropVariation.seed(owner), compact: true, stars: cardEffect.starsOnCard)
                Text(L10n.text("Player profile")).font(.headline).foregroundStyle(.white).padding(14)
            }
            .frame(height: 88)
            .clipShape(RoundedRectangle(cornerRadius: SpectrumStyle.enabled ? 0 : 12))
            Picker(L10n.text("Profile card effect"), selection: $cardEffect) {
                ForEach(ProfileCardEffect.allCases, id: \.self) { choice in
                    Text(L10n.text(choice.rawValue)).tag(choice)
                }
            }
            .pickerStyle(.menu)
            .tint(accent)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .accessibilityIdentifier("profile.card.effect")
            Text(L10n.text("Profile card effect detail")).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func option(_ title:String,_ subtitle:String,_ icon:String,_ selected:Bool,action:@escaping ()->Void)->some View{
        Button{withAnimation(reduced ? nil:.easeInOut(duration:0.22)){action()}}label:{
            HStack(spacing:12){
                Image(systemName:icon).font(.title2).foregroundStyle(accent).frame(width:30)
                VStack(alignment:.leading,spacing:4){
                    Text(L10n.text(title)).font(.headline).foregroundStyle(.white)
                    Text(L10n.text(subtitle)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName:selected ? "checkmark.circle.fill":"circle").foregroundStyle(selected ? accent:Color.white.opacity(0.25))
            }.padding(14).background(Color.black.opacity(0.24),in:RoundedRectangle(cornerRadius:12))
                .overlay{RoundedRectangle(cornerRadius:12).strokeBorder(selected ? accent.opacity(0.85):Color.white.opacity(0.10))}
        }.buttonStyle(RippleButtonStyle(color:accent))
    }
}

struct ProfileStars: View {
    let moving: Bool
    var appearance = ProfileAppearance()
    var tint = Color.white
    private static let stars: [[Double]] = {
        var seed: UInt32 = 305
        func sample() -> Double {
            seed = seed &* 1664525 &+ 1013904223
            return Double(seed) / 4294967296
        }
        return (0..<103).map { _ in [sample(), sample(), sample(), sample(), sample()] }
    }()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1/30, paused: !moving || appearance.speed == 0)) { context in
            let time = moving ? max(0, context.date.timeIntervalSince(ProfileMotion.backgroundEpoch)) * appearance.speed * 2 : 0
            Canvas { canvas, size in
                let breath = 0.5 - cos(time * .pi / 13) * 0.5
                var orbit = canvas
                orbit.translateBy(x: size.width * (0.72 + 0.01 * breath), y: size.height * (0.61 + 0.07 * breath))
                orbit.rotate(by: .degrees(-7 * breath))
                orbit.scaleBy(x: 1 + 0.09 * breath, y: 1 + 0.09 * breath)
                func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                    CGPoint(x: (x / 370 - 0.72) * size.width, y: (y / 200 - 0.61) * size.height)
                }
                for n in 0..<13 {
                    let i = CGFloat(n)
                    var curve = Path()
                    curve.move(to: pt(75, 219 + i * 2))
                    curve.addCurve(to: pt(396, 9 + i * 3), control1: pt(178, 100 - i * 3), control2: pt(244, 247 - i * 6))
                    orbit.stroke(curve, with: .color(tint.opacity(0.72 * (0.06 + Double(n) * 0.011))), lineWidth: 0.25 + 0.9 * appearance.size)
                }
                for (i, a) in Self.stars.prefix(Int((appearance.density * 103).rounded())).enumerated() {
                    let p = (1 - cos(.pi * (time + 6 * a[4]) / (3 + 5 * a[3]))) / 2
                    let ray = i.isMultiple(of: 8)
                    let d = (ray ? a[2] * 7 + 5 : a[2] * 1.8 + 0.65) * (0.8 + 0.43 * p) * (0.55 + appearance.size * 0.9)
                    let rect = CGRect(x: (a[0] * 0.74 + 0.24) * size.width + 10 * p - 4,
                                      y: a[1] * 0.97 * size.height + 6 - 14 * p, width: d, height: d)
                    var path = Path(ellipseIn: rect)
                    if ray {
                        path = Path()
                        for n in 0..<8 {
                            let angle = Double(n) * .pi / 4
                            let r = n.isMultiple(of: 2) ? d / 2 : d / 9
                            let point = CGPoint(x: rect.midX + cos(angle) * r, y: rect.midY + sin(angle) * r)
                            if n == 0 { path.move(to: point) } else { path.addLine(to: point) }
                        }
                        path.closeSubpath()
                    }
                    canvas.fill(path, with: .color(tint.opacity(0.14 + 0.76 * sin(p * 2.5))))
                }
            }
        }.opacity(appearance.opacity).accessibilityHidden(true)
    }
}
