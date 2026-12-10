import ImageIO
import SwiftUI
import UIKit
import QuartzCore
import UIKit.UIGestureRecognizerSubclass

struct SpectrumSettingsChoice: ViewModifier {
    let selected:Bool
    let accent:Color
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var scale:CGFloat=1
    @State private var shine:CGFloat=0
    @State private var flashing=false
    @StateObject private var motion=MotionLifetime()
    func body(content:Content)->some View {
        content
            .padding(3)
            .background(SpectrumStyle.surface)
            .overlay {
                Rectangle().strokeBorder(selected ? accent:Color.clear,lineWidth:2)
                    .animation(reduced ? nil:.easeOut(duration:0.20),value:selected)
            }
            .overlay {
                if flashing && !reduced {
                    GeometryReader{geo in
                        LinearGradient(colors:[.clear,.white.opacity(0.10),.white.opacity(0.54),.clear],startPoint:.leading,endPoint:.trailing)
                            .frame(width:max(1,geo.size.width*0.55),height:geo.size.height*1.6)
                            .rotationEffect(.degrees(18))
                            .offset(x:(geo.size.width*1.9)*(shine-0.5),y:-geo.size.height*0.3)
                    }.clipped().allowsHitTesting(false)
                }
            }
            .scaleEffect(scale)
            .onChange(of:selected){active in
                motion.cancelAll()
                if !active || reduced {scale=1;flashing=false;return}
                var t=Transaction(animation:nil);t.disablesAnimations=true
                withTransaction(t){scale=0.96;shine=0;flashing=true}
                motion.run{
                    guard await MotionLifetime.wait(0.016) else{return}
                    withAnimation(.easeOut(duration:0.10)){scale=1.055}
                    withAnimation(.easeOut(duration:0.50)){shine=1}
                    guard await MotionLifetime.wait(0.10) else{return}
                    withAnimation(.spring(response:0.22,dampingFraction:0.66)){scale=1}
                    guard await MotionLifetime.wait(0.41) else{return}
                    flashing=false
                }
            }
            .onDisappear{motion.cancelAll();scale=1;flashing=false}
    }
}
struct SpectrumSettingCaption:View {
    let title:String
    let selected:Bool
    let accent:Color
    var large=false
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body:some View {
        HStack(spacing:4){
            Text(L10n.text(title)).font(.system(size:large ? 14:10,weight:.bold)).lineLimit(2).minimumScaleFactor(0.7)
            Spacer(minLength:0)
            Image(systemName:"checkmark").font(.caption2.weight(.heavy))
                .opacity(selected ? 1:0).scaleEffect(selected ? 1:0.6)
        }.padding(.horizontal,6).frame(minHeight:large ? 34:28)
            .foregroundStyle(selected ? SpectrumStyle.ink(accent):Color.white)
            .background{
                GeometryReader{geo in
                    SpectrumSlant(left:0,right:0.18).fill(accent)
                        .offset(x:selected ? 0:-geo.size.width)
                }.clipped()
            }.animation(reduced ? nil:.spring(response:0.32,dampingFraction:0.80),value:selected)
    }
}
struct SpectrumSettingsCardModifier:ViewModifier {
    let selected:Bool
    let accent:Color
    let spectrum:Bool
    @ViewBuilder func body(content:Content)->some View {
        if spectrum{content.modifier(SpectrumSettingsChoice(selected:selected,accent:accent))}
        else{content}
    }
}
struct SpectrumToggleStyle:ToggleStyle {
    let accent:Color
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration:Configuration)->some View {
        Button{
            withAnimation(reduced ? nil:.spring(response:0.26,dampingFraction:0.72)){configuration.isOn.toggle()}
        }label:{
            HStack(spacing:10){
                configuration.label.font(.subheadline.weight(.medium)).foregroundStyle(.white)
                Spacer(minLength:8)
                ZStack(alignment:.leading){
                    Rectangle().fill(configuration.isOn ? accent:SpectrumStyle.base)
                    Rectangle().strokeBorder(configuration.isOn ? accent:Color.white.opacity(0.20))
                    Rectangle().fill(configuration.isOn ? SpectrumStyle.ink(accent):Color.white.opacity(0.65))
                        .frame(width:15,height:15).offset(x:configuration.isOn ? 23:4)
                }.frame(width:42,height:23)
                    .animation(reduced ? nil:.spring(response:0.26,dampingFraction:0.70),value:configuration.isOn)
            }.frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
        }.buttonStyle(MenuMotionButtonStyle())
        .disabled(!enabled).opacity(enabled ? 1:0.5)
        .accessibilityValue(configuration.isOn ? L10n.text("On"):L10n.text("Off"))
        .accessibilityAddTraits(configuration.isOn ? .isSelected:[])
    }
}
struct SpectrumHitColorPicker:View {
    @Binding var selection:String
    let accent:Color
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var expanded=false
    private let colors=["White","Theme","Blue","Green","Violet","Gold","Judgment"]
    private func swatch(_ value:String)->some View {
        Group {
            switch value{
            case "Theme":Rectangle().fill(ThemeStyle.current.accent)
            case "Blue":Rectangle().fill(Color(red:0.22,green:0.64,blue:1))
            case "Green":Rectangle().fill(Color(red:0.26,green:0.95,blue:0.55))
            case "Violet":Rectangle().fill(Color(red:0.76,green:0.46,blue:1))
            case "Gold":Rectangle().fill(Color(red:1,green:0.76,blue:0.30))
            case "Judgment":
                HStack(spacing:0){
                    Rectangle().fill(ThemeStyle.perfect);Rectangle().fill(ThemeStyle.great)
                    Rectangle().fill(ThemeStyle.cool);Rectangle().fill(ThemeStyle.miss)
                }
            default:Rectangle().fill(.white)
            }
        }.frame(width:26,height:24).overlay{Rectangle().strokeBorder(.white.opacity(0.25))}
            .accessibilityHidden(true)
    }
    var body:some View {
        VStack(spacing:0){
            Button{
                withAnimation(reduced ? nil:.easeOut(duration:0.29)){expanded.toggle()}
            }label:{
                HStack(spacing:8){
                    Text("Tile hit color").font(.subheadline.weight(.medium))
                    Spacer(minLength:4);swatch(selection)
                    Text(L10n.text(selection)).font(.caption.bold()).lineLimit(1)
                    SpectrumIcon(symbol:"chevron.down",size:16).rotationEffect(.degrees(expanded ? 180:0))
                }.foregroundStyle(.white).frame(minHeight:48).contentShape(Rectangle())
            }.buttonStyle(MenuMotionButtonStyle())
            .accessibilityValue(L10n.text(selection)).accessibilityHint(expanded ? L10n.text("Collapse colors"):L10n.text("Show colors"))
            if expanded{
                ZStack(alignment:.topLeading){
                    SpectrumStyle.base
                    SpectrumSlant(left:0,right:0.10).fill(accent)
                        .frame(height:44).padding(.horizontal,4)
                        .offset(y:4+44*CGFloat(colors.firstIndex(of:selection) ?? 0))
                        .animation(reduced ? nil:.spring(response:0.31,dampingFraction:0.73),value:selection)
                        .allowsHitTesting(false)
                    VStack(spacing:0){
                        ForEach(colors,id:\.self){value in
                            Button{selection=value}label:{
                                HStack(spacing:10){
                                    swatch(value)
                                    Text(L10n.text(value)).font(.subheadline.weight(.semibold))
                                    Spacer(minLength:4)
                                    Image(systemName:"checkmark").font(.caption.bold()).opacity(selection==value ? 1:0)
                                }.foregroundStyle(selection==value ? SpectrumStyle.ink(accent):Color.white)
                                    .padding(.horizontal,12).frame(height:44).contentShape(Rectangle())
                            }.buttonStyle(MenuMotionButtonStyle())
                                .accessibilityAddTraits(selection==value ? .isSelected:[])
                        }
                    }.padding(.vertical,4)
                }.clipped().transition(reduced ? .identity:.opacity.combined(with:.offset(y:-6)))
            }
        }
    }
}

