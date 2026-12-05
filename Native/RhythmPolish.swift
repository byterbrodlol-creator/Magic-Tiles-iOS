import SwiftUI

enum RhythmPolish {
    static func tile(context:GraphicsContext,rect:CGRect,done:Bool,long:Bool) {
        let colors: [Color] = done ? [.white.opacity(0.32),.gray.opacity(long ? 0.48 : 0.22)] : [Color(red:0.035,green:0.025,blue:0.075),.black,.black]
        context.fill(Path(rect),with:.linearGradient(Gradient(colors:colors),startPoint:CGPoint(x:rect.midX,y:rect.minY),endPoint:CGPoint(x:rect.midX,y:rect.maxY)))
        if !done {
            let edge = CGRect(x:rect.minX,y:rect.minY,width:rect.width,height:1.5)
            context.fill(Path(edge),with:.color(.white.opacity(0.16)))
        }
    }

    static func chordAccent(context: GraphicsContext, rect: CGRect, pressed: Bool) {
        let color = Color(red:0.31,green:0.91,blue:1)
        let bar = CGRect(x:rect.minX+1,y:rect.maxY-4,width:max(1,rect.width-2),height:3)
        context.fill(Path(bar),with:.color(color.opacity(pressed ? 1:0.85)))
        if pressed {
            context.fill(Path(rect),with:.color(color.opacity(0.45)))
        } else {
            let mark = CGRect(x:rect.midX-10,y:rect.midY-10,width:20,height:20)
            context.stroke(Path(ellipseIn:mark),with:.color(.white.opacity(0.65)),lineWidth:1.6)
            let core = CGRect(x:rect.midX-3,y:rect.midY-3,width:6,height:6)
            context.fill(Path(ellipseIn:core),with:.color(color))
        }
    }

    static func hold(context:GraphicsContext,rect:CGRect,fingerY:CGFloat,clock:Double) {
        let y = min(rect.maxY,max(rect.minY,fingerY))
        let aqua = Color(red:0.10,green:0.96,blue:1)
        let blue = Color(red:0.07,green:0.42,blue:0.98)
        // The entire lane-width rectangle fills, not an inset tube.
        let fill = CGRect(x:rect.minX,y:y,width:rect.width,height:max(0,rect.maxY-y))
        var ctx = context
        ctx.clip(to:Path(rect))
        ctx.fill(Path(fill),with:.linearGradient(Gradient(colors:[aqua,Color(red:0.09,green:0.75,blue:1),blue]),startPoint:CGPoint(x:rect.midX,y:y),endPoint:CGPoint(x:rect.midX,y:rect.maxY)))
        let cap = CGRect(x:rect.minX,y:y-8,width:rect.width,height:16)
        ctx.fill(Path(cap),with:.linearGradient(Gradient(colors:[.clear,.white.opacity(0.94),aqua,.clear]),startPoint:CGPoint(x:rect.midX,y:cap.minY),endPoint:CGPoint(x:rect.midX,y:cap.maxY)))
        let radius = min(rect.width*0.52,42)
        let glow = CGRect(x:rect.midX-radius,y:y-radius,width:radius*2,height:radius*2)
        ctx.fill(Path(ellipseIn:glow),with:.radialGradient(Gradient(colors:[.white.opacity(0.95),aqua.opacity(0.65),.clear]),center:CGPoint(x:rect.midX,y:y),startRadius:0,endRadius:radius))
        let wave = CGRect(x:rect.minX,y:y+CGFloat(8+5*sin(clock*12)),width:rect.width,height:3)
        ctx.fill(Path(wave),with:.color(.white.opacity(0.30)))
        let shine = CGRect(x:rect.minX,y:y,width:rect.width*0.12,height:fill.height)
        ctx.fill(Path(shine),with:.color(.white.opacity(0.16)))
    }

    static func slide(context:GraphicsContext,rect:CGRect,shift:CGFloat,done:Bool,hold:ActiveHold?,screenHeight:CGFloat) {
        var shape = Path()
        shape.move(to:CGPoint(x:rect.minX+shift,y:rect.minY))
        shape.addLine(to:CGPoint(x:rect.maxX+shift,y:rect.minY))
        shape.addLine(to:CGPoint(x:rect.maxX,y:rect.maxY))
        shape.addLine(to:CGPoint(x:rect.minX,y:rect.maxY))
        shape.closeSubpath()
        let pink = Color(red:0.97,green:0.06,blue:0.61)
        let purple = Color(red:0.33,green:0.08,blue:0.79)
        var ctx = context
        ctx.clip(to:shape)
        let bounds = shape.boundingRect
        let colors: [Color] = done ? [.gray.opacity(0.44),.gray.opacity(0.25)] : [pink,purple]
        ctx.fill(Path(bounds),with:.linearGradient(Gradient(colors:colors),startPoint:CGPoint(x:bounds.midX,y:rect.minY),endPoint:CGPoint(x:bounds.midX,y:rect.maxY)))
        if let hold = hold {
            let y = min(rect.maxY,max(rect.minY,screenHeight*CGFloat(hold.y)))
            let fill = CGRect(x:bounds.minX,y:y,width:bounds.width,height:max(0,rect.maxY-y))
            ctx.fill(Path(fill),with:.linearGradient(Gradient(colors:[Color(red:1,green:0.49,blue:0.98),Color(red:0.55,green:0.06,blue:0.84)]),startPoint:CGPoint(x:bounds.midX,y:y),endPoint:CGPoint(x:bounds.midX,y:rect.maxY)))
            let x = rect.midX + shift*(rect.maxY-y)/max(1,rect.height)
            let glow = CGRect(x:x-34,y:y-34,width:68,height:68)
            ctx.fill(Path(ellipseIn:glow),with:.radialGradient(Gradient(colors:[.white,.pink.opacity(0.65),.clear]),center:CGPoint(x:x,y:y),startRadius:0,endRadius:34))
        }
        if !done {
            var line = Path()
            line.move(to:CGPoint(x:rect.midX+shift,y:rect.minY+12))
            line.addLine(to:CGPoint(x:rect.midX,y:rect.maxY-12))
            ctx.stroke(line,with:.color(.white.opacity(0.9)),lineWidth:1.6)
            for i in 1...SlideCheckpoints.count {
                let f = CGFloat(SlideCheckpoints.position(i))
                let x = rect.midX+shift*f
                let y = rect.maxY-rect.height*f
                var arrow = Path()
                arrow.move(to:CGPoint(x:x-7,y:y+6))
                arrow.addLine(to:CGPoint(x:x,y:y-6))
                arrow.addLine(to:CGPoint(x:x+7,y:y+6))
                let passed = (hold?.arrowCount ?? 0) >= i
                if passed {
                    ctx.stroke(arrow,with:.color(.pink.opacity(0.55)),lineWidth:7)
                }
                ctx.stroke(arrow,with:.color(passed ? .white : .white.opacity(0.72)),lineWidth:passed ? 3:2)
            }
        }
    }

