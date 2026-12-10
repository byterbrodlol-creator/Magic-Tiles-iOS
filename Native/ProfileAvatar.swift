import SwiftUI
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
struct AvatarPhotoSourceKey:PreferenceKey{
    static var defaultValue:CGRect = .zero
    static func reduce(value:inout CGRect,nextValue:()->CGRect){
        let next=nextValue()
        if !next.isEmpty{value=next}
    }
}
extension View{
    func avatarPhotoSource()->some View{
        background(GeometryReader{geo in
            Color.clear.preference(key:AvatarPhotoSourceKey.self,value:geo.frame(in:.global))
        })
    }
}
struct SpectrumAvatarPhotoViewer:View{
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
                            Text("AVATAR").font(L10n.font("AvenirNext-Heavy", size: 26)).italic()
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
struct AvatarPhotoViewer:View {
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
struct AvatarCropSource:Identifiable {
    let id=UUID()
    let image:UIImage
}

// Transform in normalized crop coordinates so the preview and the 256px
// export agree on every screen size. A circle fits if its center stays at
// least one radius from each edge of the rotated image.
struct AvatarCropEditor:View {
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
            }.background((SpectrumStyle.enabled ? SpectrumStyle.base:Color.clear).ignoresSafeArea()).navigationTitle(SpectrumStyle.enabled ? L10n.text("CROP AVATAR"):L10n.text("Crop avatar")).navigationBarTitleDisplayMode(.inline)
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
                Text(L10n.text(title)).font(.caption2).lineLimit(2).multilineTextAlignment(.center)
            }.frame(maxWidth:.infinity).frame(height:66)
                .foregroundStyle(selected ? Color.black:Color.white)
                .background(selected ? accent:(SpectrumStyle.enabled ? SpectrumStyle.surface:Color.white.opacity(0.09)),in:RoundedRectangle(cornerRadius:SpectrumStyle.enabled ? 0:10))
        }.buttonStyle(MenuMotionButtonStyle())
    }
}


// Recovery codes are server-issued, one-time secrets. Never persist them in
// settings, logs, analytics or a temporary export directory.
