import SwiftUI

enum RhythmPolish {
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
        let x = rect.midX
        let width = rect.width*0.39
        let radius = width/2
        let trail = CGRect(x:x-radius,y:y-radius,width:width,height:max(width,rect.maxY-y+radius))
        var ctx = context
        ctx.clip(to:Path(rect))
        let aqua = Color(red:0.06,green:0.89,blue:1)
        let blue = Color(red:0.05,green:0.38,blue:0.98)
        let halo = CGRect(x:x-radius-5,y:trail.minY-5,width:width+10,height:trail.height+10)
        ctx.fill(Path(roundedRect:halo,cornerRadius:radius+5),with:.color(aqua.opacity(0.16)))
        let shape = Path(roundedRect:trail,cornerRadius:radius)
        ctx.fill(shape,with:.linearGradient(Gradient(colors:[aqua,Color(red:0.06,green:0.70,blue:1),blue]),startPoint:CGPoint(x:x,y:trail.minY),endPoint:CGPoint(x:x,y:trail.maxY)))
        ctx.stroke(shape,with:.color(.white.opacity(0.48)),lineWidth:1)
        let shine = CGRect(x:x-radius*0.64,y:y,width:width*0.15,height:max(0,rect.maxY-y-5))
        ctx.fill(Path(roundedRect:shine,cornerRadius:width*0.07),with:.linearGradient(Gradient(colors:[.white.opacity(0.58),.white.opacity(0.02)]),startPoint:CGPoint(x:x,y:y),endPoint:CGPoint(x:x,y:rect.maxY)))
        let headRadius = min(rect.width*0.34,30)
        let glow = CGRect(x:x-headRadius,y:y-headRadius,width:headRadius*2,height:headRadius*2)
        ctx.fill(Path(ellipseIn:glow),with:.radialGradient(Gradient(colors:[.white,.white.opacity(0.75),aqua.opacity(0.55),.clear]),center:CGPoint(x:x,y:y),startRadius:0,endRadius:headRadius))
        let inner = CGRect(x:x-6,y:y-6,width:12,height:12)
        ctx.stroke(Path(ellipseIn:inner),with:.color(.white),lineWidth:1.5)
        for i in 0..<4 {
            let angle = clock*4+Double(i)*Double.pi/2
            let distance = radius+5
            let xx = x+CGFloat(cos(angle))*distance
            let yy = y+CGFloat(sin(angle))*distance
            ctx.fill(Path(ellipseIn:CGRect(x:xx-1.6,y:yy-1.6,width:3.2,height:3.2)),with:.color(.white.opacity(0.8)))
        }
    }

    static func burst(context:GraphicsContext,center:CGPoint,progress:Double,tint:Color,fade:Double) {
        let x = center.x, y = center.y
        let radius = CGFloat(16+66*progress)
        let glow = CGRect(x:x-radius,y:y-radius,width:radius*2,height:radius*2)
        context.fill(Path(ellipseIn:glow),with:.radialGradient(Gradient(colors:[.white.opacity(fade*0.95),tint.opacity(fade*0.6),.clear]),center:center,startRadius:0,endRadius:radius))
        let ringRadius = CGFloat(12+54*progress)
        let ring = CGRect(x:x-ringRadius,y:y-ringRadius,width:ringRadius*2,height:ringRadius*2)
        context.stroke(Path(ellipseIn:ring),with:.color(tint.opacity(fade)),lineWidth:CGFloat(2*(1-progress)))
        for i in 0..<10 {
            let angle = Double(i)*Double.pi/5+0.17
            let distance = CGFloat(10+sqrt(progress)*Double(35+(i%3)*16))
            let xx = x+CGFloat(cos(angle))*distance
            let yy = y+CGFloat(sin(angle))*distance
            let r = CGFloat(1.4+Double(i%3)*0.75)*CGFloat(1-progress)
            var spark = Path()
            spark.move(to:CGPoint(x:xx,y:yy-r*3))
            spark.addLine(to:CGPoint(x:xx+r,y:yy))
            spark.addLine(to:CGPoint(x:xx,y:yy+r*3))
            spark.addLine(to:CGPoint(x:xx-r,y:yy))
            spark.closeSubpath()
            context.fill(spark,with:.color((i%3==0 ? tint:Color.white).opacity(fade)))
        }
    }
}
