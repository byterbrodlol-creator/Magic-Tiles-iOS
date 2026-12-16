import SwiftUI
import UIKit
import QuartzCore
import AVFoundation
import UniformTypeIdentifiers
import Combine
import CryptoKit

struct TileBoard: View {
    let notes: [Note]
    let removed: Set<Int>
    let successful: Set<Int>
    let clock: Double
    let duration: Double
    let holds: [Int:ActiveHold]
    let releasedHolds: [Int:ReleasedHold]
    let failedNote: Int?
    let effects: [HitEffect]
    let scale: CGFloat

    var body: some View {
        Canvas { context,size in
            let h = size.height
            let px = 1/max(1,scale)
            func edge(_ lane:Int)->CGFloat {
                (size.width*CGFloat(lane)/4*max(1,scale)).rounded()/max(1,scale)
            }
            func rect(_ note:Note)->CGRect {
                let top = h*CGFloat(TileRules.top(note,at:clock))
                let bottom = h*CGFloat(TileRules.bottom(note,at:clock))
                return CGRect(x:edge(note.lane),y:top,width:edge(note.lane+1)-edge(note.lane),height:bottom-top)
            }
            // A visual timing guide only. Keep it below the tiles and visible
            // on light themes too; it never changes the touch or score rules.
            let line = (h*0.62/px).rounded()*px
            let band = CGRect(x:0,y:line-32,width:size.width,height:64)
            let lightBackground = ThemeStyle.darkLyrics(GamePreferences.theme)
            let ink: Color = lightBackground ? .black : .white
            context.fill(Path(band),with:.linearGradient(
                Gradient(colors:[.clear,ink.opacity(0.04),ink.opacity(lightBackground ? 0.13 : 0.48),ink.opacity(0.04),.clear]),
                startPoint:CGPoint(x:0,y:band.minY),endPoint:CGPoint(x:0,y:band.maxY)))
            // Two contrasting strokes remain legible on changing/custom palettes.
            context.fill(Path(CGRect(x:0,y:line-px,width:size.width,height:px*2)),
                         with:.color((lightBackground ? Color.white : Color.black).opacity(0.25)))
            context.fill(Path(CGRect(x:0,y:line,width:size.width,height:px)),
                         with:.color(ink.opacity(lightBackground ? 0.48 : 0.72)))
            for note in TileRules.visible(notes, at: clock) {
                let r = rect(note)
                if r.maxY < 0 || r.minY > h { continue }
                if failedNote == note.id {
                    context.fill(Path(r),with:.color(Color(red:0.93,green:0.10,blue:0.29)))
                    continue
                }
                let done = successful.contains(note.id)
                let release = releasedHolds[note.id]
                let fade = release?.fade(at:clock) ?? 0
                if note.isSlide {
                    RhythmPolish.slide(context:context,rect:r,note:note,
                                       done:done,hold:holds[note.id],screenHeight:h)
                    if let release = release, fade > 0 {
                        var old = context
                        old.opacity = fade
                        var snapshot = release.hold
                        snapshot.fillFraction=release.fraction
                        old.drawLayer { layer in
                            RhythmPolish.slide(context:layer,rect:r,note:note,done:false,hold:snapshot,screenHeight:h)
                        }
                    }
                    continue
                }
                RhythmPolish.tile(context:context,rect:r,done:done,long:note.hold > 0)

                if note.hold > 0 {
                    let center = r.midX
                    let bottom = r.maxY - min(22,r.height*0.14)
                    let top = r.minY + 12
                    let track = CGRect(x:center-2,y:top,width:4,height:max(1,bottom-top))
                    let idle = done ? Color.white.opacity(0.30) : Color.white.opacity(0.88)
                    context.fill(Path(roundedRect:track,cornerRadius:2),with:.color(idle))
                    let ring = CGRect(x:center-15,y:bottom-15,width:30,height:30)
                    context.stroke(Path(ellipseIn:ring),with:.color(idle),lineWidth:2)
                    if let hold = holds[note.id] {
                        RhythmPolish.hold(context:context,rect:r,fingerY:r.maxY-r.height*CGFloat(hold.fillFraction),clock:clock)
                    }
                    if let release = release, fade > 0 {
                        let y = r.maxY-r.height*CGFloat(release.fraction)
                        var old = context
                        old.opacity = fade
                        old.drawLayer { layer in
                            RhythmPolish.tile(context:layer,rect:r,done:false,long:true)
                            RhythmPolish.hold(context:layer,rect:r,fingerY:y,clock:release.time)
                        }
                        RhythmPolish.releaseSpark(context:context,rect:r,y:y,fade:fade)
                    }
                }
            }
            for fx in effects where fx.label != "MISS" {
                let age = (clock-fx.time)/max(0.01,fx.rate)
                if age >= 0 && age < 0.50 {
                    let t = age/0.50
                    let fade = pow(1-t,2)
                    let x = fx.x.map { CGFloat($0)*size.width } ?? (edge(fx.lane)+edge(fx.lane+1))/2
                    let y = h*CGFloat(fx.y)
                    let tint=ThemeStyle.hitColor(fx.label)
                    let flash = CGRect(x:edge(fx.lane),y:y-h*0.16,width:edge(fx.lane+1)-edge(fx.lane),height:h*0.32)
                    if GamePreferences.flashes {context.fill(Path(flash),with:.linearGradient(Gradient(colors:[.clear,tint.opacity(fade*0.25),.white.opacity(fade*0.42),tint.opacity(fade*0.25),.clear]),startPoint:CGPoint(x:x,y:flash.minY),endPoint:CGPoint(x:x,y:flash.maxY)))}
                    if GamePreferences.particles>0 {RhythmPolish.burst(context:context,center:CGPoint(x:x,y:y),progress:t,tint:tint,fade:fade)
                    RhythmPolish.glass(context:context,center:CGPoint(x:x,y:y),age:age,quality:fx.label)}

                }
            }
            for fx in effects where fx.label=="MISS" || (fx.points>0 && fx.floatingNote != nil && GamePreferences.floatingPoints) {
                let age = (clock-fx.time)/max(0.01,fx.rate)
                if age >= 0 && age < 0.80 {
                    let x:CGFloat,y:CGFloat
                    if let note=fx.floatingNote,fx.label != "MISS"{
                        let top=TileRules.top(note,at:clock)
                        x=CGFloat(TileRules.xCenter(note,at:clock,y:top))*size.width
                        y=h*CGFloat(top)-CGFloat(16+age*22)
                    }else{
                        x=fx.x.map{CGFloat($0)*size.width} ?? (edge(fx.lane)+edge(fx.lane+1))/2
                        y=max(24,h*CGFloat(fx.y)-CGFloat(32+age*90))
                    }
                    var layer = context
                    layer.opacity = min(1,(0.8-age)*4)
                    let miss=fx.label=="MISS"
                    let value=miss ? "MISS":"+\(fx.points)"
                    if miss{
                        var glow=layer;glow.addFilter(.blur(radius:4))
                        glow.draw(Text(L10n.text(value)).font(.system(size:22,weight:.heavy)).foregroundColor(ThemeStyle.miss),at:CGPoint(x:x,y:y))
                    }
                    layer.draw(Text(L10n.text(value)).font(L10n.font("AvenirNext-Heavy", size: miss ? 22:26)).foregroundColor(miss ? ThemeStyle.miss:.white),at:CGPoint(x:x,y:y))
                }
            }
            for lane in 1..<4 {
                context.fill(Path(CGRect(x:edge(lane)-px/2,y:0,width:px,height:h)),with:.color(.white.opacity(0.55)))
            }
        }
    }
}
