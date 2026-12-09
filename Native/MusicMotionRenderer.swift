import SwiftUI
import UIKit
import QuartzCore
import AVFoundation
import UniformTypeIdentifiers
import Combine
import CryptoKit

// Native Canvas port of the seven motion studies. Stable layer identities
// allow actual geometry interpolation (not cross-faded particle systems).
enum MusicMotionRenderer {
    private struct Shape {
        var x:Double; var y:Double; var w:Double; var h:Double
        var diamond:Double=0; var fill:Double=0.7; var stroke:Double=0.8
        var ink:Double=0; var alpha:Double=1; var depth:Double=0
        var tilt:Double=0; var face:Double=0; var card:Int = -1
    }
    private static let pi=Double.pi
    private static func mix(_ a:Double,_ b:Double,_ p:Double)->Double {a+(b-a)*p}
    private static func unit(_ x:Double)->Double {min(1,max(0,x))}
    private static func ease(_ x:Double)->Double {MotionDesignTimeline.ease(x)}
    private static func blend(_ a:Shape,_ b:Shape,_ t:Double)->Shape {
        Shape(x:mix(a.x,b.x,t),y:mix(a.y,b.y,t),w:mix(a.w,b.w,t),h:mix(a.h,b.h,t),
              diamond:mix(a.diamond,b.diamond,t),fill:mix(a.fill,b.fill,t),stroke:mix(a.stroke,b.stroke,t),
              ink:mix(a.ink,b.ink,t),alpha:mix(a.alpha,b.alpha,t),depth:mix(a.depth,b.depth,t),
              tilt:mix(a.tilt,b.tilt,t),face:mix(a.face,b.face,t))
    }
    private static func edge() -> [Shape] {
        var result:[Shape]=[]
        for s in [-1.0,1.0] {
            for r in 0..<5 {
                for j in 0..<4 {
                    let x = -135.0+Double(j)*90
                    let y = s*(390-(Double(r)+0.5)*31.2)
                    result.append(Shape(x:x,y:y,w:90.15,h:31.35,
                        fill:[0.64,0.35,0.08,0.04,0.48][r],
                        stroke:r==2 || r==3 ? 0.65:0.18,
                        ink:r==1 ? 1:Double(j%3),alpha:0.8))
                }
            }
        }
        return result
    }
    private static func layout(_ mode:Int)->[Shape] {
        var a:[Shape]=[]
        func add(_ x:Double,_ y:Double,_ w:Double,_ h:Double,_ fill:Double=0.7,_ diamond:Double=0) {
            a.append(Shape(x:x,y:y,w:w,h:h,diamond:diamond,fill:fill,stroke:0.85,ink:Double(a.count%3)))
        }
        if mode==0 {
            for q in 0..<4 {
                let x=cos(Double(q)*pi/2),y=sin(Double(q)*pi/2)
                add(x*74,y*74,48,48,0.9)
                add(x*123-y*34,y*123+x*34,42,26,0.02)
                add(x*58-y*63,y*58+x*63,23,35,0.9)
                add(x*103+y*41,y*103-x*41,15,15)
                add(x*145,y*145,26,48,0)
                add(x*110-y*74,y*110+x*74,12,12,0.1,1)
            }
        } else if mode==1 {
            for s in [-1.0,1.0] {
                for j in 0..<4 {
                    let n=Double(j)
                    add(s*(40+n*28),(n-1.5)*35,30,108-n*19,j%2==0 ? 0.87:0.1)
                    add((n-1.5)*34,s*(83+n*22),48+n*8,16)
                }
                for j in 0..<4 {
                    let n=Double(j);add(s*(22+n*38),s*(28+n*36),12,23,0)
                }
            }
        } else if mode==2 {
            for j in 0..<3 {
                for q in 0..<4 {
                    let n=Double(j),v=pi/4+Double(q)*pi/2,r=46+n*53
                    add(cos(v)*r,sin(v)*r,50-n*11,50-n*11,j==1 ? 0.03:0.85,1)
                    let d=65+n*34
                    add(cos(v+pi/4)*d,sin(v+pi/4)*d,26,26,0,1)
                }
            }
        } else if mode==3 {
            for y in -2...2 {
                for x in -2...2 where x != 0 || y != 0 {
                    let r=abs(x)+abs(y)
                    add(Double(x)*51,Double(y)*54,(x+y+8)%3==0 ? 37:27,
                        (x-y+8)%3==0 ? 43:29,r%3==0 ? 0:0.82)
                }
            }
        } else if mode==4 {
            for q in 0..<4 {
                let x=cos(Double(q)*pi/2),y=sin(Double(q)*pi/2)
                for j in 0..<3 {
                    let n=Double(j)
                    add(x*(50+37*n)-y*(n-1)*32,y*(50+37*n)+x*(n-1)*32,
                        q%2==0 ? 65:12,q%2==0 ? 12:65,j==1 ? 0.04:0.85)
                    add(x*(72+26*n)+y*45,y*(72+26*n)-x*45,q%2==0 ? 49:4,q%2==0 ? 4:49)
                }
            }
        } else if mode==5 {
            for s in [-1.0,1.0] {
                for j in 0..<5 {
                    let n=Double(j)
                    add(s*(38+n*17),(n-2)*62,58-n*5,30+n*3,j%3==1 ? 0.03:0.85,Double(j%2))
                    add(s*(81+n*12),(n-2)*40-18,22,26,0)
                }
                add(s*50,-110,16,30,0.7,1);add(s*50,110,27,17,0.07)
            }
        } else {
            for j in 0..<21 {
                a.append(Shape(x:0,y:0,w:40,h:40,fill:0.95,ink:Double(j%3),face:1,card:j))
            }
            for j in 0..<7 {
                let n=Double(j-3);add(n*34,-n*30,13+Double(j%3)*8,13+Double(j%3)*8,j%3==0 ? 0.65:0,Double(j%2))
            }
        }
        if mode<6 {
            add(0,0,mode==1 ? 98:69,mode==5 ? 84:69,0.015,mode==2 ? 1:0)
            add(0,0,26,26,0.9,mode==2 ? 1:0)
            add(-24,0,5,21);add(24,0,5,21)
        }
        for s in [-1.0,1.0] {
            for j in 0..<6 {
                let side=j%2==0 ? -1.0:1.0
                let l=Double(j/2)
                var x=side*(27+l*21),w=26-l*3,h=w,sh=0.0,fl=0.62
                if mode==1 {x=side*(45-l*12);w=15;h=53-l*6}
                if mode==2 {x=side*(25+l*25);w=34-l*4;h=w;sh=1;fl=0.05}
                if mode==3 {x=side*(38+l*13);w=28;h=26}
                if mode==4 {w=j/2%2==0 ? 6:40;h=j/2%2==0 ? 43:5}
                if mode==5 {x=side*(68-l*18);w=36-l*4;h=20+l*9;sh=Double(j/2%2)}
                add(x,s*(186+l*59),w,h,fl,sh)
                a[a.count-1].alpha=0.65-l*0.1
            }
        }
        // Every layout has exactly forty layers, ordered deterministically
        // by their nearest matching edge module (computed once).
        let initial=edge()
        var available=Array(a.indices)
        return initial.map { source in
            let idx=available.indices.min { i,j in
                func cost(_ k:Int)->Double {
                    let v=a[available[k]]
                    let px=v.card>=0 ? sin(Double(v.card)*2*pi/21)*112:v.x
                    let py=v.card>=0 ? -sin(Double(v.card)*2*pi/21)*128:v.y
                    let dx=source.x-px,dy=source.y-py
                    return dx*dx+dy*dy
                }
                return cost(i)<cost(j)
            }!
            return a[available.remove(at:idx)]
        }
    }
    private static let edges=edge()
    private static let layouts=(0..<7).map { layout($0) }
    private static let profiles:[[Double]]=[[54,105,42],[95,70,30],[120,44,75],[82,82,48],[38,95,85],[125,35,78],[122,88,38]]
    private static func posed(_ base:Shape,index:Int,frame:MotionDesignFrame)->Shape {
        var a=base
        let strength=unit(frame.strength),bass=unit(frame.bass),high=unit(frame.percussion)
        let melody=unit(frame.melody),sustain=unit(frame.sustain)
        let time=frame.motionTime
        let drive=unit(frame.drive)
        let impact=unit(frame.impact)
        let movement=0.60+drive*0.55
        let salt=Double(frame.seed % 10007)*0.001
        let n=Double(index)
        let phase=n*2.399963+salt
        let drift=sin(time*(0.95+Double(index%5)*0.16)+phase)
        let wave=sin(time*2.1+phase*0.71)
        if a.card>=0 {
            // Continuous orbit with music-driven additional turns.
            let f=(Double(a.card)+frame.turn*1.8+time*2.4)/21
            let theta=(f-floor(f))*2*pi-pi
            let front=(1+cos(theta))/2
            let featured=pow(max(0,cos(theta*1.2)),6)
            let fan=0.83+drive*0.13+bass*0.15+impact*0.22+0.07*sin(time*1.7)
            a.x=(112*sin(theta)+24*cos(theta))*fan
            a.y=(-128*sin(theta)+48*cos(theta)-16)*fan
            a.depth=cos(theta)*84+sin(theta)*14
            a.tilt=sin(theta)*0.75
            a.w=(16+featured*50+front*6)*(1+bass*0.12)
            a.h=a.w
            a.fill=0.65+featured*0.3
            a.alpha=(0.23+front*0.72)*ease(min(f-floor(f),1-(f-floor(f)))/0.07)
            a.face=0.45+featured*0.55
            return a
        }
        // Each layer has its own musical envelope, phase and deformation.
        let gain=[bass,high,melody,sustain][index%4]
        // Layer responses remain continuous across cue boundaries: the
        // previous event's envelope decays while the next attack rises.
        let local=ease(unit(strength*(0.6+Double(index%5)*0.1)+gain*0.4))
        // Deterministic pseudo-random phases, never new random values per frame.
        // Independent orbit-free radial and tangential paths continue between attacks.
        let reach=0.87+0.09*drive+0.17*drift*movement+0.26*bass+0.14*gain*local+0.25*impact
        let norm=max(1,hypot(a.x,a.y))
        let bend=13*wave*movement+Double(index%4)*4*local*melody
        let x=a.x,y=a.y
        a.x=x*reach-y/norm*bend+7*drift
        a.y=y*reach+x/norm*bend+9*wave
        let stretch=1+0.23*wave+0.58*sustain+0.25*high*local
        let scale=0.86+drive*0.09+0.19*drift*movement+0.24*gain+0.18*impact
        a.w *= scale*(index%2==0 ? stretch:1/sqrt(stretch))
        a.h *= scale*(index%2==0 ? 1/sqrt(stretch):stretch)
        let morph=0.28*(0.5+0.5*wave)+melody*local*0.45
        a.diamond=mix(a.diamond,1-a.diamond,unit(morph))
        a.fill *= 0.68+0.20*drift+0.12*strength
        a.stroke *= 0.78+0.22*high
        a.alpha *= 0.85+0.15*wave
        return a
    }
    private static func drawShape(_ a:Shape,context:GraphicsContext,size:CGSize,colors:[Color],opacity:Double,line:Double) {
        let scaleX=Double(size.width)/360,scaleY=Double(size.height)/780
        let w=a.w/2,h=a.h/2,m=a.diamond
        func path(_ scale:Double,_ z:Double)->Path {
            let points=[(mix(-w,0,m),-h),(w,mix(-h,0,m)),(mix(w,0,m),h),(-w,mix(h,0,m))]
            var p=Path()
            for (i,v) in points.enumerated() {
                let x=v.0*scale,y=v.1*scale
                let xx=x*cos(a.tilt)+z*sin(a.tilt)
                let zz = -x*sin(a.tilt)+z*cos(a.tilt)
                let f=540/max(160,540-a.depth-zz)
                let q=CGPoint(x:CGFloat((180+(a.x+xx)*f)*scaleX),y:CGFloat((390+(a.y+y)*f)*scaleY))
                if i==0 {p.move(to:q)} else {p.addLine(to:q)}
            }
            p.closeSubpath();return p
        }
        let ink=unit(a.ink/2)*2
        let lower=min(1,Int(ink))
        let fraction=ink-Double(lower)
        let first=UIColor(colors[lower]),second=UIColor(colors[lower+1])
        var r1:CGFloat=0,g1:CGFloat=0,b1:CGFloat=0,a1:CGFloat=0
        var r2:CGFloat=0,g2:CGFloat=0,b2:CGFloat=0,a2:CGFloat=0
        let ok=first.getRed(&r1,green:&g1,blue:&b1,alpha:&a1)
        let ok2=second.getRed(&r2,green:&g2,blue:&b2,alpha:&a2)
        let color:Color
        if ok && ok2 {
            color=Color(red:mix(Double(r1),Double(r2),fraction),
                        green:mix(Double(g1),Double(g2),fraction),
                        blue:mix(Double(b1),Double(b2),fraction))
        }else{color=colors[lower]}
        let alpha=unit(a.alpha*opacity)
        if a.face>0.01 {
            context.fill(path(1,-5*a.face),with:.color(colors[1].opacity(alpha*0.8*a.face)))
        }
        let p=path(1,0)
        context.fill(p,with:.color(color.opacity(unit(alpha*a.fill))))
        context.stroke(p,with:.color(color.opacity(unit(alpha*a.stroke))),lineWidth:CGFloat(line))
        if a.face>0.01 {
            context.fill(path(0.65,0.2),with:.color(colors[1].opacity(alpha*a.face*0.65)))
            context.stroke(path(0.78,0.3),with:.color(colors[2].opacity(alpha*a.face*0.8)),lineWidth:0.7)
            context.fill(path(0.28,0.4),with:.color(colors[2].opacity(alpha*a.face*0.6)))
        }
    }
    static func draw(_ ctx:GraphicsContext,size:CGSize,frame:MotionDesignFrame,density:Double,colors:[Color]) {
        let mode=frame.style
        let previous=frame.previousStyle
        let motion=unit(density)
        let enter=ease(frame.entryAge/0.22)
        let reveal=ease((frame.entryAge-0.22)/0.55)
        let collect=ease(frame.exit*1.5)
        let retract=ease((frame.exit-0.65)/0.35)
        let open=reveal*(1-collect)
        let opacity=motion*frame.visibility*(0.38+0.18*frame.drive+0.10*frame.impact)
        if opacity<0.001{return}
        let morph=ease(frame.phase)
        let profile=zip(profiles[previous],profiles[mode]).map{mix($0.0,$0.1,morph)}
        // Smooth continuous Bezier ribbons, attached to the top/bottom edges.
        let sx=Double(size.width)/360,sy=Double(size.height)/780
        let flowOpacity=opacity*open*(0.48+0.17*frame.drive+0.12*frame.impact)
        if flowOpacity>0.001 {
            for sign in [-1.0,1.0] {
                for side in [-1.0,1.0] {
                    for j in 0..<4 {
                        let gap=(Double(j)-1.5)*(8+frame.bass*4)
                        let linePhase=frame.motionTime*1.35+Double(j)*0.24+sign*0.6
                        let sway=(sin(linePhase)*10+frame.melody*12)*side
                        func point(_ x:Double,_ y:Double)->CGPoint {
                            CGPoint(x:CGFloat((180+x)*sx),y:CGFloat((390+y)*sy))
                        }
                        var path=Path()
                        let start=point(side*(98+gap),sign*390)
                        let end=point(side*(mix(98,profile[2],open)+gap*0.45),sign*mix(390,88,open))
                        path.move(to:start)
                        path.addCurve(to:end,control1:point(side*(profile[0]+gap+sway),sign*mix(390,310,open)),
                                      control2:point(side*(profile[1]+gap-sway),sign*mix(390,180,open)))
                        let tint=colors[j%2]
                        ctx.stroke(path,with:.linearGradient(Gradient(colors:[tint.opacity(0.02),tint.opacity(flowOpacity),tint.opacity(0.02)]),
                            startPoint:start,endPoint:end),style:StrokeStyle(lineWidth:CGFloat((j==0 ? 2.4:0.9)+frame.bass*0.8),lineCap:.round,lineJoin:.round))
                    }
                }
            }
        }
        var shapes:[Shape]=[]
        shapes.reserveCapacity(40)
        for i in edges.indices {
            var edge=edges[i]
            edge.y += (edge.y<0 ? -1:1)*((1-enter)+retract)*170
            edge.h *= 1+0.08*frame.bass
            let p=posed(layouts[previous][i],index:i,frame:frame)
            let q=posed(layouts[mode][i],index:i,frame:frame)
            let delay=Double(i%5)*0.025
            let localMorph=ease((frame.phase-delay)/(1-delay))
            var target=blend(p,q,localMorph)
            let travel=sin(pi*localMorph)
            target.x += Double(i%2==0 ? -1:1)*travel*Double(8+i%4*3)
            target.h *= 1+(0.15+0.15*frame.drive+0.18*frame.impact)*travel
            let stagger=Double(i%5)*0.025
            let u=ease((open-stagger)/(1-stagger))
            var shape=blend(edge,target,u)
            let arc=pow(sin(pi*u),2)
            shape.x += (i%2==0 ? -1:1)*arc*Double(8+i%4*3)
            shape.h *= 1+arc*0.25
            shape.w /= sqrt(1+arc*0.25)
            shapes.append(shape)
        }
        shapes.sort{$0.depth<$1.depth}
        for shape in shapes {
            drawShape(shape,context:ctx,size:size,colors:colors,opacity:opacity,line:0.65+frame.percussion*1.5)
        }
    }
}
