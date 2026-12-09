import SwiftUI
import UIKit
import QuartzCore
import AVFoundation
import UniformTypeIdentifiers
import Combine
import CryptoKit

// SPECTRUM / GOLDEN BLOOM. Render only the awarded slot's transient effects;
// deterministic particles use wall-clock age and never drive the game clock.
struct GoldenHUDControl: View {
    let pause: Bool
    var body: some View {
        Canvas { ctx,size in
            var mark=Path()
            let x=size.width/2, y=size.height/2
            if pause {
                mark.addRect(CGRect(x:x-6,y:y-7,width:4,height:14))
                mark.addRect(CGRect(x:x+2,y:y-7,width:4,height:14))
                ctx.fill(mark,with:.color(.white))
            } else {
                mark.move(to:CGPoint(x:x-6,y:y-6))
                mark.addLine(to:CGPoint(x:x+6,y:y+6))
                mark.move(to:CGPoint(x:x+6,y:y-6))
                mark.addLine(to:CGPoint(x:x-6,y:y+6))
                ctx.stroke(mark,with:.color(.white),style:StrokeStyle(lineWidth:2,lineCap:.square))
            }
        }
        .frame(width:32,height:32)
        .background(.black.opacity(0.20),in:Circle())
        .frame(width:44,height:44)
        .contentShape(Rectangle())
    }
}

struct GoldenMedalRail: View {
    let progress: Double
    let earned: Int
    let hosts: [Int: CFTimeInterval]
    let now: CFTimeInterval
    let reduced: Bool
    let multiplayer: Bool

    private let gold = Color(red:1,green:0.83,blue:0.36)
    private let pale = Color(red:1,green:0.96,blue:0.77)
    private let dark = Color(red:0.83,green:0.57,blue:0.12)
    private let whiteGold = Color(red:1,green:0.98,blue:0.88)
    private func unit(_ t:Double)->Double { min(1,max(0,t)) }
    private func ease(_ t:Double)->Double { 1-pow(1-unit(t),3) }
    private func point(_ x:Double,_ y:Double)->CGPoint { CGPoint(x:CGFloat(x),y:CGFloat(y)) }
    private func polygon(_ points:[CGPoint])->Path {
        var path=Path()
        guard let first=points.first else{return path}
        path.move(to:first)
        for p in points.dropFirst(){path.addLine(to:p)}
        path.closeSubpath()
        return path
    }
    private func vector(_ x:Double,_ y:Double,_ r:Double,_ a:Double)->CGPoint {
        point(x+cos(a)*r,y+sin(a)*r)
    }
    private func rect(_ x:Double,_ y:Double,_ w:Double,_ h:Double)->Path {
        Path(CGRect(x:CGFloat(x),y:CGFloat(y),width:CGFloat(w),height:CGFloat(h)))
    }
    private func dot(_ x:Double,_ y:Double,_ r:Double)->Path {
        Path(ellipseIn:CGRect(x:CGFloat(x-r),y:CGFloat(y-r),width:CGFloat(r*2),height:CGFloat(r*2)))
    }
    private func random(_ seed:Int)->Double {
        let v=sin(Double(seed)*12.9898+78.233)*43758.5453
        return v-floor(v)
    }
    private func sparkle(_ ctx:GraphicsContext,x:Double,y:Double,r:Double,alpha:Double,angle:Double,color:Color) {
        guard r>0,alpha>0 else{return}
        var c=ctx
        c.translateBy(x:CGFloat(x),y:CGFloat(y))
        c.rotate(by:.radians(angle))
        c.opacity=unit(alpha)
        let points=[point(0,-r),point(r*0.19,-r*0.19),point(r*0.67,0),point(r*0.19,r*0.19),point(0,r),point(-r*0.19,r*0.19),point(-r*0.67,0),point(-r*0.19,-r*0.19)]
        c.fill(polygon(points),with:.color(color))
    }
    private func medal(_ ctx:GraphicsContext,x:Double,y:Double,crown:Bool,active:Bool,sx:Double=1,sy:Double=1,alpha:Double=1,angle:Double=0,flash:Double=0) {
        var c=ctx
        c.translateBy(x:CGFloat(x),y:CGFloat(y))
        c.rotate(by:.radians(angle))
        c.scaleBy(x:CGFloat(0.70*sx),y:CGFloat(0.70*sy))
        c.opacity=unit(alpha)
        let points:[CGPoint] = crown
            ? [point(-16,-12),point(-7,-4),point(0,-16),point(7,-4),point(16,-12),point(11,12),point(-11,12)]
            : [point(0,-16),point(5,-5),point(16,-4),point(8,3),point(10,15),point(0,9),point(-10,15),point(-8,3),point(-16,-4),point(-5,-5)]
        let shape=polygon(points)
        if active {
            c.fill(shape,with:.linearGradient(Gradient(colors:[pale,gold,dark]),startPoint:point(-14,-16),endPoint:point(12,16)))
            var facet=c
            facet.clip(to:shape)
            facet.fill(polygon([point(-20,-20),point(0,-20),point(0,0),point(-20,8)]),with:.color(pale.opacity(0.56)))
            facet.fill(polygon([point(0,0),point(20,-10),point(20,20),point(0,20)]),with:.color(dark.opacity(0.44)))
            if flash>0 { facet.fill(rect(-20,-20,40,40),with:.color(whiteGold.opacity(unit(flash)))) }
            c.stroke(shape,with:.color(pale),style:StrokeStyle(lineWidth:1.2,lineJoin:.miter))
        }else{
            c.fill(shape,with:.color(Color(red:0.20,green:0.25,blue:0.30).opacity(0.65)))
            c.stroke(shape,with:.color(.white.opacity(0.62)),style:StrokeStyle(lineWidth:1.25,lineJoin:.miter))
        }
        if crown {
            var line=Path()
            line.move(to:point(-11,16));line.addLine(to:point(11,16))
            c.stroke(line,with:.color(active ? gold:.white.opacity(0.62)),lineWidth:1.8)
        }
    }

