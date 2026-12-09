import SwiftUI
import UIKit
import PhotosUI
import ImageIO
import Charts

// Single source of truth for theme-dependent colors. Semantic judgment
// colors remain constant across themes, including charts and results.
// A snapshot stores all palette stops, including opacity, so extracting a
// song never depends on its cover or on the currently selected track again.
struct SavedGameTheme: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var colors: [[UInt32]]
    var key: String { "Custom:" + id.uuidString }
    static let groups = ["Accent","Deep accent","Card","Panel","Screen","Game background",
                         "Menu background","Ring","Hold fill","Slide","Slide fill","Tile","Long tile"]
    private static let counts: [ClosedRange<Int>] = [1...1,1...1,1...1,1...1,1...1,
        2...4,2...4,2...5,2...4,2...4,2...4,2...4,2...4]
    var valid: Bool {
        !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && name.count <= 60 &&
        colors.count == Self.counts.count &&
        zip(colors,Self.counts).allSatisfy { $0.1.contains($0.0.count) }
    }
    init(name:String,palette:ThemeStyle.Palette) {
        id=UUID();self.name=String(name.prefix(60))
        colors=[[palette.accent],[palette.accentDeep],[palette.card],[palette.panel],[palette.screen],
                palette.background,palette.menu,palette.ring,palette.hold,palette.slide,palette.slideFill,
                palette.tile,palette.longTile].map { $0.map(Self.encodeColor) }
    }
    static func encodeColor(_ color:Color)->UInt32 {
        var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=1
        guard UIColor(color).getRed(&r,green:&g,blue:&b,alpha:&a) else{return 0xFFFFFFFF}
        func byte(_ value:CGFloat)->UInt32 { UInt32((max(0,min(1,value))*255).rounded()) }
        return (byte(r)<<24)|(byte(g)<<16)|(byte(b)<<8)|byte(a)
    }
    static func decodeColor(_ value:UInt32)->Color {
        Color(red:Double((value>>24)&255)/255,green:Double((value>>16)&255)/255,
              blue:Double((value>>8)&255)/255,opacity:Double(value&255)/255)
    }
    var palette:ThemeStyle.Palette {
        let c=colors.map{$0.map(Self.decodeColor)}
        return .init(accent:c[0][0],accentDeep:c[1][0],card:c[2][0],panel:c[3][0],screen:c[4][0],
            background:c[5],menu:c[6],ring:c[7],hold:c[8],slide:c[9],slideFill:c[10],tile:c[11],longTile:c[12])
    }
}

