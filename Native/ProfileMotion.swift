import SwiftUI
import UIKit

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
struct ProfileAvatarRing:View,Animatable{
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
struct ProfileGlyphReveal:View,Animatable{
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
struct ProfileJoinedDate:View,Animatable{
    let date:Date
    var progress:Double
    var animatableData:Double{get{progress}set{progress=newValue}}
    var body:some View{
        let value=date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: L10n.locale))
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