    private func bloom(_ ctx:GraphicsContext,x:Double,y:Double,index:Int,q:Double) {
        guard q>=0,q<0.92 else{return}
        let k:Double=index==6 ? 1.36:index>3 ? 1.18:1
        if q<0.29 {
            let a=pow(1-q/0.29,2)*0.7
            let r=12+ease(q/0.29)*67*k
            ctx.fill(dot(x,y,r),with:.radialGradient(Gradient(colors:[whiteGold.opacity(a),gold.opacity(a*0.55),gold.opacity(0)]),center:point(x,y),startRadius:0,endRadius:CGFloat(r)))
        }
        if q<0.48 {
            let v=q/0.48
            let radius=(18+ease(v)*88)*k
            let alpha=sin(Double.pi*min(1,v*3))*pow(1-v,0.8)*0.8
            for j in 0..<10 {
                let a=Double(j)*Double.pi*2/10+0.15
                let l=radius*(0.62+Double(j%3)*0.17)
                let w=(2.3+Double(j%2)*1.1)*(1-v)
                let tip=vector(x,y,l,a)
                let mid=vector(x,y,l*0.48,a)
                let p1=point(Double(mid.x)+cos(a+Double.pi/2)*w,Double(mid.y)+sin(a+Double.pi/2)*w)
                let p2=point(Double(mid.x)-cos(a+Double.pi/2)*w,Double(mid.y)-sin(a+Double.pi/2)*w)
                var c=ctx
                c.opacity=unit(alpha)
                c.fill(polygon([vector(x,y,9,a),p1,tip,p2]),with:.linearGradient(Gradient(colors:[pale.opacity(0),whiteGold,gold,gold.opacity(0)]),startPoint:vector(x,y,9,a),endPoint:tip))
            }
        }
        if q<0.38 {
            let v=q/0.38
            let r=ease(v)*120*k
            for side in [-1.0,1.0] {
                let xx=x+side*r
                ctx.fill(rect(xx-38,y-1.6,76,3.2),with:.linearGradient(Gradient(colors:[pale.opacity(0),pale.opacity((1-v)*0.85),pale.opacity(0)]),startPoint:point(xx-38,y),endPoint:point(xx+38,y)))
            }
        }
        let count=index>3 ? 38:29
        let palette=[whiteGold,pale,gold,dark]
        for j in 0..<(count+7) {
            let large=j>=count
            let n=large ? j-count:j
            let seed=index*1000+j*13
            let angle=large ? Double(n)*Double.pi*2/7+0.24 : Double(n)*Double.pi*2/Double(count)+random(seed)*0.24
            let speed=(large ? 85+Double(n%3)*24:90+random(seed+1)*180)*k
            let life=large ? 0.65+random(seed+2)*0.23:0.45+random(seed+2)*0.46
            guard q<life else{continue}
            let a=1-q/life
            let vx=cos(angle)*speed
            let vy=sin(angle)*speed-(large ? 30:25)
            // Closed form of damped velocity with gravity; no mutable emitter arrays.
            let px=x+vx*(1-exp(-2.2*q))/2.2
            let py=y+(vy-75)*(1-exp(-2*q))/2+75*q
            let color=palette[j%4]
            let alpha=min(1,a*2.7)
            if large {
                let r=(6+random(seed+3)*6)*sin(Double.pi*min(1,q/0.14)/2)*pow(a,0.65)
                sparkle(ctx,x:px,y:py,r:r,alpha:alpha,angle:angle+q*0.65,color:color)
            }else{
                let dx=vx*exp(-2.2*q),dy=(vy-75)*exp(-2*q)+75
                let v=max(1,hypot(dx,dy))
                let tail=(15+random(seed+4)*23)*a
                let start=point(px-dx/v*tail,py-dy/v*tail)
                let end=point(px,py)
                let radius=(1+random(seed+3)*1.8)*a
                var c=ctx;c.opacity=alpha
                var path=Path();path.move(to:start);path.addLine(to:end)
                c.stroke(path,with:.linearGradient(Gradient(colors:[color.opacity(0),color]),startPoint:start,endPoint:end),style:StrokeStyle(lineWidth:CGFloat(radius+0.3),lineCap:.round))
                c.fill(dot(px,py,radius*0.75),with:.color(color))
            }
        }
    }