// Local-only playlist artwork. A single downsampled bitmap for larger lists;
// every existing cover participates, with no view per song or network request.
struct SpectrumValueSlider:View {
    @Binding var value:Double
    let bounds:ClosedRange<Double>
    var step:Double?=nil
    let accent:Color
    let label:String
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled
    @GestureState private var dragging=false
    private var fraction:CGFloat{CGFloat(max(0,min(1,(value-bounds.lowerBound)/max(0.000001,bounds.upperBound-bounds.lowerBound))))}
    private var ink:Color{SpectrumStyle.accent(accent)}
    private func set(_ raw:Double){
        let snapped=step.map{bounds.lowerBound+((raw-bounds.lowerBound)/$0).rounded()*$0} ?? raw
        value=min(bounds.upperBound,max(bounds.lowerBound,snapped))
    }
    private var custom:some View{
        GeometryReader{geo in
            let travel=max(1,geo.size.width-20)
            ZStack(alignment:.leading){
                Rectangle().fill(SpectrumStyle.base).frame(height:6).padding(.horizontal,10)
                Rectangle().fill(ink).frame(width:travel*fraction,height:6).offset(x:10)
                SpectrumSlant(left:0.15,right:0.15).fill(ink)
                    .frame(width:20,height:22)
                    .overlay{Rectangle().fill(SpectrumStyle.ink(ink)).frame(width:2,height:10)}
                    .scaleEffect(dragging && !reduced ? 1.16:1)
                    .offset(x:travel*fraction)
                    .animation(reduced ? nil:.spring(response:0.25,dampingFraction:0.69),value:dragging)
            }.frame(maxHeight:.infinity).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0).updating($dragging){_,state,_ in state=true}
                    .onChanged{gesture in
                        guard enabled else{return}
                        let t=Double(max(0,min(1,(gesture.location.x-10)/travel)))
                        set(bounds.lowerBound+t*(bounds.upperBound-bounds.lowerBound))
                    })
        }.frame(height:44).opacity(enabled ? 1:0.42)
            .accessibilityElement(children:.ignore).accessibilityLabel(label)
            .accessibilityValue(String(format:"%.2f",value))
            .accessibilityAdjustableAction{direction in
                guard enabled else{return}
                let delta=step ?? (bounds.upperBound-bounds.lowerBound)/20
                switch direction{case .increment:set(value+delta);case .decrement:set(value-delta);@unknown default:break}
            }
    }
    @ViewBuilder var body:some View{
        if SpectrumStyle.enabled{custom}
        else if let step{Slider(value:$value,in:bounds,step:step)}
        else{Slider(value:$value,in:bounds)}
    }
}
struct SpectrumPageHeader:View{
    let title:String
    let accent:Color
    let back:()->Void
    var body:some View{
        HStack(spacing:12){
            Button(action:back){SpectrumIcon(symbol:"chevron.left",size:20).foregroundStyle(accent).frame(width:44,height:44).background(SpectrumStyle.surface)}
                .buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Back")
            VStack(alignment:.leading,spacing:4){
                Text("MAGIC TILES / SPECTRUM").font(.caption2.bold()).tracking(1).foregroundStyle(.secondary)
                Text(L10n.text(title).uppercased()).font(L10n.font("AvenirNext-Heavy", size: 26)).italic().lineLimit(2).foregroundStyle(.white)
            };Spacer(minLength:0)
        }.padding(.horizontal,16).padding(.vertical,8).background(SpectrumStyle.base)
    }
}
struct SpectrumSettingsDestination<Content:View>:View{
    let title:String
    @ObservedObject var game:Game
    let content:Content
    @AppStorage("MT.theme") private var theme="Classic"
    @AppStorage("MT.customThemeRevision") private var customThemeRevision=0
    @Environment(\.dismiss) private var dismiss
    private var accent:Color{SpectrumStyle.accent(game.menuPalette(for:theme).accent)}
    var body:some View{
        VStack(spacing:0){
            SpectrumPageHeader(title:title,accent:accent,back:{dismiss()})
            content
        }.background(SpectrumStyle.base.ignoresSafeArea()).toolbar(.hidden,for:.navigationBar)
            .onChange(of:customThemeRevision){_ in}
    }
}
struct SpectrumEditorPicker:View{
    let title:String
    @Binding var selection:String
    let options:[(String,String)]
    let accent:Color
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var expanded=false
    var body:some View{
        VStack(spacing:0){
            Button{withAnimation(reduced ? nil:.easeOut(duration:0.24)){expanded.toggle()}}label:{
                HStack(spacing:8){
                    Text(L10n.text(title)).font(.subheadline.bold()).foregroundStyle(.white)
                    Spacer(minLength:4)
                    Text(L10n.text(options.first(where:{$0.1==selection})?.0 ?? selection)).font(.caption.bold()).lineLimit(1).foregroundStyle(accent)
                    SpectrumIcon(symbol:"chevron.down",size:16).rotationEffect(.degrees(expanded ? 180:0)).foregroundStyle(accent)
                }.padding(12).frame(minHeight:48).background(SpectrumStyle.base)
            }.buttonStyle(MenuMotionButtonStyle())
            if expanded{
                VStack(spacing:2){
                    ForEach(options.indices,id:\.self){i in
                        let option=options[i],chosen=option.1==selection
                        Button{withAnimation(reduced ? nil:.spring(response:0.25,dampingFraction:0.76)){selection=option.1;expanded=false}}label:{
                            HStack{
                                Text(L10n.text(option.0)).font(.subheadline.weight(.semibold))
                                Spacer();if chosen{SpectrumIcon(symbol:"checkmark",size:16)}
                            }.foregroundStyle(chosen ? SpectrumStyle.ink(accent):Color.white)
                                .padding(.horizontal,12).frame(minHeight:44)
                                .background{SpectrumSlant(left:0,right:chosen ? 0.12:0).fill(chosen ? accent:SpectrumStyle.surface)}
                        }.buttonStyle(MenuMotionButtonStyle()).accessibilityAddTraits(chosen ? .isSelected:[])
                    }
                }.padding(4).background(SpectrumStyle.base).transition(.opacity.combined(with:.offset(y:-4)))
            }
        }
    }
}