enum ThemeStyle {
    struct Palette {
        let accent:Color
        let accentDeep:Color
        let card:Color
        let panel:Color
        let screen:Color
        let background:[Color]
        let menu:[Color]
        let ring:[Color]
        let hold:[Color]
        let slide:[Color]
        let slideFill:[Color]
        let tile:[Color]
        let longTile:[Color]
    }
    private static func rgb(_ r:Double,_ g:Double,_ b:Double)->Color{Color(red:r,green:g,blue:b)}
    static var adaptivePalette:Palette?
    static var profileGamePalette:Palette?
    static var profileGameAppearance:ProfileAppearance?
    static let builtInThemes=["Classic","Neon","Glass","Minimal","Adaptive","Profile Adaptive"]
    private static let savedKey="MT.savedGameThemes.v1"
    private(set) static var savedThemes:[SavedGameTheme] = {
        guard let data=UserDefaults.standard.data(forKey:savedKey),
              let decoded=try? JSONDecoder().decode([SavedGameTheme].self,from:data) else{return []}
        var seen=Set<UUID>()
        return Array(decoded.filter{$0.valid && seen.insert($0.id).inserted}.prefix(40))
    }()
    // Resolve once when the library changes, not for each tile/frame.
    private static var savedPalettes:[String:Palette] = Dictionary(uniqueKeysWithValues:savedThemes.map{($0.key,$0.palette)})
    static func updateSavedThemes(_ values:[SavedGameTheme])->Bool {
        guard values.count<=40,values.allSatisfy({$0.valid}),Set(values.map(\.id)).count==values.count,
              let data=try? JSONEncoder().encode(values) else{return false}
        savedThemes=values
        savedPalettes=Dictionary(uniqueKeysWithValues:values.map{($0.key,$0.palette)})
        let defaults=UserDefaults.standard
        defaults.set(data,forKey:savedKey)
        defaults.set(defaults.integer(forKey:"MT.customThemeRevision")+1,forKey:"MT.customThemeRevision")
        return true
    }
    static func title(_ name:String)->String {
        savedThemes.first(where:{$0.key==name})?.name ?? (name.hasPrefix("Custom:") ? "Classic":name)
    }
    static func isLocalTheme(_ name:String)->Bool { name=="Profile Adaptive" || name.hasPrefix("Custom:") }
    static func darkLyrics(_ name:String)->Bool {
        if name=="Minimal" || name=="Adaptive" || name=="Glass" || name=="Profile Adaptive"{return true}
        guard let palette=savedPalettes[name] else{return false}
        let lumas=palette.background.map{color -> Double in
            var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=1
            guard UIColor(color).getRed(&r,green:&g,blue:&b,alpha:&a) else{return 0}
            return Double((0.2126*r+0.7152*g+0.0722*b)*a)
        }
        return lumas.reduce(0,+)/Double(max(1,lumas.count))>=0.5
    }
    static func palette(_ name:String)->Palette {
        if let saved=savedPalettes[name]{return saved}
        switch name {
        case "Adaptive":return adaptivePalette ?? fallbackAdaptive
        case "Profile Adaptive":return profileGamePalette ?? fallbackAdaptive
        case "Glass":
            let accent=rgb(0.73,0.73,1), deep=rgb(0.47,0.19,0.96)
            let sky=rgb(0.50,0.80,1), indigo=rgb(0.40,0.45,0.94)
            return Palette(accent:accent,accentDeep:deep,card:rgb(0.105,0.12,0.16),panel:rgb(0.13,0.14,0.21),screen:rgb(0.07,0.08,0.14),
                background:[rgb(0.63,0.72,0.90),rgb(0.57,0.54,0.80),rgb(0.48,0.68,0.83)],
                menu:[rgb(0.19,0.19,0.32),rgb(0.12,0.16,0.26),rgb(0.07,0.08,0.14)],
                ring:[indigo,sky,.white,accent,indigo],hold:[sky,accent,deep],
                slide:[rgb(0.75,0.88,1),rgb(0.44,0.50,0.78)],slideFill:[rgb(0.16,0.46,1),deep],
                tile:[.white.opacity(0.72),sky.opacity(0.5),.black.opacity(0.55)],longTile:[.white.opacity(0.72),sky.opacity(0.5),.black.opacity(0.55)])
        case "Neon":
            let accent=rgb(0.35,0.93,0.96),deep=rgb(0.13,0.36,0.88)
            return Palette(accent:accent,accentDeep:deep,card:rgb(0.065,0.10,0.12),panel:rgb(0.09,0.14,0.18),screen:rgb(0.05,0.075,0.12),
                background:[rgb(0.06,0.09,0.23),rgb(0.16,0.09,0.32),rgb(0.05,0.25,0.36)],
                menu:[rgb(0.06,0.09,0.23),rgb(0.09,0.14,0.23),rgb(0.05,0.075,0.12)],
                ring:[accent,deep,.white,accent],hold:[accent,accent,deep],slide:[accent,deep],slideFill:[accent,deep],
                tile:[rgb(0.06,0.13,0.26),.black],longTile:[.indigo,.black])
        case "Minimal":
            let accent=rgb(0.83,0.85,0.89),deep=Color(white:0.48)
            return Palette(accent:accent,accentDeep:deep,card:Color(white:0.17),panel:Color(white:0.21),screen:Color(white:0.12),
                background:[rgb(0.84,0.84,0.86),rgb(0.72,0.74,0.77),rgb(0.82,0.82,0.83)],
                menu:[Color(white:0.25),Color(white:0.12)],ring:[Color(white:0.60),.white,Color(white:0.75),Color(white:0.60)],
                hold:[accent,accent,deep],slide:[Color(white:0.34),Color(white:0.17)],slideFill:[accent,deep],
                tile:[Color(white:0.22),Color(white:0.13)],longTile:[Color(white:0.22),Color(white:0.13)])
        default:
            let accent=Color.cyan,deep=rgb(0.07,0.42,0.98)
            return Palette(accent:accent,accentDeep:deep,card:rgb(0.09,0.105,0.13),panel:rgb(0.115,0.13,0.18),screen:rgb(0.055,0.06,0.09),
                background:[rgb(0.57,0.43,0.73),rgb(0.60,0.40,0.80)],menu:[rgb(0.11,0.07,0.27),.black],
                ring:[accent,deep,.white,accent],hold:[rgb(0.10,0.96,1),rgb(0.09,0.75,1),deep],
                slide:[rgb(0.98,0.06,0.62),rgb(0.37,0.07,0.79)],slideFill:[.pink,rgb(0.55,0.06,0.84)],
                tile:[.black,.black],longTile:[rgb(0.02,0.36,0.66),rgb(0.01,0.12,0.22),.black])
        }
    }
    static func accent(_ name:String)->Color{palette(name).accent}
    static func deep(_ name:String)->Color{palette(name).accentDeep}
    static func card(_ name:String)->Color{palette(name).card}
    static func panel(_ name:String)->Color{palette(name).panel}
    static func screen(_ name:String)->Color{palette(name).screen}
    static func ring(_ name:String)->[Color]{palette(name).ring}
    static func menu(_ name:String)->[Color]{palette(name).menu}
    static func background(_ name:String)->[Color]{palette(name).background}
    static let text=Color.white
    static let muted=Color.white.opacity(0.68)
    static let border=Color.white.opacity(0.13)
    static let onAccent=Color.black
    static let perfect=Color.yellow
    static let great=rgb(0.31,0.89,0.47)
    static let cool=rgb(0.52,0.86,1)
    static let miss=rgb(1,0.18,0.28)
    static let warning=Color.orange
    static let complete=Color.mint
    static let medal=Color.yellow
    static func judgment(_ label:String,theme:String=GamePreferences.theme)->Color {
        switch label {
        case "PERFECT":return perfect
        case "GREAT":return great
        case "COOL":return cool
        case "MISS":return miss
        default:return accent(theme)
        }
    }
    static func judgmentGradient(_ label:String,theme:String=GamePreferences.theme)->[Color] {
        switch label{
        case "PERFECT":return [.white,perfect,rgb(1,0.65,0.25)]
        case "GREAT":return [.white,great,rgb(0.03,0.65,0.38)]
        case "COOL":return [.white,cool,rgb(0.24,0.45,1)]
        default:return [.white,accent(theme),deep(theme)]
        }
    }
    static func hitColor(_ label:String)->Color{
        switch GamePreferences.hitColor{
        case "Theme":return current.accent
        case "Blue":return rgb(0.22,0.64,1)
        case "Green":return rgb(0.26,0.95,0.55)
        case "Violet":return rgb(0.76,0.46,1)
        case "Gold":return rgb(1,0.76,0.30)
        case "Judgment":return judgment(label)
        default:return .white
        }
    }
    private static func adaptive(_ hue:Double,_ secondary:Double,_ saturation:Double,brightness:Double=0.72,neutral:Bool=false)->Palette{
        func c(_ h:Double,_ s:Double,_ b:Double,minimum:Double=0,maximum:Double=1)->Color{
            let value=CoverHarmony.bounded(CoverHarmony.hsv(h,s,b),minimum:minimum,maximum:maximum)
            return rgb(value.r,value.g,value.b)
        }
        let sat=min(0.94,max(0.30,saturation))
        let surface=neutral ? 0.055:min(0.75,sat*0.86)
        let light=min(0.98,max(0.60,brightness))
        let a=c(hue,sat,max(0.83,light),minimum:0.24)
        let second=c(secondary,min(0.90,sat*0.82+0.14),max(0.78,light),minimum:0.20)
        let deep=c(secondary,min(0.96,sat+0.16),0.66)
        let card=c(hue,surface,0.22,maximum:0.055)
        let panel=c(hue,surface,0.29,maximum:0.075)
        let screen=c(hue,surface,0.13,maximum:0.025)
        let bgSat=neutral ? 0.10:min(0.92,sat*0.96+0.08)
        return Palette(accent:a,accentDeep:deep,card:card,panel:panel,screen:screen,
            background:[c(hue,bgSat,light,minimum:0.23,maximum:0.64),
                        c(secondary,neutral ? 0.16:min(0.85,sat*0.86),light*0.89,minimum:0.23,maximum:0.64),
                        c(hue,bgSat*0.80,min(1,light+0.12),minimum:0.23,maximum:0.64)],
            menu:[c(hue,surface,0.35,maximum:0.08),panel,screen],ring:[a,second,.white,a],
            hold:[a,second,deep],slide:[second,deep],slideFill:[a,second],
            tile:[c(hue,surface,0.16,maximum:0.035),.black],
            longTile:[c(hue,neutral ? 0.16:sat,0.27,maximum:0.035),c(hue,surface,0.16,maximum:0.035),.black])
    }
    static let fallbackAdaptive=adaptive(0.58,0.67,0.45)
    static func coverPalette(_ url:URL?)->Palette {
        guard let url=url,let source=CGImageSourceCreateWithURL(url as CFURL,nil) else{return fallbackAdaptive}
        return imagePalette(source)
    }
    static func profilePalette(symbol:String,jpeg:String?,accountID:String?=nil)->Palette {
        if let jpeg,let data=Data(base64Encoded:jpeg),
           let source=CGImageSourceCreateWithData(data as CFData,nil){return imagePalette(source)}
        let hues:[Double]=[0.62,0.10,0.02,0.76,0.92,0.52]
        let symbols=["music.note","star.fill","bolt.fill","moon.fill","heart.fill","flame.fill"]
        let hue=accountID.map{Double(BackdropVariation.seed($0)%360)/360} ?? hues[(symbols.firstIndex(of:symbol) ?? 0)%hues.count]
        return adaptive(hue,CoverHarmony.secondary(primary:hue,candidate:nil),0.72)
    }
    // Follow the saved profile's actual selected colors, not the current song.
    // Reuse the same contrast-corrected palette builder as cover Adaptive.
    static func followingProfile(_ base:Palette,appearance:ProfileAppearance)->Palette {
        let first=ProfileAppearance.color(appearance.primary) ?? base.accent
        let second=ProfileAppearance.color(appearance.secondary) ?? base.accentDeep
        let accent=appearance.accent(base)
        func dark(_ color:Color,_ multiplier:CGFloat)->Color {
            var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=1
            guard UIColor(color).getRed(&r,green:&g,blue:&b,alpha:&a) else{return base.screen}
            return Color(red:Double(r*multiplier),green:Double(g*multiplier),blue:Double(b*multiplier))
        }
        let screen=dark(base.screen,0.32)
        return Palette(accent:accent,accentDeep:second,card:dark(first,0.18),panel:dark(first,0.23),screen:screen,
            background:[first,second,base.screen],menu:[dark(first,0.32),dark(second,0.32),screen],
            ring:[accent,second,.white,accent],hold:[accent,first,second],slide:[first,second],slideFill:[accent,second],
            tile:[dark(first,0.14),.black],longTile:[dark(second,0.28),dark(first,0.14),.black])
    }
    private static func imagePalette(_ source:CGImageSource)->Palette {
        guard let image=CGImageSourceCreateThumbnailAtIndex(source,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:64
              ] as CFDictionary) else{return fallbackAdaptive}
        let width=image.width,height=image.height
        guard width>0,height>0 else{return fallbackAdaptive}
        var bytes=[UInt8](repeating:0,count:width*height*4)
        let rendered=bytes.withUnsafeMutableBytes{raw->Bool in
            guard let ctx=CGContext(data:raw.baseAddress,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue|CGBitmapInfo.byteOrder32Big.rawValue) else{return false}
            ctx.draw(image,in:CGRect(x:0,y:0,width:width,height:height))
            return true
        }
        guard rendered else{return fallbackAdaptive}
        if let choice=CoverHueSelection.select(bytes){
            return adaptive(choice.hue,choice.secondary,choice.saturation,brightness:choice.brightness)
        }
        let hue=CoverHarmony.neutralHue(bytes)
        return adaptive(hue,CoverHarmony.secondary(primary:hue,candidate:nil),0.68,brightness:0.78,neutral:true)
    }
    static var current:Palette{palette(GamePreferences.theme)}
}

