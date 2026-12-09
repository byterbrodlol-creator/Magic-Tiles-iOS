import SwiftUI
import UIKit
import QuartzCore
import AVFoundation
import UniformTypeIdentifiers
import Combine
import CryptoKit

struct TileBackdrop: View {
    let clock: Double
    let progress: Double
    let combo: Int
    let effect: HitEffect?
    let beatPulse:Double
    let particleSeed:Int
    var motionFrame:MotionDesignFrame?=nil
    var reactiveColorFrame:BeatReactiveColorFrame?=nil
    var previewPreset:String?=nil
    var previewTheme:String?=nil
    var profileDensity:Double?=nil
    var profileTint:Color?=nil
    var profileSize:Double?=nil
    @Environment(\.accessibilityReduceMotion) private var reduced

    private static let palettes: [[SIMD3<Double>]] = [
        [SIMD3(0.35,0.78,0.98), SIMD3(0.46,0.91,1.0), SIMD3(0.25,0.40,0.86)],
        [SIMD3(0.30,0.80,0.30), SIMD3(0.40,0.97,0.58), SIMD3(0.12,0.68,0.51)],
        [SIMD3(0.57,0.43,0.73), SIMD3(0.99,0.44,0.86), SIMD3(0.60,0.40,0.80)],
        [SIMD3(0.98,0.48,0.35), SIMD3(1.0,0.78,0.45), SIMD3(0.77,0.34,0.70)],
        [SIMD3(0.32,0.38,0.85), SIMD3(0.63,0.62,1.0), SIMD3(0.36,0.27,0.70)]
    ]
    // The lyrics and backdrop share exactly the same Classic palette
    // interpolation and the same game clock. Scale changes value only.
    static func backgroundPalette(clock:Double,theme:String,scale:Double=1)->[Color]{
        guard theme=="Classic" else{return ThemeStyle.background(theme)}
        let phase=max(0,clock.isFinite ? clock:0)/12
        let index=Int(phase)%Self.palettes.count
        let next=(index+1)%Self.palettes.count
        let f=min(1,max(0,((phase-floor(phase))-0.66)/0.34))
        let blend=f*f*(3-2*f)
        return zip(Self.palettes[index],Self.palettes[next]).map{pair in
            let v=(pair.0*(1-blend)+pair.1*blend)*scale
            return Color(red:v.x,green:v.y,blue:v.z)
        }
    }
    // Keep the theme's original light/dark character while borrowing its own accents.
    static func reactivePalette(theme:String,index:Int)->[Color] {
        let index=max(0,index)
        if theme=="Classic" {
            return palettes[index%palettes.count].map{Color(red:$0.x,green:$0.y,blue:$0.z)}
        }
        let palette=ThemeStyle.palette(theme)
        let slot=index%3
        guard slot != 0 else{return palette.background}
        let accent=slot==1 ? palette.accentDeep:palette.accent
        let amount=theme=="Neon" ? (slot==1 ? 0.72:0.48):0.70
        return palette.background.map{mixColor($0,accent,amount:amount)}
    }
    private static func mixColor(_ first:Color,_ second:Color,amount:Double)->Color {
        var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0
        var rr:CGFloat=0,gg:CGFloat=0,bb:CGFloat=0,aa:CGFloat=0
        guard UIColor(first).getRed(&r,green:&g,blue:&b,alpha:&a),
              UIColor(second).getRed(&rr,green:&gg,blue:&bb,alpha:&aa) else{return first}
        let t=CGFloat(min(1,max(0,amount)))
        return Color(red:Double(r+(rr-r)*t),green:Double(g+(gg-g)*t),blue:Double(b+(bb-b)*t))
    }
    static func reactiveDisplayPalette(theme:String,frame:BeatReactiveColorFrame)->[Color] {
        let from=reactivePalette(theme:theme,index:frame.previous)
        let to=reactivePalette(theme:theme,index:frame.current)
        let p=MotionDesignTimeline.ease(frame.progress)
        return zip(from,to).map{mixColor($0.0,$0.1,amount:p)}
    }
    private static func motionRGB(_ color:Color)->SIMD3<Double>? {
        var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0
        guard UIColor(color).getRed(&r,green:&g,blue:&b,alpha:&a) else{return nil}
        return SIMD3(Double(r),Double(g),Double(b))
    }
    // Motion Mix reads the very same palette and clock as the backdrop.
    // Beat-reactive color overrides Classic's free-running color cycle.
    static func motionInkPalette(theme:String,clock:Double,reactiveFrame:BeatReactiveColorFrame?)->[Color] {
        let fallback:[Color]=theme=="Minimal" ? [.black,.gray,.black]:[
            ThemeStyle.accent(theme),backgroundPalette(clock:clock,theme:theme).last ?? .purple,.white
        ]
        guard theme=="Classic" || reactiveFrame != nil else{return fallback}
        let background=reactiveFrame.map{reactiveDisplayPalette(theme:theme,frame:$0)}
            ?? backgroundPalette(clock:clock,theme:theme)
        let rgb=background.compactMap{motionRGB($0)}
        let resting=backgroundPalette(clock:0,theme:theme).compactMap{motionRGB($0)}
        guard !rgb.isEmpty,!resting.isEmpty else{return fallback}
        let lightness=resting.reduce(0.0){$0+MotionDesignInk.luminance($1)}/Double(resting.count)
        let darkInk=theme=="Classic" || theme=="Minimal" || lightness>=0.5
        let colors=MotionDesignInk.palette(background:rgb,darkInk:darkInk)
        return colors.map{Color(red:$0.x,green:$0.y,blue:$0.z)}
    }
    private func drawReactiveBackground(_ ctx:GraphicsContext,size:CGSize,theme:String,frame:BeatReactiveColorFrame) {
        let full=Path(CGRect(origin:.zero,size:size))
        let end=CGPoint(x:size.width,y:size.height)
        let to=Self.reactivePalette(theme:theme,index:frame.current)
        if reduced || frame.progress>=1 || frame.previous==frame.current {
            ctx.fill(full,with:.linearGradient(Gradient(colors:to),startPoint:.zero,endPoint:end))
            return
        }
        let from=Self.reactivePalette(theme:theme,index:frame.previous)
        ctx.fill(full,with:.linearGradient(Gradient(colors:from),startPoint:.zero,endPoint:end))
        guard size.width>0,size.height>0,frame.progress>0 else{return}
        let cell=size.width/CGFloat(BeatReactiveColorTimeline.columns)
        let nx=Int(ceil(size.width/cell/2))+1,ny=Int(ceil(size.height/cell/2))+1
        let maxD=BeatReactiveColorTimeline.distance(x:nx,y:ny)
        var mask=Path(),shadow=Path()
        for y in -ny...ny {
            for x in -nx...nx {
                let scale=BeatReactiveColorTimeline.squareScale(progress:frame.progress,x:x,y:y,maxDistance:maxD)
                guard scale>0.0001 else{continue}
                let side=cell*CGFloat(scale)+0.04
                let cx=size.width/2+CGFloat(x)*cell,cy=size.height/2+CGFloat(y)*cell
                let rect=CGRect(x:cx-side/2,y:cy-side/2,width:side,height:side)
                mask.addRect(rect)
                // Subtle dark offset under moving squares, gone as they settle.
                let offset=cell*0.10*CGFloat(min(1,max(0,(1.02-scale)/0.28)))
                if offset>0.01 {shadow.addRect(rect.offsetBy(dx:-offset,dy:offset))}
            }
        }
        // One gradient and one nonzero-winding mask; no view per square.
        ctx.fill(shadow,with:.color(.black.opacity(0.30)))
        var layer=ctx
        layer.clip(to:mask)
        layer.fill(full,with:.linearGradient(Gradient(colors:to),startPoint:.zero,endPoint:end))
    }
    private func color(_ v: SIMD3<Double>) -> Color { Color(red:v.x,green:v.y,blue:v.z) }
    private func unit(_ x: Double) -> Double { x-floor(x) }
    private func seed(_ i: Int, _ salt: Int) -> Double {
        unit(sin(Double(i*137+salt*271+19+particleSeed)*12.9898)*43758.5453)
    }
    private func legacySeed(_ i:Int,_ salt:Int)->Double {
        unit(sin(Double(i*137+salt*271+19)*12.9898)*43758.5453)
    }
    private func polygon(_ center: CGPoint, _ radius: CGFloat, _ sides: Int, _ angle: Double) -> Path {
        var p = Path()
        for k in 0..<sides {
            let a = angle+Double(k)*2*Double.pi/Double(sides)
            let q = CGPoint(x:center.x+radius*CGFloat(cos(a)),y:center.y+radius*CGFloat(sin(a)))
            if k == 0 { p.move(to:q) } else { p.addLine(to:q) }
        }
        p.closeSubpath(); return p
    }
    private func sparkle(_ center: CGPoint, _ radius: CGFloat) -> Path {
        var p = Path()
        for k in 0..<8 {
            let a = Double(k)*Double.pi/4
            let r = k%2 == 0 ? radius : radius*0.18
            let q = CGPoint(x:center.x+r*CGFloat(cos(a)),y:center.y+r*CGFloat(sin(a)))
            if k == 0 { p.move(to:q) } else { p.addLine(to:q) }
        }
        p.closeSubpath(); return p
    }
    private func drawClassicParticles(_ ctx:GraphicsContext,size:CGSize,time t:Double,theme:String,density:Double){
        let w=size.width,h=size.height
        if theme=="Minimal"{
                for i in 0..<Int(36*density){
                    let life=unit(legacySeed(i,23)+t*(0.024+legacySeed(i,24)*0.035))
                    let x=w*CGFloat(legacySeed(i,25))+CGFloat(sin(t*0.35+Double(i)))*w*0.05
                    let y=h*CGFloat(1.12-life*1.24)
                    let r=CGFloat(0.6+legacySeed(i,26)*2)
                    ctx.fill(Path(ellipseIn:CGRect(x:x,y:y,width:r*2,height:r*2)),with:.color(.black.opacity(0.19*sin(life*Double.pi))))
                }

            return
        }
            // Confetti has distinct downward speeds, lifetimes and rotation.
            for i in 0..<Int(18*density) {
                let speed = 0.075+legacySeed(i,7)*0.12
                let life = unit(legacySeed(i,8)+t*speed)
                let x = w*CGFloat(legacySeed(i,9))+CGFloat(sin(t*(0.6+legacySeed(i,10))+Double(i)*2.1))*w*0.042
                let y = h*CGFloat(life*1.18-0.09)
                let radius=w*CGFloat(0.007+legacySeed(i,11)*0.019)*CGFloat(profileSize ?? (1+(reduced ? 0:beatPulse*0.035)))
                let spin = legacySeed(i,12)*6.28+t*(0.55+legacySeed(i,13)*1.1)*(i%2==0 ? 1 : -1)
                let fade = min(1,life*12,(1-life)*12)
                let shimmer = 0.6+0.4*sin(t*3.1+Double(i)*1.7)
                let alpha = (0.12+legacySeed(i,14)*0.24)*fade*shimmer
                let p = polygon(CGPoint(x:x,y:y),radius,i%5==0 ? 3:4,spin)
                let tint = profileTint ?? (i%4==0 ? ThemeStyle.accent(theme) : .white)
                ctx.fill(p,with:.color(tint.opacity(alpha)))
            }
            // A second independent layer of tiny moving glints and soft halos.
            for i in 0..<Int(26*density) {
                let rate = 0.28+legacySeed(i,15)*0.62
                let cycle = unit(t*rate+legacySeed(i,16))
                let pulse = pow(max(0,sin(cycle*Double.pi)),7)
                let x = w*CGFloat(unit(legacySeed(i,17)+t*0.005))
                let y = h*CGFloat(unit(legacySeed(i,18)+t*(0.012+legacySeed(i,19)*0.023)))
                let r = CGFloat(1+legacySeed(i,20)*2.5)*CGFloat(profileSize ?? 1)
                let center = CGPoint(x:x,y:y)
                let opacity = pulse*(0.28+legacySeed(i,21)*0.64)
                let glint=profileTint ?? .white
                if i%4==0 {
                    let halo = r*4
                    ctx.fill(Path(ellipseIn:CGRect(x:x-halo,y:y-halo,width:2*halo,height:2*halo)),with:.radialGradient(Gradient(colors:[glint.opacity(opacity*0.7),glint.opacity(opacity*0.16),.clear]),center:center,startRadius:0,endRadius:halo))
                    ctx.fill(sparkle(center,r*2),with:.color(glint.opacity(opacity)))
                } else {
                    ctx.fill(Path(ellipseIn:CGRect(x:x-r,y:y-r,width:r*2,height:r*2)),with:.color(glint.opacity(opacity)))
                }
            }

    }
    func drawParticles(_ ctx:GraphicsContext,size:CGSize,time:Double,theme:String){
        let w=size.width,h=size.height
        let density=profileDensity ?? (previewPreset==nil ? min(1,max(0,GamePreferences.particles)):1)
        let requested=MotionDesignTimeline.canonicalPreset(previewPreset ?? GamePreferences.particlePreset)
        guard requested != "Off" else{return}
        if MotionDesignTimeline.presets.contains(requested) {
            guard density>0,!reduced else{return}
            let frame=motionFrame ?? (previewPreset != nil && profileDensity == nil ? MotionDesignTimeline.preview.frame(at:time):nil)
            if let frame=frame {
                let colors=Self.motionInkPalette(theme:theme,clock:clock,reactiveFrame:reactiveColorFrame)
                MusicMotionRenderer.draw(ctx,size:size,frame:frame,density:density,colors:colors)
            }
            return
        }
        let preset=BackdropVariation.preset(requested,seed:particleSeed)
        if preset=="Classic"{
            drawClassicParticles(ctx,size:size,time:time,theme:theme,density:density)
            return
        }
        let count=Int((preset=="Dust" ? 52.0:preset=="Confetti" ? 25.0:38.0)*density)
        let ink:Color=theme=="Minimal" ? .black:.white
        let accent=ThemeStyle.accent(theme)
        for i in 0..<count{
            let kind=BackdropVariation.shape(preset,index:i,seed:particleSeed)
            let speed=0.018+seed(i,70)*0.055
            let life=unit(seed(i,71)+time*speed)
            let drift=sin(time*(0.15+seed(i,72)*0.45)+Double(i)*1.6)
            let x=w*CGFloat(seed(i,73))+CGFloat(drift)*w*0.035
            let margin=w*0.06
            let down=i%3==0
            let y=down ? -margin+(h+2*margin)*CGFloat(life):h+margin-(h+2*margin)*CGFloat(life)
            let center=CGPoint(x:x,y:y)
            let r=CGFloat(1.0+seed(i,74)*(kind==0 ? 2.4:5.2))*CGFloat(profileSize ?? (1+(reduced ? 0:beatPulse*0.10)))
            let fade=min(1,life*8,(1-life)*8)
            let pulse=0.68+0.32*sin(time*(0.9+seed(i,75)*2)+Double(i)*1.8)
            let alpha=(0.12+seed(i,76)*0.25)*fade*pulse
            let tint=profileTint ?? (theme=="Minimal" ? ink:(i%4==0 ? accent:ink))
            let spin=seed(i,77)*2*Double.pi+time*(0.18+seed(i,78)*0.7)*(i%2==0 ? 1:-1)
            switch kind{
            case 0:
                ctx.fill(Path(ellipseIn:CGRect(x:x-r,y:y-r,width:r*2,height:r*2)),with:.color(tint.opacity(alpha*0.78)))
            case 1:
                let halo=r*2.7
                ctx.fill(Path(ellipseIn:CGRect(x:x-halo,y:y-halo,width:2*halo,height:2*halo)),with:.radialGradient(Gradient(colors:[tint.opacity(alpha*0.55),.clear]),center:center,startRadius:0,endRadius:halo))
                ctx.fill(sparkle(center,r*1.65),with:.color(tint.opacity(alpha)))
            case 2,3,4:
                let sides=kind==2 ? 3:kind==3 ? 4:6
                ctx.fill(polygon(center,r,sides,spin),with:.color(tint.opacity(alpha)))
            default:
                ctx.stroke(Path(ellipseIn:CGRect(x:x-r,y:y-r,width:r*2,height:r*2)),with:.color(tint.opacity(alpha)),lineWidth:1)
            }
        }
    }
    var body: some View {
        Canvas(opaque:true,colorMode:.nonLinear) { ctx,size in
            let w = size.width, h = size.height
            let t = max(0,clock)
            let theme=previewTheme ?? GamePreferences.theme
            let palette=Self.backgroundPalette(clock:t,theme:theme)
            let full = Path(CGRect(origin:.zero,size:size))
            if let frame=reactiveColorFrame {
                drawReactiveBackground(ctx,size:size,theme:theme,frame:frame)
            }else{
                ctx.fill(full,with:.linearGradient(Gradient(colors:palette),startPoint:.zero,endPoint:CGPoint(x:w,y:h)))
            }
            ctx.fill(full,with:.radialGradient(Gradient(colors:[.white.opacity(theme=="Minimal" ? 0.06:0.32),.white.opacity(theme=="Minimal" ? 0.02:0.06),.clear]),center:CGPoint(x:w*0.52,y:h*0.43),startRadius:0,endRadius:h*0.54))
            // New motion presets use only music-driven geometry: no ambient
            // free-running legacy silhouettes or parallax layered underneath.
            if MotionDesignTimeline.presets.contains(MotionDesignTimeline.canonicalPreset(previewPreset ?? GamePreferences.particlePreset)) {
                drawParticles(ctx,size:size,time:t,theme:theme)
            } else {
            if theme=="Minimal" {
                for i in 0..<Int(7*GamePreferences.particles){
                    let life=unit(seed(i,21)+t*0.026)
                    let center=CGPoint(x:w*CGFloat(seed(i,20))+CGFloat(sin(t*0.14+Double(i)))*w*0.12,y:h*CGFloat(1.1-life*1.25))
                    let radius=w*CGFloat(0.20+seed(i,22)*0.25)
                    let r=CGRect(x:center.x-radius,y:center.y-radius,width:2*radius,height:2*radius)
                    ctx.fill(Path(ellipseIn:r),with:.radialGradient(Gradient(colors:[.gray.opacity(0.16*sin(life*Double.pi)),.clear]),center:center,startRadius:0,endRadius:radius))
                }
                drawParticles(ctx,size:size,time:reduced ? 0:t,theme:theme)
                return
            }
            // Oversized glass-like facets, with very slow parallax.
            for i in 0..<5 {
                let offset = CGFloat(i)*w*0.54-w*1.1+CGFloat(sin(t*0.085))*w*0.15
                var p = Path()
                p.move(to:CGPoint(x:offset,y:0))
                p.addLine(to:CGPoint(x:offset+w*0.28,y:0))
                p.addLine(to:CGPoint(x:offset+w*1.48,y:h))
                p.addLine(to:CGPoint(x:offset+w*1.20,y:h))
                p.closeSubpath()
                ctx.fill(p,with:.color(i%2==0 ? .white.opacity(0.11) : .black.opacity(0.07)))
            }
            for i in 0..<5 {
                let x = w*CGFloat(seed(i,2))
                let radius=w*CGFloat(0.13+seed(i,5)*0.22)*CGFloat(1+(reduced ? 0:beatPulse*0.055))
                let travelMargin=w*CGFloat(0.13+seed(i,5)*0.22)*1.06+4
                let life=unit(seed(i,3)+t*(0.012+seed(i,4)*0.012))
                let y=h+travelMargin-CGFloat(life)*(h+2*travelMargin)
                let sides=[4,4,6,4,5][i]
                let p = polygon(CGPoint(x:x,y:y),radius,sides,Double.pi/4+t*0.035+Double(i))
                ctx.fill(p,with:.color(.white.opacity(0.027)))
                ctx.stroke(p,with:.color(.white.opacity(0.09)),lineWidth:3)
            }
            // Faint musical silhouettes, separate from the gameplay tiles.
            for i in 0..<3 {
                let x = w*CGFloat(0.15+seed(i,24)*0.70)
                let margin=w*0.15
                let y = -margin+CGFloat(unit(seed(i,25)+t*0.012))*(h+2*margin)
                let symbol = Text(["◇","♪","☆"][i]).font(.system(size:w*0.13,weight:.light)).foregroundColor(.white.opacity(0.085))
                ctx.draw(symbol,at:CGPoint(x:x,y:y))
            }
            if theme=="Profile Adaptive",previewPreset==nil,let appearance=ThemeStyle.profileGameAppearance {
                if appearance.preset != "Off" && appearance.density>0 && appearance.opacity>0 {
                    var layer=ctx;layer.opacity=appearance.opacity
                    let backdrop=TileBackdrop(clock:t,progress:progress,combo:combo,effect:nil,beatPulse:0,particleSeed:particleSeed,
                        previewPreset:appearance.preset,previewTheme:theme,profileDensity:appearance.density,
                        profileTint:ProfileAppearance.color(appearance.particleColor) ?? ThemeStyle.accent(theme),
                        profileSize:0.55+appearance.size*0.9)
                    backdrop.drawParticles(layer,size:size,time:reduced ? 0:t*appearance.speed*2,theme:theme)
                }
            }else{drawParticles(ctx,size:size,time:reduced ? 0:t,theme:theme)}
            }
            // Short, local colored bloom following a successful touch.
            if GamePreferences.flashes, let fx = effect {
                let age = clock-fx.time
                if age >= 0 && age < 0.55 {
                    let fade = pow(1-age/0.55,2)
                    let center = CGPoint(x:w*(CGFloat(fx.lane)+0.5)/4,y:h*CGFloat(fx.y))
                    let r = w*CGFloat(0.12+age*0.56)
                    let tint=ThemeStyle.hitColor(fx.label)
                    ctx.fill(Path(ellipseIn:CGRect(x:center.x-r,y:center.y-r,width:r*2,height:r*2)),with:.radialGradient(Gradient(colors:[.white.opacity(fade*0.35),tint.opacity(fade*0.17),.clear]),center:center,startRadius:0,endRadius:r))
                }
            }
        }.allowsHitTesting(false)
    }
}