    var body: some View {
        Color.clear.frame(height:26)
            .overlay(alignment:.topLeading) {
                Canvas { ctx,size in
                    let width=Double(size.width)
                    let left=12.0, length=max(1,width-24), y=109.0
                    let filled=length*unit(progress)
                    ctx.fill(rect(left,y-1,length,2),with:.color(.white.opacity(0.50)))
                    ctx.fill(rect(left,y-1,filled,2),with:.color(gold))
                    ctx.fill(dot(left,y,3.5),with:.color(gold))
                    // Only live impacts are drawn. Earned icons settle to static art.
                    if !reduced {
                        for i in 1...6 {
                            if let host=hosts[i] { bloom(ctx,x:left+length*Double(i)/6,y:y,index:i,q:now-host-0.22) }
                        }
                    }
                    for i in 1...6 {
                        let x=left+length*Double(i)/6
                        let active=i<=earned || (multiplayer && progress>=Double(i)/6)
                        let t=hosts[i].map{max(0,now-$0)} ?? 2
                        if !active || reduced || t>=1.15 {
                            medal(ctx,x:x,y:y,crown:i>3,active:active)
                        }else if t<0.22 {
                            if t<0.09 {
                                let u=t/0.09
                                medal(ctx,x:x,y:y,crown:i>3,active:false,sx:1-0.48*u,sy:1-0.48*u,alpha:1-u)
                            }
                            let u=unit(t/0.22)
                            let yy=y-90*(1-u*u*u)
                            for j in -1...1 {
                                let xx=x+Double(j)*7
                                var c=ctx;c.opacity=u*0.72
                                c.fill(polygon([point(xx,yy-52),point(xx+2,yy-9),point(xx-2,yy-9)]),with:.linearGradient(Gradient(colors:[pale.opacity(0),pale]),startPoint:point(xx,yy-52),endPoint:point(xx,yy-9)))
                            }
                            medal(ctx,x:x,y:yy,crown:i>3,active:true,sx:0.72+0.28*u,sy:0.8+0.35*u,alpha:unit(u*6),angle:-0.16*(1-u))
                        }else{
                            let q=t-0.22,k=exp(-q*10.5),osc=cos(q*29)
                            let bounce = -max(0,sin(q*24))*17*k
                            medal(ctx,x:x,y:y+bounce,crown:i>3,active:true,sx:1+0.32*k*osc,sy:1-0.28*k*osc,angle:0.065*k*sin(q*29),flash:exp(-q*22)*0.9)
                            if q>0.09 && q<0.46 {
                                let u=(q-0.09)/0.37
                                sparkle(ctx,x:x+12,y:y-12,r:13*sin(u*Double.pi),alpha:1-u,angle:0.1,color:whiteGold)
                            }
                        }
                    }
                }
                .frame(height:230)
                .offset(y:-96)
            }
            .accessibilityElement(children:.ignore)
            .accessibilityLabel("\(min(3,earned)) stars, \(max(0,earned-3)) crowns")
            .allowsHitTesting(false)
    }
}
