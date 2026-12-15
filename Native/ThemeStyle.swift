import SwiftUI
import UIKit
import ImageIO

// Store every palette stop, including opacity, so the theme is independent
// of the selected song and its artwork.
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
    static func coverPalette(data: Data) -> Palette {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return fallbackAdaptive }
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