final class CoverCache {
    static let shared=CoverCache()
    static let changed=Notification.Name("MT.cover.changed")
    private let cache=NSCache<NSString,UIImage>()
    private init(){cache.countLimit=100;cache.totalCostLimit=32*1024*1024}
    func cached(_ url:URL)->UIImage?{cache.object(forKey:url.path as NSString)}
    func image(_ url:URL)->UIImage?{
        if let value=cached(url){return value}
        guard let source=CGImageSourceCreateWithURL(url as CFURL,nil),
              let image=CGImageSourceCreateThumbnailAtIndex(source,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceShouldCacheImmediately:true,
                kCGImageSourceThumbnailMaxPixelSize:320
              ] as CFDictionary) else{return nil}
        let value=UIImage(cgImage:image)
        cache.setObject(value,forKey:url.path as NSString,cost:image.bytesPerRow*image.height)
        return value
    }
    func invalidate(_ url:URL){
        cache.removeObject(forKey:url.path as NSString)
        DispatchQueue.main.async{NotificationCenter.default.post(name:Self.changed,object:url.path)}
    }
    static func jpeg(_ data:Data)->Data? {
        guard let source=CGImageSourceCreateWithData(data as CFData,nil),
              let image=CGImageSourceCreateThumbnailAtIndex(source,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:600
              ] as CFDictionary) else{return nil}
        return UIImage(cgImage:image).jpegData(compressionQuality:0.87)
    }
}
struct SongArtwork:View {
    let track:SavedTrack
    let size:CGFloat
    var cornerRadius:CGFloat=12
    var compactScrolling=false
    @AppStorage("MT.theme") private var theme="Classic"
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var displayed:UIImage?
    @State private var loadedPath:String?
    @State private var revision=0
    var body:some View {
        let url=Game.displayCoverURL(track)
        let path=url?.path
        let image=(loadedPath==path ? displayed:nil) ?? url.flatMap{CoverCache.shared.cached($0)}
        ZStack {
            RoundedRectangle(cornerRadius:cornerRadius).fill(LinearGradient(colors:[ThemeStyle.accent(theme).opacity(0.48),ThemeStyle.card(theme)],startPoint:.topLeading,endPoint:.bottomTrailing))
            Image(systemName:"music.note").font(.system(size:22,weight:.semibold)).foregroundStyle(.white).opacity(image==nil ? 1:0)
            if let image=image{
                Image(uiImage:image).resizable().scaledToFill()
                    .transition(.opacity.combined(with:.scale(scale:0.97)))
            }
        }.frame(width:size,height:size).clipShape(RoundedRectangle(cornerRadius:cornerRadius))
        .task(id:(path ?? "")+"#"+String(revision)){
            guard let url=url else{displayed=nil;loadedPath=nil;return}
            if let cached=CoverCache.shared.cached(url){
                loadedPath=url.path;displayed=cached
                return
            }
            let next=await Task.detached(priority:.utility){CoverCache.shared.image(url)}.value
            guard !Task.isCancelled else{return}
            if compactScrolling || reduced{
                var transaction=Transaction(animation:nil)
                transaction.disablesAnimations=true
                withTransaction(transaction){loadedPath=url.path;displayed=next}
            }else{
                withAnimation(.easeOut(duration:0.23)){loadedPath=url.path;displayed=next}
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:CoverCache.changed)){event in
            if (event.object as? String)==path{displayed=nil;loadedPath=nil;revision+=1}
        }
    }
}
struct SongRowGestures:UIViewRepresentable {
    var tap:()->Void
    var pressing:(Bool,CGPoint)->Void
    var holding:(Bool)->Void
    var held:()->Void
    var drag:(CGFloat)->Void
    var swiped:(Bool)->Void
    var nativeTap=false
    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeUIView(context:Context)->UIView {
        let v=UIView();v.backgroundColor = .clear
        let c=context.coordinator
        let touch=UILongPressGestureRecognizer(target:c,action:#selector(Coordinator.didPress(_:)))
        touch.minimumPressDuration=0;touch.allowableMovement=12;touch.delegate=c;touch.cancelsTouchesInView=false
        let pan=UIPanGestureRecognizer(target:c,action:#selector(Coordinator.didPan(_:)));pan.delegate=c
        v.addGestureRecognizer(touch);v.addGestureRecognizer(pan)
        if nativeTap{
            let tap=UITapGestureRecognizer(target:c,action:#selector(Coordinator.didTap(_:)))
            tap.delegate=c;tap.cancelsTouchesInView=false
            v.addGestureRecognizer(tap)
        }
        return v
    }
    func updateUIView(_ uiView:UIView,context:Context){context.coordinator.parent=self}
    static func dismantleUIView(_ uiView:UIView,coordinator:Coordinator){coordinator.invalidateTimers()}
    final class Coordinator:NSObject,UIGestureRecognizerDelegate {
        var parent:SongRowGestures
        var timer:DispatchWorkItem?
        var holdTimer:DispatchWorkItem?
        var touchToken:UUID?
        var origin=CGPoint.zero
        var didHold=false
        var moved=false
        init(_ parent:SongRowGestures){self.parent=parent}
        func invalidateTimers(){
            touchToken=nil
            holdTimer?.cancel();holdTimer=nil
            timer?.cancel();timer=nil
        }
        func cancel(){
            invalidateTimers()
            parent.holding(false)
            parent.pressing(false,origin)
        }
        @objc func didTap(_ recognizer:UITapGestureRecognizer){
            guard recognizer.state == .ended,!didHold,!moved else{return}
            parent.tap()
        }
        @objc func didPress(_ recognizer:UILongPressGestureRecognizer) {
            switch recognizer.state {
            case .began:
                invalidateTimers()
                didHold=false;moved=false;origin=recognizer.location(in:recognizer.view)
                let token=UUID();touchToken=token
                parent.pressing(true,origin)
                let hold=DispatchWorkItem{[weak self,weak recognizer] in
                    guard let self=self,let recognizer=recognizer,self.touchToken==token,!self.moved,
                          recognizer.state == .began || recognizer.state == .changed else{return}
                    self.parent.holding(true)
                }
                holdTimer=hold
                DispatchQueue.main.asyncAfter(deadline:.now()+0.45,execute:hold)
                let task=DispatchWorkItem{[weak self,weak recognizer] in
                    guard let self=self,let recognizer=recognizer,self.touchToken==token,!self.moved,
                          recognizer.state == .began || recognizer.state == .changed else{return}
                    self.didHold=true;self.parent.holding(false);self.parent.pressing(false,self.origin);self.parent.held()
                }
                timer=task;DispatchQueue.main.asyncAfter(deadline:.now()+3,execute:task)
            case .changed:
                let p=recognizer.location(in:recognizer.view)
                if hypot(p.x-origin.x,p.y-origin.y)>12{moved=true;cancel()}
            case .ended:
                let point=recognizer.location(in:recognizer.view)
                let isTap = !didHold && !moved && hypot(point.x-origin.x,point.y-origin.y)<=12
                cancel()
                if isTap && !parent.nativeTap{parent.tap()}
            case .cancelled,.failed:moved=true;cancel()
            default:break
            }
        }
        @objc func didPan(_ recognizer:UIPanGestureRecognizer){
            let x=recognizer.translation(in:recognizer.view).x
            switch recognizer.state{
            case .began:moved=true;cancel()
            case .changed:
                // Both directions retain the original compact 105pt reveal.
                // Left is slightly more resistant and needs a deliberate swipe.
                parent.drag(x<0 ? max(-105,x*0.50):min(105,x*0.62))
            case .ended:
                parent.drag(0)
                if x < -145 {parent.swiped(true)}
                else if x > 100 {parent.swiped(false)}
            case .cancelled,.failed:parent.drag(0)
            default:break
            }
        }
        func gestureRecognizerShouldBegin(_ gestureRecognizer:UIGestureRecognizer)->Bool {
            if let p=gestureRecognizer as? UIPanGestureRecognizer{let v=p.velocity(in:p.view);return abs(v.x)>abs(v.y)*1.6}
            return true
        }
        func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldRecognizeSimultaneouslyWith otherGestureRecognizer:UIGestureRecognizer)->Bool{true}
    }
}
struct LibrarySongRow:View {
    let track:SavedTrack
    let selected:Bool
    let busy:Bool
    let selectionNamespace:Namespace.ID
    var select:()->Void
    var favorite:()->Void
    var stats:()->Void
    var remove:()->Void
    var addPlaylist:()->Void
    var spectrum=false
    var spectrumAccent:Color = .white
    @AppStorage("MT.theme") private var theme="Classic"
    @Environment(\.accessibilityReduceMotion) var reduced
    @State private var waves:[PressWave]=[]
    @State private var fill:CGFloat=0
    @State private var offset:CGFloat=0
    @State private var holdingArtwork=false
    @State private var touching=false
    @State private var holdStarted=Date()
    var body:some View {
        ZStack(alignment:.trailing) {
            if offset != 0 {RoundedRectangle(cornerRadius:17).fill(offset<0 ? ThemeStyle.miss.opacity(0.85):ThemeStyle.accent(theme).opacity(0.32));HStack{if offset>0{Image(systemName:"music.note.list").padding(.leading,24);Spacer()}else{Spacer();Image(systemName:"trash.fill").padding(.trailing,24)}}}
            HStack(spacing:12){
                HStack(spacing:12){
                    TimelineView(.animation(minimumInterval:1.0/30,paused:!holdingArtwork || reduced)){timeline in
                        let elapsed=max(0,timeline.date.timeIntervalSince(holdStarted))
                        let angle=holdingArtwork && !reduced ? sin(elapsed*2*Double.pi*4.2)*2.1:0
                        SongArtwork(track:track,size:spectrum ? 46:56)
                            .padding(spectrum ? 3:0)
                            .overlay{if spectrum && selected{SpectrumCoverBorder(accent:spectrumAccent,paused:offset != 0)}}
                            .scaleEffect(spectrum && selected && !reduced ? 1.055:1)
                            .animation(reduced ? nil:SpectrumStyle.selection,value:selected)
                            .rotationEffect(.degrees(angle))
                            .scaleEffect(holdingArtwork && !reduced ? 1.035:1)
                            .animation(reduced ? nil:.easeOut(duration:0.12),value:holdingArtwork)
                    }
                    VStack(alignment:.leading,spacing:4){
                        Text(track.displayTitle).font(.system(size:14,weight:.semibold)).lineLimit(1).foregroundStyle(.white).frame(height:20,alignment:.leading)
                        Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        HStack(spacing:5){Text(track.timeLabel);if let bpm=track.bpm{Text("· \(Int(bpm.rounded())) BPM")};if track.completions>0{Image(systemName:"checkmark.seal.fill").foregroundStyle(ThemeStyle.complete)}}
                            .font(.caption2).foregroundStyle(.secondary)
                        Text("Best \(track.best)").font(.caption2.bold()).foregroundStyle(ThemeStyle.medal)
                    }.frame(maxWidth:.infinity,alignment:.leading).layoutPriority(1)
                }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                .overlay {
                    SongRowGestures(tap:{if !busy{select()}},pressing:{ active,point in
                        touching=active && !busy
                        if active && !busy {
                            let wave=PressWave(point:CGPoint(x:point.x+12,y:point.y+12),time:Date())
                            waves.append(wave);if waves.count>6{waves.removeFirst()}
                            DispatchQueue.main.asyncAfter(deadline:.now()+0.5){waves.removeAll{$0.id==wave.id}}
                        }
                    },holding:{active in
                        if active && !busy {
                            holdStarted=Date()
                            holdingArtwork=true
                            if GamePreferences.vibration>0{
                                UIImpactFeedbackGenerator(style:.light).impactOccurred(intensity:CGFloat(min(1,GamePreferences.vibration)*0.65))
                            }
                            fill=0
                            withAnimation(.linear(duration:2.55)){fill=1}
                        }else{
                            holdingArtwork=false
                            withAnimation(.easeOut(duration:0.12)){fill=0}
                        }
                    },held:{if !busy{
                        if GamePreferences.vibration>0{
                            UIImpactFeedbackGenerator(style:.medium).impactOccurred(intensity:CGFloat(min(1,GamePreferences.vibration)))
                        }
                        stats()
                    }},drag:{value in if !busy{offset=value}},swiped:{left in if !busy{if left{remove()}else{addPlaylist()}}})
                }
                Button {
                    if GamePreferences.vibration>0 {
                        UIImpactFeedbackGenerator(style:.light).impactOccurred(intensity:CGFloat(min(1,GamePreferences.vibration)*0.45))
                    }
                    withAnimation(reduced ? nil:SongMenuMotion.favorite){favorite()}
                } label: {
                    ZStack {
                        if track.favorite==true {
                            Image(systemName:"heart.fill").foregroundStyle(ThemeStyle.accent(theme))
                                .transition(.scale(scale:0.68).combined(with:.opacity))
                        }else{
                            Image(systemName:"heart").foregroundStyle(Color.secondary)
                                .transition(.scale(scale:0.84).combined(with:.opacity))
                        }
                    }
                    .font(.system(size:20,weight:.medium))
                    .frame(width:44,height:44)
                    .contentShape(Rectangle())
                    .animation(reduced ? nil:SongMenuMotion.favorite,value:track.favorite)
                }
                .buttonStyle(RippleButtonStyle(radius:12))
                .accessibilityLabel(track.favorite==true ? "Remove from favorites":"Add to favorites")
            }.padding(spectrum ? 8:12).frame(height:spectrum ? 86:104)
            .background {
                GeometryReader{geo in
                    ZStack(alignment:.leading){
                        RoundedRectangle(cornerRadius:spectrum ? 3:17).fill(spectrum ? SpectrumStyle.base:ThemeStyle.card(theme))
                        RoundedRectangle(cornerRadius:17).fill(ThemeStyle.accent(theme).opacity(selected ? 0.045:0))
                        Rectangle().fill(ThemeStyle.accent(theme).opacity(0.22)).frame(width:geo.size.width*fill)
                    }.clipShape(RoundedRectangle(cornerRadius:17))
                }
            }.overlay{RippleLayer(waves:waves,color:ThemeStyle.accent(theme),reduced:reduced).clipShape(RoundedRectangle(cornerRadius:17)).allowsHitTesting(false).accessibilityHidden(true)}
            .overlay {
                Group {
                    if selected && offset==0 && !spectrum {
                        SelectedSongOutline(theme:theme,radius:17)
                            .padding(4).transition(.opacity)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .scaleEffect(touching && !reduced ? 0.986:1)
            .animation(reduced ? nil:SongMenuMotion.press,value:touching)
            .animation(reduced ? nil:SongMenuMotion.selection,value:selected)
            .animation(reduced ? nil:SongMenuMotion.content,value:track.favorite)
            .offset(x:offset).animation(reduced ? nil:.easeOut(duration:0.38),value:offset==0)
        }.clipShape(RoundedRectangle(cornerRadius:17).inset(by:-6)).accessibilityElement(children:.combine)
        .onChange(of:busy){value in if value{touching=false;holdingArtwork=false;offset=0;withAnimation(reduced ? nil:.easeOut(duration:0.12)){fill=0}}}
        .onDisappear{touching=false;holdingArtwork=false;fill=0}
        .accessibilityAddTraits(.isButton)
        .accessibilityAction{if !busy{select()}}
        .accessibilityAction(named:Text("Song statistics")){stats()}
        .accessibilityAction(named:Text("Delete song")){if !busy{remove()}}
        .accessibilityAction(named:Text(track.favorite==true ? "Remove from favorites":"Add to favorites")){
            withAnimation(reduced ? nil:SongMenuMotion.favorite){favorite()}
        }
        .accessibilityAction(named:Text("Add to playlist")){if !busy{addPlaylist()}}
    }
}
struct TrackResultsScreen:View {
    @ObservedObject var game:Game
    let trackID:UUID
    var onClose:(()->Void)?=nil
    @Environment(\.dismiss) var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var historyOpen=false
    @State private var selectedSession:PlayRecord?
    @State private var editing=false
    private var spectrum:Bool{SpectrumStyle.enabled}
    private var statsAccent:Color{SpectrumStyle.accent(ThemeStyle.current.accent)}

    private var songEditHeader:some View{
        HStack(spacing:12){
            Button{cancelLookup();editing=false}label:{
                SpectrumIcon(symbol:"chevron.left",size:21).foregroundStyle(.white)
                    .frame(width:44,height:44).background(SpectrumStyle.surface)
            }.buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Cancel")
            VStack(alignment:.leading,spacing:4){
                Text("MAGIC TILES / SPECTRUM").font(.caption2.weight(.heavy)).tracking(1.6).foregroundStyle(.secondary)
                Text("EDIT SONG").font(.custom("AvenirNext-Heavy",size:30)).italic().lineLimit(1).minimumScaleFactor(0.7)
            }
            Spacer(minLength:0)
        }.padding(.horizontal,16).padding(.vertical,10).background(SpectrumStyle.base)
    }
    private func songEditBanner(_ track:SavedTrack)->some View{
        let number=String(format:"%02d",(game.library.firstIndex(where:{$0.id==trackID}) ?? 0)+1)
        return HStack(spacing:12){
            VStack(alignment:.leading,spacing:9){
                Text("TRACK / "+number).font(.caption2.weight(.heavy)).tracking(1.6).foregroundStyle(statsAccent)
                Text((name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? track.displayTitle:name).uppercased())
                    .font(.custom("AvenirNext-Heavy",size:26)).italic().lineLimit(3).minimumScaleFactor(0.68)
                    .foregroundStyle(.white)
                Text((artist.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? "Unknown artist":artist)+" · "+track.timeLabel)
                    .font(.caption).foregroundStyle(.white.opacity(0.72)).lineLimit(2)
            }.frame(maxWidth:.infinity,alignment:.leading)
            Group{
                if let pendingCover,let image=UIImage(data:pendingCover){
                    Image(uiImage:image).resizable().scaledToFill().frame(width:86,height:86).clipped()
                }else{SongArtwork(track:track,size:86,cornerRadius:0)}
            }.padding(4).overlay{SpectrumCoverBorder(accent:statsAccent,radius:0)}
        }.padding(16).frame(minHeight:144)
            .background{SpectrumBannerPaint(palette:ThemeStyle.current,number:"",stripeTrigger:track.id.uuidString)}
    }
    private func songEditField(_ title:String,placeholder:String,text:Binding<String>)->some View{
        VStack(alignment:.leading,spacing:10){
            Text(title).font(.caption2.weight(.heavy)).tracking(1).foregroundStyle(.secondary)
            TextField(placeholder,text:text).font(.body).foregroundStyle(.white).tint(statsAccent)
                .textInputAutocapitalization(.words).submitLabel(.done).frame(minHeight:32)
        }.padding(13).frame(maxWidth:.infinity,alignment:.leading).background(SpectrumStyle.surface)
    }
    private var songEditMetadata:some View{
        VStack(alignment:.leading,spacing:8){
            songEditField("TITLE",placeholder:"Title",text:$name)
            songEditField("ARTIST",placeholder:"Unknown artist",text:$artist)
            if let fields=splitFields{
                Button{
                    withAnimation(reduced ? nil:.spring(response:0.26,dampingFraction:0.77)){artist=fields.0;name=fields.1}
                }label:{
                    HStack(spacing:10){
                        SpectrumIcon(symbol:"song.split",size:20)
                        Text("Split artist & title").font(.subheadline.weight(.heavy))
                        Spacer(minLength:4);SpectrumIcon(symbol:"arrow.right",size:21)
                    }.foregroundStyle(statsAccent).padding(.horizontal,14).frame(minHeight:46)
                        .overlay{Rectangle().strokeBorder(statsAccent,lineWidth:1)}
                        .contentShape(Rectangle())
                }.buttonStyle(MenuMotionButtonStyle()).disabled(editorBusy)
                Text("Artist - Title → separate fields").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private var songEditSave:some View{
        Button{
            error=game.updateSongInfo(trackID,title:name,artist:artist,cover:pendingCover,restoreCover:removeCover,lyrics:lyrics)
            if error.isEmpty{editing=false}
        }label:{
            SpectrumReadyLabel(title:"SAVE",accent:statsAccent,animateOnAppear:false)
        }.buttonStyle(MenuMotionButtonStyle())
            .disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || editorBusy)
            .opacity(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || editorBusy ? 0.4:1)
    }
    private func songEditorAction(_ title:String,icon:String)->some View{
        HStack(spacing:10){
            SpectrumIcon(symbol:icon,size:21).foregroundStyle(statsAccent)
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white).fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:4)
            SpectrumIcon(symbol:"chevron.right",size:15).foregroundStyle(statsAccent)
        }.padding(.horizontal,12).padding(.vertical,9).frame(minHeight:44)
            .background(SpectrumStyle.base).contentShape(Rectangle())
    }
    private func songEditorSection(_ title:String)->some View{
        Text(title).font(.custom("AvenirNext-Heavy",size:21)).italic().foregroundStyle(.white)
            .frame(maxWidth:.infinity,alignment:.leading).padding(.top,8)
    }
    private var songEditLyrics:some View{
        VStack(alignment:.leading,spacing:10){
                            Text("BACKGROUND LYRICS").font(.caption2.weight(.heavy)).tracking(1).foregroundStyle(.secondary)
                            TextEditor(text:$lyrics).font(.subheadline).scrollContentBackground(.hidden).frame(minHeight:180,maxHeight:260).padding(10).background(SpectrumStyle.base)
                            Text(TimedLyrics.hasWords(lyrics) ? "LRC timestamps found. Blank timed lines hide the lyrics during instrumental sections." : "No timestamps. Plain text is kept, but will not play in the background. Find timed lyrics or recognize audio locally.").font(.caption).foregroundStyle(.secondary).padding(.bottom,8)
                            if let candidate=alternateLyrics{
                                Text(candidate.description).font(.caption).foregroundStyle(.orange)
                                Button("Use alternate LRC · check timing"){
                                    lyrics=candidate.text;alternateLyrics=nil
                                    lookupStatus="Alternate timestamps loaded. Review before saving."
                                }.buttonStyle(MenuMotionButtonStyle()).foregroundStyle(statsAccent).padding(.vertical,10).disabled(editorBusy)
                            }
                            SpectrumEditorPicker(title:"Lyrics source",selection:$lyricSource,options:TrackLookup.lyricSources.map{($0,$0)},accent:statsAccent).disabled(editorBusy)
                            Button{findLyrics()}label:{songEditorAction("Find lyrics online",icon:"magnifyingglass")}
                                .buttonStyle(MenuMotionButtonStyle()).foregroundStyle(statsAccent).disabled(editorBusy)
                            Divider()
                            if let search=webSearch("lyrics / текст песни"){
                                Link(destination:search){songEditorAction("Search lyrics in browser",icon:"song.browser")}
                                    .foregroundStyle(statsAccent)
                            }
                            Divider()
                            SpectrumEditorPicker(title:"Recognition language",selection:$speechLanguage,options:[("Device language","Device"),("English","en-US"),("Russian","ru-RU"),("Spanish","es-ES"),("French","fr-FR"),("German","de-DE"),("Japanese","ja-JP"),("Korean","ko-KR")],accent:statsAccent).disabled(editorBusy)
                            Button{transcribe()}label:{songEditorAction(lyrics.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? "Recognize lyrics with Phonon · Beta":"Synchronize lyrics with Phonon · Beta",icon:"waveform.path")}
                                .buttonStyle(MenuMotionButtonStyle()).foregroundStyle(statsAccent)
                                .disabled(editorBusy || game.audioURL(for:trackID)==nil)
                            Text("Phonon isolates vocals before on-device speech recognition when supported. Existing lyrics are preserved and aligned; an empty editor can generate a timestamped draft for review. Weak matches are rejected. No audio is uploaded.").font(.caption).foregroundStyle(.secondary).padding(.bottom,12)
        }.padding(12).background(SpectrumStyle.surface)
    }
    private var songEditCover:some View{
        VStack(alignment:.leading,spacing:10){
            if pendingCover==nil,let track=game.library.first(where:{$0.id==trackID}){
                SongArtwork(track:track,size:132,cornerRadius:0).frame(maxWidth:.infinity).padding(.vertical,8)
            }
                            if let pendingCover=pendingCover,let image=UIImage(data:pendingCover){
                                Image(uiImage:image).resizable().scaledToFit().frame(maxHeight:160).frame(maxWidth:.infinity).padding(.vertical,12)
                                Divider()
                            }
                            SpectrumEditorPicker(title:"Cover source",selection:$coverSource,options:TrackLookup.coverSources.map{($0,$0)},accent:statsAccent).disabled(editorBusy)
                            Button{findCover()}label:{songEditorAction("Find cover online",icon:"magnifyingglass")}
                                .buttonStyle(MenuMotionButtonStyle()).foregroundStyle(statsAccent).disabled(editorBusy)
                            Divider()
                            if let search=webSearch("album cover"){
                                Link(destination:search){songEditorAction("Search cover in browser",icon:"song.browser")}
                                    .foregroundStyle(statsAccent)
                            }
                            Divider()
                            PhotosPicker(selection:$artwork,matching:.images){
                                songEditorAction("Choose cover from Photos",icon:"song.cover")
                            }.buttonStyle(MenuMotionButtonStyle()).foregroundStyle(statsAccent).disabled(editorBusy)
                            Divider()
                            Button{pendingCover=nil;removeCover=true;artwork=nil}label:{songEditorAction("Restore embedded cover",icon:"song.restore")}
                                .buttonStyle(MenuMotionButtonStyle()).disabled(editorBusy)
        }.padding(12).background(SpectrumStyle.surface)
    }
    @ViewBuilder private var songEditStatus:some View{
                            if lookupBusy{HStack{ProgressView();Text(lookupStatus).font(.caption);Spacer();Button("Cancel"){metadataTask?.cancel()}}.padding(.vertical,10)}
                            else if !lookupStatus.isEmpty{Text(lookupStatus).font(.caption).foregroundStyle(.secondary).padding(.top,10)}
                            if readingCover{ProgressView().padding(.top,10)}
                            if !error.isEmpty{Text(error).foregroundStyle(.orange).font(.caption).padding(.top,10)}
                            Text("Online lookups send only song title, artist, album and duration to metadata services. Review the match before saving. Local edits do not change the original audio file.").font(.footnote).foregroundStyle(.secondary).padding(.vertical,15)
    }
    private var spectrumSongEditor:some View{
        VStack(spacing:0){
            songEditHeader
            ScrollView{
                VStack(alignment:.leading,spacing:10){
                    if let track=game.library.first(where:{$0.id==trackID}){songEditBanner(track)}
                    songEditMetadata
                    songEditSave
                    if !error.isEmpty{Text(error).font(.caption).foregroundStyle(.orange)}
                    songEditorSection("LYRICS")
                    songEditLyrics
                    songEditorSection("COVER")
                    songEditCover
                    songEditStatus
                }.padding(16).frame(maxWidth:620).frame(maxWidth:.infinity)
            }.scrollDismissesKeyboard(.interactively)
        }.background(SpectrumStyle.base.ignoresSafeArea()).preferredColorScheme(.dark)
    }
    private var splitFields:(String,String)? {
        for separator in [" - "," – "," — "]{
            if let range=name.range(of:separator){
                let a=String(name[..<range.lowerBound]).trimmingCharacters(in:.whitespacesAndNewlines)
                let t=String(name[range.upperBound...]).trimmingCharacters(in:.whitespacesAndNewlines)
                if !a.isEmpty && !t.isEmpty{return (a,t)}
            }
        }
        return nil
    }
    private func close(){if let onClose{onClose()}else{dismiss()}}
    private func pageMotion(_ action:()->Void){withAnimation(reduced ? nil:.linear(duration:0.58)){action()}}
    private func statsHeader(_ title:String,back:@escaping ()->Void)->some View{
        HStack(spacing:10){
            Button(action:back){SpectrumIcon(symbol:"chevron.left",size:20).frame(width:44,height:44).background(SpectrumStyle.surface)}
                .buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Back")
            VStack(alignment:.leading,spacing:4){
                Text("MAGIC TILES / SPECTRUM").font(.caption2.bold()).tracking(1).foregroundStyle(.secondary)
                Text(title).font(.custom("AvenirNext-Heavy",size:26)).italic().lineLimit(2)
            }
            Spacer(minLength:0)
        }.foregroundStyle(.white)
    }
    private func statsBanner(_ track:SavedTrack)->some View{
        HStack(spacing:12){
            VStack(alignment:.leading,spacing:6){
                Text("TRACK").font(.caption2.bold()).tracking(1).foregroundStyle(statsAccent)
                Text(track.displayTitle.uppercased()).font(.custom("AvenirNext-Heavy",size:23)).italic().lineLimit(3).minimumScaleFactor(0.7)
                Text(track.artist+" · "+track.timeLabel).font(.caption).foregroundStyle(.white.opacity(0.8))
            }.frame(maxWidth:.infinity,alignment:.leading)
            SongArtwork(track:track,size:88,cornerRadius:0).padding(3).overlay{SpectrumCoverBorder(accent:statsAccent,radius:0)}
        }.padding(16).background{SpectrumBannerPaint(palette:ThemeStyle.current,number:"")}
    }
    private var trackRecords:[PlayRecord]{game.history.filter{$0.fingerprint==game.library.first(where:{$0.id==trackID})?.fingerprint}}
    private func historyChart(_ records:[PlayRecord])->some View{
        Chart(Array(records.prefix(30)).reversed()){rec in
            LineMark(x:.value("Date",rec.date),y:.value("Accuracy",rec.accuracy)).foregroundStyle(statsAccent)
            PointMark(x:.value("Date",rec.date),y:.value("Accuracy",rec.accuracy)).foregroundStyle(statsAccent)
        }.chartYScale(domain:0...100).frame(height:170).padding(12).background(SpectrumStyle.surface)
    }
    private var historyPage:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:12){
                statsHeader("SESSION HISTORY"){pageMotion{historyOpen=false}}
                if let track=game.library.first(where:{$0.id==trackID}){statsBanner(track)}
                SpectrumStatsStrip(values:[("SESSIONS",String(trackRecords.count)),("MISSES",String(trackRecords.reduce(0){$0+$1.totalMisses}))])
                if trackRecords.count>1{Text("RECENT ACCURACY").font(.headline.weight(.heavy)).italic();historyChart(trackRecords)}
                Text("ALL SESSIONS").font(.headline.weight(.heavy)).italic()
                ForEach(trackRecords.prefix(50)){rec in
                    Button{pageMotion{selectedSession=rec}}label:{
                        HStack{
                            VStack(alignment:.leading,spacing:4){
                                Text(rec.date.formatted(date:.abbreviated,time:.shortened)).font(.subheadline.bold()).foregroundStyle(.white)
                                Text(rec.mode+" · "+(rec.engine.flatMap{ChartEngine(rawValue:$0)}?.title ?? "Legacy")).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength:4)
                            VStack(alignment:.trailing,spacing:3){
                                Text(rec.score.formatted()).font(.headline.weight(.heavy)).italic().foregroundStyle(ThemeStyle.medal)
                                Text(String(format:"%.1f%%",rec.accuracy)).font(.caption).foregroundStyle(statsAccent)
                            }
                            SpectrumIcon(symbol:"chevron.right",size:16).foregroundStyle(.secondary)
                        }.padding(12).frame(minHeight:64).background(SpectrumStyle.surface)
                    }.buttonStyle(MenuMotionButtonStyle())
                }
                if trackRecords.isEmpty{Text("No sessions yet.").foregroundStyle(.secondary)}
            }.padding(16)
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(SpectrumStyle.base.ignoresSafeArea())
    }
    private func sessionPage(_ rec:PlayRecord)->some View{
        ScrollView{
            VStack(alignment:.leading,spacing:12){
                statsHeader("SESSION RESULTS"){pageMotion{selectedSession=nil}}
                if let track=game.library.first(where:{$0.id==trackID}){statsBanner(track)}
                Text(rec.date.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(.secondary)
                ResultsDetail(record:rec).background(SpectrumStyle.surface)
            }.padding(16)
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(SpectrumStyle.base.ignoresSafeArea())
    }
    @State private var name=""
    @State private var artist=""
    @State private var lyrics=""
    @State private var artwork:PhotosPickerItem?
    @State private var pendingCover:Data?
    @State private var removeCover=false
    @State private var error=""
    @State private var readingCover=false
    @State private var metadataTask:Task<Void,Never>?
    @State private var lookupBusy=false
    @State private var lookupStatus=""
    @State private var speechLanguage="Device"
    @State private var coverSource="Auto"
    @State private var lyricSource="Auto"
    @State private var alternateLyrics:TrackLookup.LyricsMatch?
    private func webSearch(_ suffix:String)->URL?{
        var parts=URLComponents(string:"https://www.google.com/search")
        parts?.queryItems=[URLQueryItem(name:"q",value:name+" "+artist+" "+suffix)]
        return parts?.url
    }
    private var editorBusy:Bool{readingCover || lookupBusy}
    private func query()->TrackLookup.Query?{
        guard let track=game.library.first(where:{$0.id==trackID}) else{return nil}
        return TrackLookup.Query(title:name,artist:artist,album:track.metadata?.album ?? "",duration:track.duration)
    }
    private func cancelLookup(){
        metadataTask?.cancel();metadataTask=nil;lookupBusy=false
    }
    private func findCover(){
        guard !editorBusy,let query=query() else{return}
        lookupBusy=true;error="";lookupStatus="Searching cover · "+coverSource+"…"
        let source=coverSource
        metadataTask=Task{@MainActor in
            defer{lookupBusy=false;metadataTask=nil}
            do{
                let match=try await TrackLookup.cover(query,source:source)
                try Task.checkCancellation()
                pendingCover=match.data;removeCover=false;artwork=nil
                lookupStatus="Cover found · "+match.description 
            }catch is CancellationError{}
            catch{self.error=error.localizedDescription;lookupStatus=""}
        }
    }
    @MainActor private func improveTiming(reference:String,url:URL,language:String)async throws{
        let result=try await LocalLyricSpeech.transcribe(url,language:language,separationStatus:{lookupStatus=$0}){part,total in
            lookupStatus="Synchronizing lyrics locally · \(part)/\(total)"
        }
        try Task.checkCancellation()
        let aligned=await Task.detached(priority:.utility){LyricAlignment.align(reference:reference,recognized:result.lrc)}.value
        try Task.checkCancellation()
        guard let aligned=aligned else{
            lookupStatus="Original lyrics kept. Local alignment was not reliable enough."
            return
        }
        lyrics=aligned.lrc;alternateLyrics=nil
        lookupStatus=(result.usedVocals ? "Phonon vocals · ":"Original audio · ")+"\(aligned.linked)/\(aligned.total) words linked. Original lyrics kept; no invented timestamps."
    }
    private func findLyrics(){
        guard !editorBusy,let query=query() else{return}
        lookupBusy=true;error="";lookupStatus="Searching lyrics · "+lyricSource+"…";alternateLyrics=nil
        let source=lyricSource,language=speechLanguage
        let audio=game.audioURL(for:trackID)
        metadataTask=Task{@MainActor in
            defer{lookupBusy=false;metadataTask=nil}
            do{
                let match=try await TrackLookup.lyrics(query,source:source)
                try Task.checkCancellation()
                if match.needsTimingReview{
                    alternateLyrics=match
                    lookupStatus="Timed lyrics found for another recording. Review before replacing. "+match.description
                    return
                }
                if !match.synced && TimedLyrics.hasWords(lyrics){
                    lookupStatus="Existing synchronized lyrics kept."
                }else if !TimedLyrics.needsWordTiming(lyrics) && TimedLyrics.needsWordTiming(match.text){
                    lookupStatus="Existing word timestamps kept."
                }else{
                    lyrics=match.text;alternateLyrics=nil
                    lookupStatus=(match.synced ? "Synced lyrics found · ":"Original lyrics found · ")+match.description
                }
                if TimedLyrics.needsWordTiming(lyrics),let audio=audio{
                    let reference=lyrics
                    do{try await improveTiming(reference:reference,url:audio,language:language)}
                    catch is CancellationError{throw CancellationError()}
                    catch{lookupStatus="Original lyrics kept. Local synchronization unavailable: "+error.localizedDescription}
                }
            }catch is CancellationError{}
            catch{self.error=error.localizedDescription;lookupStatus=""}
        }
    }
    private func transcribe(){
        guard !editorBusy,let url=game.audioURL(for:trackID) else{return}
        lookupBusy=true;error="";lookupStatus="Preparing local synchronization…"
        let language=speechLanguage,reference=lyrics
        metadataTask=Task{@MainActor in
            defer{lookupBusy=false;metadataTask=nil}
            do{
                if reference.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{
                    let result=try await LocalLyricSpeech.transcribe(url,language:language,generate:true,separationStatus:{lookupStatus=$0}){part,total in
                        lookupStatus="Recognizing lyrics locally · \(part)/\(total)"
                    }
                    try Task.checkCancellation()
                    // Preview in the editor; the user must explicitly save.
                    lyrics=result.lrc;alternateLyrics=nil
                    lookupStatus=(result.usedVocals ? "Phonon vocals":"Original audio")+" · \(result.recognized)/\(result.total) segments recognized. Review the draft and timestamps before saving."
                }else{try await improveTiming(reference:reference,url:url,language:language)}
            }
            catch is CancellationError{}
            catch{lookupStatus="Original lyrics kept. "+error.localizedDescription}
        }
    }
    private var trackResultsContent:some View {
        NavigationStack {
            VStack(spacing:0){
                if spectrum{
                    statsHeader("SONG STATISTICS",back:close)
                        .padding(.horizontal,20).padding(.vertical,10)
                        .frame(maxWidth:.infinity).background(SpectrumStyle.base)
                }
                ScrollView {
                if let track=game.library.first(where:{$0.id==trackID}){
                    VStack(alignment:.leading,spacing:18){
                        if spectrum{
                            statsBanner(track)
                        }else{
                            HStack(spacing:16){
                                SongArtwork(track:track,size:88)
                                VStack(alignment:.leading,spacing:6){Text(track.displayTitle).font(.title2.bold());Text(track.artist).foregroundStyle(.secondary);Text(track.timeLabel).font(.caption)}
                                Spacer(minLength:0)
                            }
                        }
                        Button{ name=track.displayTitle;artist=track.userArtist ?? track.metadata?.artist ?? "";lyrics=track.displayLyrics;pendingCover=nil;removeCover=false;artwork=nil;error="";lookupStatus="";alternateLyrics=nil;editing=true }label:{
                            if spectrum{
                                HStack(spacing:10){
                                    SpectrumIcon(symbol:"pencil",size:21)
                                    Text("EDIT SONG INFORMATION").font(.subheadline.weight(.heavy)).italic().lineLimit(2)
                                    Spacer(minLength:4);SpectrumIcon(symbol:"arrow.right",size:20)
                                }.foregroundStyle(statsAccent).padding(.horizontal,14).frame(minHeight:48)
                                    .background(SpectrumStyle.surface).overlay{Rectangle().strokeBorder(statsAccent.opacity(0.45))}
                            }else{
                                Label("Edit song information",systemImage:"pencil").font(.subheadline.weight(.semibold)).frame(maxWidth:.infinity).padding(.vertical,13).foregroundStyle(ThemeStyle.accent(GamePreferences.theme)).referenceCard()
                            }
                        }.buttonStyle(MenuMotionButtonStyle())
                        Text(spectrum ? "RECORDS / "+game.chartEngine.title.uppercased():"Records · "+game.chartEngine.title).font(.headline.weight(.heavy)).modifier(SpectrumConditionalItalic(enabled:spectrum))
                        if track.legacyBest>0 {Text("Legacy best: "+track.legacyBest.formatted()+" pts · before separate engine records").font(.caption).foregroundStyle(.secondary)}
                        VStack(spacing:0){
                            ForEach(Difficulty.allCases){mode in
                                HStack{
                                    Text(mode.rawValue)
                                    Spacer()
                                    Text("\(track.record(for:mode,engine:game.chartEngine).formatted()) pts").foregroundStyle(ThemeStyle.medal).monospacedDigit()
                                    Text("\(track.clears(for:mode,engine:game.chartEngine)) clears").foregroundStyle(.secondary).frame(width:76,alignment:.trailing)
                                }.font(.subheadline).padding(.vertical,10)
                                Divider()
                            }
                        }
                        let records=game.history.filter{$0.fingerprint==track.fingerprint}
                        if spectrum{
                            Text("LATEST SESSION").font(.headline.weight(.heavy)).italic()
                            SpectrumStatsStrip(values:[("SESSIONS",String(records.count)),("MISSES",String(records.reduce(0){$0+$1.totalMisses}))])
                            if let latest=records.first{ResultsDetail(record:latest).background(SpectrumStyle.surface)}
                            Button{pageMotion{historyOpen=true}}label:{SpectrumReadyLabel(title:"SESSION HISTORY",accent:statsAccent,animateOnAppear:false)}
                                .buttonStyle(MenuMotionButtonStyle())
                        }else{
                        Text("\(records.count) sessions · \(records.reduce(0){$0+$1.totalMisses}) misses").font(.headline)
                        if let latest=records.first{ResultsDetail(record:latest).referenceCard(16)}
                        if records.count>1{
                            Chart(Array(records.prefix(30)).reversed()){rec in LineMark(x:.value("Date",rec.date),y:.value("Accuracy",rec.accuracy)).foregroundStyle(ThemeStyle.current.accent);PointMark(x:.value("Date",rec.date),y:.value("Accuracy",rec.accuracy)).foregroundStyle(ThemeStyle.current.accent)}.chartYScale(domain:0...100).frame(height:170).padding(12).referenceCard()
                        }
                        ForEach(records.prefix(50)){rec in NavigationLink{ScrollView{ResultsDetail(record:rec)}.navigationTitle("Session results")}label:{HStack{Text(rec.date.formatted(date:.abbreviated,time:.shortened));Spacer();Text(rec.mode);Text(String(format:"%.1f%%",rec.accuracy)).foregroundStyle(ThemeStyle.complete)}}.font(.caption)}
                        }
                        if records.isEmpty{Text("Detailed results will appear after playing this song. Existing best scores are preserved.").font(.caption).foregroundStyle(.secondary)}
                    }.padding(20)
                }else{Text("Song removed").padding()}
                }.clipped()
            }.background((spectrum ? SpectrumStyle.base:ThemeStyle.current.screen).ignoresSafeArea()).navigationTitle("Song statistics").navigationBarTitleDisplayMode(.inline)
                .navigationBarHidden(spectrum).toolbar{ToolbarItem(placement:.confirmationAction){Button("Done"){close()}}}
        }
        .accessibilityHidden(historyOpen)
        .allowsHitTesting(!historyOpen)
        .overlay{
            if historyOpen {
                historyPage.accessibilityHidden(selectedSession != nil).allowsHitTesting(selectedSession == nil)
                    .overlay{
                        if let rec=selectedSession{sessionPage(rec).transition(reduced ? .identity:.spectrumPageSweep(accent:statsAccent))}
                    }
                    .transition(reduced ? .identity:.spectrumPageSweep(accent:statsAccent))
            }
        }
    }
    private var legacyEditorPresentation:some View{
        trackResultsContent
        .sheet(isPresented:Binding(get:{editing && !spectrum},set:{editing=$0})){
            NavigationStack{
                ScrollView {
                    VStack(alignment:.leading,spacing:16){
                        Text("Local song information").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal,10)
                        VStack(alignment:.leading,spacing:0){
                            TextField("Title",text:$name).font(.body).padding(.vertical,16)
                            Divider()
                            TextField("Artist",text:$artist).font(.body).padding(.vertical,16)
                            if let fields=splitFields{
                                Button{
                                    withAnimation(reduced ? nil:.easeOut(duration:0.22)){artist=fields.0;name=fields.1}
                                }label:{
                                    HStack{Image(systemName:"arrow.left.arrow.right");Text("Split artist & title").font(.subheadline.bold());Spacer();SpectrumIcon(symbol:"arrow.right",size:18)}
                                        .foregroundStyle(statsAccent).padding(10).frame(minHeight:44)
                                        .overlay{Rectangle().strokeBorder(statsAccent.opacity(0.7))}
                                }.buttonStyle(MenuMotionButtonStyle()).disabled(editorBusy)
                            }
                            Divider()
                            Text("Background lyrics").font(.subheadline.bold()).padding(.top,12)
                            TextEditor(text:$lyrics).font(.subheadline).scrollContentBackground(.hidden).frame(minHeight:100,maxHeight:180)
                            Text(TimedLyrics.hasWords(lyrics) ? "LRC timestamps found. Blank timed lines hide the lyrics during instrumental sections." : "No timestamps. Plain text is kept, but will not play in the background. Find timed lyrics or recognize audio locally.").font(.caption).foregroundStyle(.secondary).padding(.bottom,8)
                            if let candidate=alternateLyrics{
                                Text(candidate.description).font(.caption).foregroundStyle(.orange)
                                Button("Use alternate LRC · check timing"){
                                    lyrics=candidate.text;alternateLyrics=nil
                                    lookupStatus="Alternate timestamps loaded. Review before saving."
                                }.buttonStyle(RippleButtonStyle()).foregroundStyle(ThemeStyle.current.accent).padding(.vertical,10).disabled(editorBusy)
                            }
                            Picker("Lyrics source",selection:$lyricSource){
                                ForEach(TrackLookup.lyricSources,id:\.self){Text($0).tag($0)}
                            }.tint(ThemeStyle.current.accent).disabled(editorBusy)
                            Button{findLyrics()}label:{Label("Find lyrics online",systemImage:"magnifyingglass").frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,10)}
                                .buttonStyle(RippleButtonStyle()).foregroundStyle(ThemeStyle.current.accent).disabled(editorBusy)
                            Divider()
                            if let search=webSearch("lyrics / текст песни"){
                                Link(destination:search){Label("Search lyrics in browser",systemImage:"safari").frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,10)}
                                    .foregroundStyle(ThemeStyle.current.accent)
                            }
                            Divider()
                            Picker("Recognition language",selection:$speechLanguage){
                                Text("Device language").tag("Device")
                                Text("English").tag("en-US")
                                Text("Russian").tag("ru-RU")
                                Text("Spanish").tag("es-ES")
                                Text("French").tag("fr-FR")
                                Text("German").tag("de-DE")
                                Text("Japanese").tag("ja-JP")
                                Text("Korean").tag("ko-KR")
                            }.disabled(editorBusy)
                            Button{transcribe()}label:{Label(lyrics.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? "Recognize lyrics with Phonon · Beta":"Synchronize lyrics with Phonon · Beta",systemImage:"waveform.path").frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,10)}
                                .buttonStyle(RippleButtonStyle()).foregroundStyle(ThemeStyle.current.accent)
                                .disabled(editorBusy || game.audioURL(for:trackID)==nil)
                            Text("Phonon isolates vocals before on-device speech recognition when supported. Existing lyrics are preserved and aligned; an empty editor can generate a timestamped draft for review. Weak matches are rejected. No audio is uploaded.").font(.caption).foregroundStyle(.secondary).padding(.bottom,12)
                            Divider()
                            if let pendingCover=pendingCover,let image=UIImage(data:pendingCover){
                                Image(uiImage:image).resizable().scaledToFit().frame(maxHeight:160).frame(maxWidth:.infinity).padding(.vertical,12)
                                Divider()
                            }
                            Picker("Cover source",selection:$coverSource){
                                ForEach(TrackLookup.coverSources,id:\.self){Text($0).tag($0)}
                            }.tint(ThemeStyle.current.accent).disabled(editorBusy)
                            Button{findCover()}label:{Label("Find cover online",systemImage:"magnifyingglass").frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,12)}
                                .buttonStyle(RippleButtonStyle()).foregroundStyle(ThemeStyle.current.accent).disabled(editorBusy)
                            Divider()
                            if let search=webSearch("album cover"){
                                Link(destination:search){Label("Search cover in browser",systemImage:"safari").frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,10)}
                                    .foregroundStyle(ThemeStyle.current.accent)
                            }
                            Divider()
                            PhotosPicker(selection:$artwork,matching:.images){
                                Label("Choose cover from Photos",systemImage:"photo").frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,16)
                            }.buttonStyle(RippleButtonStyle()).foregroundStyle(ThemeStyle.accent(GamePreferences.theme)).disabled(editorBusy)
                            Divider()
                            Button("Restore embedded cover"){pendingCover=nil;removeCover=true;artwork=nil}
                                .buttonStyle(RippleButtonStyle()).foregroundStyle(ThemeStyle.accent(GamePreferences.theme)).padding(.vertical,16).disabled(editorBusy)
                            Divider()
                            if lookupBusy{HStack{ProgressView();Text(lookupStatus).font(.caption);Spacer();Button("Cancel"){metadataTask?.cancel()}}.padding(.vertical,10)}
                            else if !lookupStatus.isEmpty{Text(lookupStatus).font(.caption).foregroundStyle(.secondary).padding(.top,10)}
                            if readingCover{ProgressView().padding(.top,10)}
                            if !error.isEmpty{Text(error).foregroundStyle(.orange).font(.caption).padding(.top,10)}
                            Text("Online lookups send only song title, artist, album and duration to metadata services. Review the match before saving. Local edits do not change the original audio file.").font(.footnote).foregroundStyle(.secondary).padding(.vertical,15)
                        }.padding(.horizontal,17).referenceCard(16)
                    }.padding(17)
                }.background((spectrum ? SpectrumStyle.base:ThemeStyle.current.screen).ignoresSafeArea()).navigationTitle("Edit song").navigationBarTitleDisplayMode(.large).toolbar{
                    ToolbarItem(placement:.cancellationAction){Button("Cancel"){cancelLookup();editing=false}}
                    ToolbarItem(placement:.confirmationAction){Button("Save"){
                        error=game.updateSongInfo(trackID,title:name,artist:artist,cover:pendingCover,restoreCover:removeCover,lyrics:lyrics)
                        if error.isEmpty{editing=false}
                    }.disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || editorBusy)}
                }
            }.interactiveDismissDisabled(editorBusy).onDisappear{cancelLookup()}.onChange(of:artwork){item in
                guard let item=item else{return}
                readingCover=true;error=""
                Task{
                    do{
                        guard let data=try await item.loadTransferable(type:Data.self),let jpeg=CoverCache.jpeg(data) else{throw CocoaError(.fileReadCorruptFile)}
                        if artwork==item{pendingCover=jpeg;removeCover=false}
                    }catch{self.error="Cannot read image."}
                    readingCover=false
                }
            }
        }
    }
    var body:some View{
        legacyEditorPresentation
        .fullScreenCover(isPresented:Binding(get:{editing && spectrum},set:{editing=$0})){
            spectrumSongEditor.interactiveDismissDisabled(editorBusy).onDisappear{cancelLookup()}.onChange(of:artwork){item in
                guard let item=item else{return}
                readingCover=true;error=""
                Task{
                    do{
                        guard let data=try await item.loadTransferable(type:Data.self),let jpeg=CoverCache.jpeg(data) else{throw CocoaError(.fileReadCorruptFile)}
                        if artwork==item{pendingCover=jpeg;removeCover=false}
                    }catch{self.error="Cannot read image."}
                    readingCover=false
                }
            }
        }

    }
}


