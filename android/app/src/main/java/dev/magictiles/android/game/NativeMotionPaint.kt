package dev.magictiles.android.game

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.unit.dp

private fun plainMix(a:Color,b:Color,p:Double):Color {
    val t=p.coerceIn(0.0,1.0).toFloat()
    return Color(a.red*(1-t)+b.red*t,a.green*(1-t)+b.green*t,a.blue*(1-t)+b.blue*t)
}
internal fun motionMixInk(theme:String,palette:GamePalette,resting:List<Color>,display:List<Color>,reactive:Boolean):List<Color>{
    val fallback=if(theme=="Minimal")listOf(Color.Black,Color.Gray,Color.Black) else listOf(palette.accent,display.lastOrNull() ?: Color(0xFFAF52DE),Color.White)
    if(theme!="Classic"&&!reactive || display.isEmpty()||resting.isEmpty())return fallback
    val darkness=resting.map{.2126*it.red+.7152*it.green+.0722*it.blue}.average()
    val dark=theme=="Classic"||theme=="Minimal"||darkness>=.5
    val target=if(dark)Color.Black else Color.White
    val amounts=if(dark)doubleArrayOf(.58,.42,.69) else doubleArrayOf(.43,.30,.65)
    return listOf(display.first(),display.last(),display[display.size/2]).mapIndexed{i,c->plainMix(c,target,amounts[i])}
}

/** Same painter used in the live backdrop and device capture test. No advancing local clock. */
internal fun DrawScope.drawNativeMotion(frame:NativeMotionFrame?,density:Double,colors:List<Color>,reduced:Boolean) {
    if(reduced||frame==null||colors.size!=3||size.width<=0f||size.height<=0f)return
    val scene=NativeMotionGeometry.scene(frame,density) ?: return
    fun offset(q:NativeMotionGeometry.Point)=Offset((q.x*size.width/360).toFloat(),(q.y*size.height/780).toFloat())
    fun edge(q:NativeMotionGeometry.Point)=offset(NativeMotionGeometry.Point(180+q.x,390+q.y))
    fun alpha(a:Double)=a.coerceIn(0.0,1.0).toFloat()
    val path=Path()
    for(r in scene.ribbons){
        val s=edge(r.start);val c1=edge(r.c1);val c2=edge(r.c2);val e=edge(r.end)
        path.reset();path.moveTo(s.x,s.y);path.cubicTo(c1.x,c1.y,c2.x,c2.y,e.x,e.y)
        val ink=colors[r.ink]
        drawPath(path,Brush.linearGradient(listOf(ink.copy(alpha=.02f),ink.copy(alpha=alpha(r.opacity)),ink.copy(alpha=.02f)),s,e),
            style=Stroke(r.width.dp.toPx(),cap=StrokeCap.Round,join=StrokeJoin.Round))
    }
    for(a in scene.layers){
        fun outline(scale:Double,z:Double):Path{
            path.reset()
            NativeMotionGeometry.vertices(a,scale,z).forEachIndexed{i,p->val q=offset(p);if(i==0)path.moveTo(q.x,q.y) else path.lineTo(q.x,q.y)}
            path.close();return path
        }
        val slot=a.ink.coerceIn(0.0,2.0);val lower=minOf(1,slot.toInt())
        val ink=plainMix(colors[lower],colors[lower+1],slot-lower)
        val op=(a.alpha*scene.opacity).coerceIn(0.0,1.0)
        if(a.face>.01)drawPath(outline(1.0,-5*a.face),colors[1].copy(alpha=alpha(op*.8*a.face)))
        val border=outline(1.0,0.0)
        drawPath(border,ink.copy(alpha=alpha(op*a.fill)))
        drawPath(border,ink.copy(alpha=alpha(op*a.stroke)),style=Stroke(scene.line.dp.toPx()))
        if(a.face>.01){
            drawPath(outline(.65,.2),colors[1].copy(alpha=alpha(op*a.face*.65)))
            drawPath(outline(.78,.3),colors[2].copy(alpha=alpha(op*a.face*.8)),style=Stroke(.7.dp.toPx()))
            drawPath(outline(.28,.4),colors[2].copy(alpha=alpha(op*a.face*.6)))
        }
    }
}