struct SpectrumToolbarIcon:View {
    let symbol:String
    let accent:Color
    var size:CGFloat=23
    var body:some View {
        SpectrumIcon(symbol:symbol,size:size)
            .foregroundStyle(accent).frame(width:44,height:44)
            .background(SpectrumStyle.base)
            .overlay{Rectangle().strokeBorder(accent.opacity(0.35),lineWidth:1).allowsHitTesting(false)}
            .contentShape(Rectangle())
    }
}
struct SpectrumDisclosureStyle:DisclosureGroupStyle {
    let symbol:String
    let accent:Color
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration:Configuration)->some View {
        VStack(spacing:0){
            Button{
                withAnimation(reduced ? nil:.spring(response:0.28,dampingFraction:0.78)){
                    configuration.isExpanded.toggle()
                }
            }label:{
                HStack(spacing:10){
                    SpectrumIcon(symbol:symbol,size:20).foregroundStyle(accent)
                        .frame(width:36,height:36).background(SpectrumStyle.base)
                    configuration.label.font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    Spacer(minLength:4)
                    SpectrumIcon(symbol:"chevron.down",size:16).foregroundStyle(accent)
                        .rotationEffect(.degrees(configuration.isExpanded ? 180:0))
                }.padding(10).frame(minHeight:60).background(SpectrumStyle.surface).contentShape(Rectangle())
            }.buttonStyle(MenuMotionButtonStyle())
                .accessibilityValue(configuration.isExpanded ? L10n.text("Expanded"):L10n.text("Collapsed"))
            if configuration.isExpanded{
                configuration.content.padding(10).frame(maxWidth:.infinity,alignment:.leading)
                    .background(SpectrumStyle.surface)
                    .transition(.opacity.combined(with:.offset(y:-4)))
            }
        }
    }
}


