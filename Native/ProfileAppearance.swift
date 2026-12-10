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
struct ProfileAppearanceEditor:View {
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
