import SwiftUI

enum RhythmPolish {
    static func tile(context:GraphicsContext,rect:CGRect,done:Bool,long:Bool,theme:String=GamePreferences.theme) {
        let colors: [Color]
        if done { colors = long ? [.gray.opacity(0.45),.gray.opacity(0.25)] : [.black.opacity(0.20),.black.opacity(0.28)] }
        else if long { colors = [Color(red:0.02,green:0.36,blue:0.66),Color(red:0.01,green:0.12,blue:0.22),.black] }
        else { colors = [.black,.black] }
        let palette:[Color]
        if done || theme=="Classic" {palette=colors}
        else if theme=="Neon" {palette=long ? [.indigo,.black]:[Color(red:0.06,green:0.13,blue:0.26),.black]}
        else if theme=="Glass" {palette=[.white.opacity(0.72),.blue.opacity(0.5),.black.opacity(0.55)]}
        else {palette=[Color(white:0.22),Color(white:0.13)]}
        context.fill(Path(rect),with:.linearGradient(Gradient(colors:palette),startPoint:CGPoint(x:rect.midX,y:rect.minY),endPoint:CGPoint(x:rect.midX,y:rect.maxY)))
        if !done {
            if theme=="Neon" || theme=="Glass" {context.stroke(Path(rect.insetBy(dx:1,dy:1)),with:.color(theme=="Neon" ? .cyan:.white.opacity(0.8)),lineWidth:2)}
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
        let theme=GamePreferences.theme
        let aqua = theme=="Classic" ? Color(red:0.10,green:0.96,blue:1):ThemeStyle.accent(theme)
        let blue = theme=="Glass" ? Color.indigo:theme=="Minimal" ? Color(white:0.48):Color(red:0.07,green:0.42,blue:0.98)
        // The entire lane-width rectangle fills, not an inset tube.
        let fill = CGRect(x:rect.minX,y:y,width:rect.width,height:max(0,rect.maxY-y))
        var ctx = context
        ctx.clip(to:Path(rect))
        // Flatten the rounded leading edge as it reaches the top, leaving no black corners.
        let capRadius = min(rect.width/2,max(0,fill.height),max(0,y-rect.minY))
        var rounded = Path()
        rounded.move(to:CGPoint(x:rect.minX,y:rect.maxY))
        rounded.addLine(to:CGPoint(x:rect.minX,y:y+capRadius))
        rounded.addQuadCurve(to:CGPoint(x:rect.midX,y:y),control:CGPoint(x:rect.minX,y:y))
        rounded.addQuadCurve(to:CGPoint(x:rect.maxX,y:y+capRadius),control:CGPoint(x:rect.maxX,y:y))
        rounded.addLine(to:CGPoint(x:rect.maxX,y:rect.maxY))
        rounded.closeSubpath()
        ctx.fill(rounded,with:.linearGradient(Gradient(colors:[aqua,theme=="Classic" ? Color(red:0.09,green:0.75,blue:1):aqua,blue]),startPoint:CGPoint(x:rect.midX,y:y),endPoint:CGPoint(x:rect.midX,y:rect.maxY)))
        ctx.clip(to:rounded)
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

    static func slide(context:GraphicsContext,rect:CGRect,note:Note,done:Bool,hold:ActiveHold?,screenHeight:CGFloat) {
        let offsets = note.pathOffsets
        func point(_ f:Double)->CGPoint {
            CGPoint(x:rect.midX+rect.width*CGFloat(TileRules.pathOffset(note,fraction:f)),y:rect.maxY-rect.height*CGFloat(f))
        }
        let points = offsets.indices.map { point(Double($0)/Double(offsets.count-1)) }
        var shape = Path()
        for (i,q) in points.enumerated() {
            let v = CGPoint(x:q.x-rect.width/2,y:q.y)
            if i==0 { shape.move(to:v) } else { shape.addLine(to:v) }
        }
        for q in points.reversed() { shape.addLine(to:CGPoint(x:q.x+rect.width/2,y:q.y)) }
        shape.closeSubpath()
        var ctx = context
        ctx.clip(to:shape)
        let bounds = shape.boundingRect
        let theme=GamePreferences.theme
        let pink:Color = theme=="Minimal" ? Color(white:0.34):theme=="Neon" ? .cyan:theme=="Glass" ? Color(red:0.75,green:0.88,blue:1):Color(red:0.98,green:0.06,blue:0.62)
        let purple:Color = theme=="Minimal" ? Color(white:0.17):theme=="Neon" ? .indigo:theme=="Glass" ? Color(red:0.44,green:0.50,blue:0.78):Color(red:0.37,green:0.07,blue:0.79)
        let colors:[Color] = done ? [.gray.opacity(0.45),.gray.opacity(0.25)] : [pink,purple,pink,purple]
        ctx.fill(Path(bounds),with:.linearGradient(Gradient(colors:colors),startPoint:CGPoint(x:bounds.midX,y:rect.minY),endPoint:CGPoint(x:bounds.midX,y:rect.maxY)))
        if let hold = hold {
            let y = min(rect.maxY,max(rect.minY,screenHeight*CGFloat(hold.y)))
            let f = Double((rect.maxY-y)/max(1,rect.height))
            let q = point(f)
            let fill = CGRect(x:bounds.minX,y:y,width:bounds.width,height:max(0,rect.maxY-y))
            ctx.fill(Path(fill),with:.linearGradient(Gradient(colors:theme=="Glass" ? [Color(red:0.16,green:0.46,blue:1),Color(red:0.47,green:0.19,blue:0.96)] : theme=="Classic" ? [.pink,Color(red:0.55,green:0.06,blue:0.84)] : [pink,purple]),startPoint:q,endPoint:CGPoint(x:q.x,y:rect.maxY)))
            let glow = CGRect(x:q.x-36,y:q.y-36,width:72,height:72)
            ctx.fill(Path(ellipseIn:glow),with:.radialGradient(Gradient(colors:[.white,(theme=="Glass" ? Color.blue:pink).opacity(0.7),.clear]),center:q,startRadius:0,endRadius:36))
        }
        if !done {
            var line = Path()
            line.addLines(points)
            ctx.stroke(line,with:.color(.white.opacity(0.7)),lineWidth:1.6)
            for i in 1...note.arrowCount {
                let f = SlideCheckpoints.position(i,count:note.arrowCount)
                let q = point(f)
                let next = point(min(1,f+0.02))
                let theta = atan2(next.y-q.y,next.x-q.x)+CGFloat.pi/2
                func rotate(_ x:CGFloat,_ y:CGFloat)->CGPoint {
                    CGPoint(x:q.x+x*cos(theta)-y*sin(theta),y:q.y+x*sin(theta)+y*cos(theta))
                }
                var arrow = Path()
                arrow.move(to:rotate(-7,6)); arrow.addLine(to:rotate(0,-6)); arrow.addLine(to:rotate(7,6))
                let passed = (hold?.arrowCount ?? 0)>=i
                if passed { ctx.stroke(arrow,with:.color((theme=="Glass" ? Color.blue:pink).opacity(0.7)),lineWidth:7) }
                ctx.stroke(arrow,with:.color(passed ? .white:.white.opacity(0.8)),lineWidth:passed ? 3:2)
            }
        }
    }

    static func glass(context:GraphicsContext,center:CGPoint,age:Double,quality:String) {
        let fade = max(0,1-age/0.5)
        let large = quality == "PERFECT" || quality == "HOLD" || quality == "SLIDE"
        let count = large ? 9 : 5
        for i in 0..<count {
            let angle = Double(i)*2.39996+age
            let distance = CGFloat(12+age*Double(105+i%3*65))
            let x = center.x+CGFloat(cos(angle))*distance
            let y = center.y+CGFloat(sin(angle))*distance+CGFloat(50*age*age)
            let r = CGFloat(large ? 5+i%4*2 : 2+i%3)
            var p = Path()
            p.move(to:CGPoint(x:x-r,y:y-r*0.5))
            p.addLine(to:CGPoint(x:x+r,y:y-r))
            p.addLine(to:CGPoint(x:x+r*0.5,y:y+r*1.3))
            p.closeSubpath()
            context.fill(p,with:.color(Color(red:0.65,green:0.97,blue:1).opacity(fade*0.85)))
            context.stroke(p,with:.color(.white.opacity(fade)),lineWidth:0.8)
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