struct SpectrumActionLabel:View{
    let title:String
    let icon:String
    let accent:Color
    var primary=false
    var body:some View{
        HStack(spacing:8){
            if !icon.isEmpty{SpectrumIcon(symbol:icon,size:18)}
            Text(L10n.text(title)).font(.subheadline.weight(.semibold)).lineLimit(2)
            Spacer(minLength:2)
            SpectrumIcon(symbol:"chevron.right",size:15)
        }.foregroundStyle(primary ? SpectrumStyle.ink(accent):Color.white)
            .padding(.horizontal,12).frame(minHeight:48)
            .background{SpectrumSlant(left:0,right:primary ? 0.12:0).fill(primary ? accent:SpectrumStyle.surface)}
            .contentShape(Rectangle())
    }
}
struct SpectrumPanelStyle:ViewModifier{
    var radius:CGFloat=12
    @ViewBuilder func body(content:Content)->some View{
        if SpectrumStyle.enabled{content.background(SpectrumStyle.surface)}
        else{content.referenceCard(radius)}
    }
}
struct SpectrumChoiceList:View{
    let options:[String]
    let selected:Int
    let accent:Color
    let action:(Int)->Void
    var body:some View{
        VStack(spacing:2){
            ForEach(options.indices,id:\.self){i in
                Button{action(i)}label:{
                    HStack{
                        Text(options[i]).font(.subheadline.weight(.semibold))
                        Spacer()
                        if i==selected{SpectrumIcon(symbol:"checkmark",size:16)}
                    }.foregroundStyle(i==selected ? SpectrumStyle.ink(accent):Color.white)
                        .padding(.horizontal,12).frame(minHeight:44)
                        .background{SpectrumSlant(left:0,right:i==selected ? 0.12:0).fill(i==selected ? accent:SpectrumStyle.surface)}
                }.buttonStyle(MenuMotionButtonStyle()).accessibilityAddTraits(i==selected ? .isSelected:[])
            }
        }.padding(4).background(SpectrumStyle.base)
    }
}