    static func releaseSpark(context:GraphicsContext,rect:CGRect,y:CGFloat,fade:Double) {
        var ctx = context
        ctx.clip(to:Path(rect))
        let band = CGRect(x:rect.minX,y:y-8,width:rect.width,height:16)
        ctx.fill(Path(band),with:.linearGradient(Gradient(colors:[.clear,.white.opacity(fade*0.8),.clear]),startPoint:CGPoint(x:rect.midX,y:band.minY),endPoint:CGPoint(x:rect.midX,y:band.maxY)))
        for i in 0..<6 {
            let x = rect.minX+rect.width*CGFloat(i+1)/7
            let yy = y+CGFloat(1-fade)*CGFloat((i%2==0 ? 1 : -1)*(14+i*5))
            let radius = CGFloat(1.5+Double(i%3))*CGFloat(fade)
            ctx.fill(Path(ellipseIn:CGRect(x:x-radius,y:yy-radius,width:radius*2,height:radius*2)),with:.color(.white.opacity(fade)))
        }
    }

    static func burst(context:GraphicsContext,center:CGPoint,progress:Double,tint:Color,fade:Double) {
        let x = center.x, y = center.y
        let radius = CGFloat(16+66*progress)
        let glow = CGRect(x:x-radius,y:y-radius,width:radius*2,height:radius*2)
        context.fill(Path(ellipseIn:glow),with:.radialGradient(Gradient(colors:[.white.opacity(fade*0.95),tint.opacity(fade*0.6),.clear]),center:center,startRadius:0,endRadius:radius))
        let streak = CGRect(x:x-42,y:y-3,width:84,height:6)
        context.fill(Path(streak),with:.linearGradient(Gradient(colors:[.clear,tint.opacity(fade),.white.opacity(fade),tint.opacity(fade),.clear]),startPoint:CGPoint(x:streak.minX,y:y),endPoint:CGPoint(x:streak.maxX,y:y)))
        let secondRadius = CGFloat(8+90*progress)
        let secondRing = CGRect(x:x-secondRadius,y:y-secondRadius,width:secondRadius*2,height:secondRadius*2)
        context.stroke(Path(ellipseIn:secondRing),with:.color(.white.opacity(fade*0.65)),lineWidth:1)
        let ringRadius = CGFloat(12+54*progress)
        let ring = CGRect(x:x-ringRadius,y:y-ringRadius,width:ringRadius*2,height:ringRadius*2)
        context.stroke(Path(ellipseIn:ring),with:.color(tint.opacity(fade)),lineWidth:CGFloat(2*(1-progress)))
        for i in 0..<20 {
            let angle = Double(i)*Double.pi/10+0.17
            let distance = CGFloat(10+sqrt(progress)*Double(35+(i%3)*16))
            let xx = x+CGFloat(cos(angle))*distance
            let yy = y+CGFloat(sin(angle))*distance+CGFloat(32*progress*progress)
            let r = CGFloat(1.4+Double(i%3)*0.75)*CGFloat(1-progress)
            var spark = Path()
            spark.move(to:CGPoint(x:xx,y:yy-r*3))
            spark.addLine(to:CGPoint(x:xx+r,y:yy))
            spark.addLine(to:CGPoint(x:xx,y:yy+r*3))
            spark.addLine(to:CGPoint(x:xx-r,y:yy))
            spark.closeSubpath()
            context.fill(spark,with:.color((i%3==0 ? tint:Color.white).opacity(fade)))
            if i%2 == 0 {
                var trail = Path()
                trail.move(to:CGPoint(x:xx,y:yy))
                trail.addLine(to:CGPoint(x:xx-CGFloat(cos(angle))*12,y:yy-CGFloat(sin(angle))*12))
                context.stroke(trail,with:.color(tint.opacity(fade*0.7)),lineWidth:1.5)
            }
        }
    }
}