// Position-driven compositing: no per-row timer, layout offset or scroll state.
// iOS 17+ uses the native scroll transition; older systems retain static rows.
struct SpectrumLibraryScrollMotion:ViewModifier{
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ViewBuilder func body(content:Content)->some View{
        if #available(iOS 17.0,*),!reduced{
            content.scrollTransition(.interactive,axis:.vertical){view,phase in
                view.offset(x:phase.isIdentity ? 0:(phase == .topLeading ? 12:-18))
                    .opacity(phase.isIdentity ? 1:0.78)
            }
        }else{content}
    }
}
// Dedicated Spectrum track list. The legacy row remains unchanged for Legacy.
struct SpectrumSongRow:View {
    let track:SavedTrack
    let index:Int
    var stars=0
    var crowns=0
    let selected:Bool
    let busy:Bool
    let accent:Color
    let select:()->Void
    let favorite:()->Void
    let stats:()->Void
    let remove:()->Void
    let addPlaylist:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var offset:CGFloat=0
    @State private var hold:CGFloat=0
    @State private var touching=false
    @State private var waves:[PressWave]=[]
    var body:some View {
        ZStack{
            if offset != 0{
                (offset<0 ? ThemeStyle.miss.opacity(0.75):accent.opacity(0.25))
                HStack{
                    if offset>0{SpectrumIcon(symbol:"music.note.list",size:20).padding(.leading,24);Spacer()}
                    else{Spacer();SpectrumIcon(symbol:"trash",size:20).padding(.trailing,24)}
                }
            }
            HStack(spacing:4){
                HStack(spacing:10){
                    Text(String(format:"%02d",index)).font(.caption2.weight(.heavy)).italic()
                        .monospacedDigit().foregroundStyle(.secondary).frame(width:22,alignment:.leading)
                    SongArtwork(track:track,size:43,cornerRadius:0,compactScrolling:true)
                        .padding(3)
                        .overlay{if selected{SpectrumCoverBorder(accent:accent,radius:0,paused:offset != 0)}}
                        .modifier(SpectrumCoverPulse(trigger:selected ? track.id:nil))
                        .scaleEffect(touching && !reduced ? 0.96:1)
                        .animation(reduced ? nil:.easeOut(duration:0.11),value:touching)
                    VStack(alignment:.leading,spacing:4){
                        Text(track.displayTitle).font(.system(size:14,weight:.semibold)).lineLimit(1)
                            .foregroundStyle(selected ? accent:.white)
                        Text(track.artist+" · "+track.timeLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        HStack(spacing:5){
                            if let bpm=track.bpm{Text("\(Int(bpm.rounded())) BPM")}
                            Text("Best \(track.best)")
                            if stars>0 || crowns>0 {
                                HStack(spacing:2){
                                    ForEach(0..<6){i in MedalMark(crown:i>=3,earned:i<3 ? i<stars:i-3<crowns,size:10)}
                                }.accessibilityLabel("\(stars) stars, \(crowns) crowns")
                            }else if track.completions>0{SpectrumIcon(symbol:"checkmark.seal.fill",size:12).foregroundStyle(ThemeStyle.complete)}
                        }.font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }.frame(maxWidth:.infinity,alignment:.leading).layoutPriority(1)
                }.frame(maxWidth:.infinity,alignment:.leading).frame(height:68).contentShape(Rectangle())
                .overlay{
                    SongRowGestures(tap:{if !busy{select()}},pressing:{active,point in
                        touching=active && !busy
                        if active && !busy{
                            let wave=PressWave(point:point,time:Date())
                            waves.append(wave)
                            if waves.count>4{waves.removeFirst()}
                            DispatchQueue.main.asyncAfter(deadline:.now()+0.48){waves.removeAll{$0.id==wave.id}}
                        }
                    },holding:{active in
                        if active && !busy{
                            if GamePreferences.vibration>0{UIImpactFeedbackGenerator(style:.light).impactOccurred(intensity:CGFloat(min(1,GamePreferences.vibration)*0.65))}
                            hold=0
                            withAnimation(reduced ? nil:.linear(duration:2.55)){hold=1}
                        }else{withAnimation(reduced ? nil:.easeOut(duration:0.10)){hold=0}}
                    },held:{if !busy{
                        if GamePreferences.vibration>0{UIImpactFeedbackGenerator(style:.medium).impactOccurred(intensity:CGFloat(min(1,GamePreferences.vibration)))}
                        stats()
                    }},drag:{if !busy{offset=$0}},swiped:{left in if !busy{if left{remove()}else{addPlaylist()}}},nativeTap:true)
                    .frame(height:68).clipped().contentShape(Rectangle())
                }
                Button{
                    if GamePreferences.vibration>0{UIImpactFeedbackGenerator(style:.light).impactOccurred(intensity:CGFloat(min(1,GamePreferences.vibration)*0.45))}
                    withAnimation(reduced ? nil:.spring(response:0.23,dampingFraction:0.61)){favorite()}
                }label:{
                    SpectrumIcon(symbol:track.favorite==true ? "heart.fill":"heart",size:20)
                        .foregroundStyle(track.favorite==true ? accent:Color.secondary)
                        .frame(width:44,height:44).contentShape(Rectangle())
                        .id(track.favorite==true)
                        .transition(.scale(scale:0.75).combined(with:.opacity))
                }.buttonStyle(.plain)
                 .accessibilityLabel(track.favorite==true ? "Remove from favorites":"Add to favorites")
            }.padding(.horizontal,4).frame(minHeight:68)
             .background(SpectrumStyle.base)
             .overlay{
                 RippleLayer(waves:waves,color:accent,reduced:reduced).opacity(0.25).clipped().allowsHitTesting(false).accessibilityHidden(true)
             }
             .overlay(alignment:.bottomLeading){
                 GeometryReader{geo in
                     Rectangle().fill(accent).frame(width:geo.size.width*hold,height:2)
                 }.frame(height:2).allowsHitTesting(false).accessibilityHidden(true)
             }
             .offset(x:offset).animation(reduced ? nil:.spring(response:0.22,dampingFraction:0.85),value:offset==0)
        }.clipped()
         .overlay(alignment:.bottom){Rectangle().fill(.white.opacity(0.08)).frame(height:1).allowsHitTesting(false)}
         .contentShape(Rectangle()).accessibilityElement(children:.contain).accessibilityAddTraits(selected ? [.isButton,.isSelected]:.isButton)
         .accessibilityAction{if !busy{select()}}
         .accessibilityAction(named:Text("Song statistics")){stats()}
         .accessibilityAction(named:Text("Delete song")){if !busy{remove()}}
         .accessibilityAction(named:Text("Add to playlist")){if !busy{addPlaylist()}}
         .accessibilityAction(named:Text(track.favorite==true ? "Remove from favorites":"Add to favorites")){favorite()}
         .onChange(of:busy){if $0{offset=0;hold=0;touching=false;waves=[]}}
         .onDisappear{offset=0;hold=0;touching=false;waves=[]}
    }
}
