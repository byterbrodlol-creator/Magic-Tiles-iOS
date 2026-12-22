package dev.magictiles.android.game

import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.unit.dp
import kotlin.math.*

internal fun DrawScope.drawScoreHudFx(event:BoardImpact?,clock:Double,rate:Double,particles:Float,accent:Color,reduced:Boolean) {
    val hit=event ?: return
    val fx=ScoreHudGeometry.frame(clock-hit.time,rate,particles.toDouble(),hit.large,reduced) ?: return
    val d=1.dp.toPx();val center=Offset(size.width/2,ScoreHudGeometry.centerY.toFloat()*d);val r=fx.radius.toFloat()*d
    val fade=fx.fade.toFloat();val tint=boardHitColor("Judgment",hit.label,accent)
    drawCircle(Brush.radialGradient(listOf(Color.White.copy(alpha=fade*.52f),tint.copy(alpha=fade*.22f),Color.Transparent),center,r),r,center)
    val part=Path()
    ScoreHudGeometry.shapes(fx){kind,px,py,pr->
        val x=center.x+px.toFloat()*d;val y=center.y+py.toFloat()*d;val s=pr.toFloat()*d
        part.reset()
        when(kind){
            0->{for(j in 0..7){
                val a=j*PI/4;val rr=if(j%2==0)s*1.6f else s*.35f
                val dx=x+cos(a).toFloat()*rr;val dy=y+sin(a).toFloat()*rr
                if(j==0)part.moveTo(dx,dy) else part.lineTo(dx,dy)
            };part.close()}
            1->part.addOval(Rect(x-s*.65f,y-s*.65f,x+s*.65f,y+s*.65f))
            2->{part.moveTo(x,y-s*1.7f);part.lineTo(x+s,y);part.lineTo(x,y+s*1.7f);part.lineTo(x-s,y);part.close()}
            3->{part.moveTo(x-s,y+s);part.lineTo(x,y-s*1.5f);part.lineTo(x+s,y+s);part.close()}
            4->part.addRoundRect(RoundRect(Rect(x-s*.45f,y-s,x+s*.45f,y+s),CornerRadius(s*.25f)))
        }
        if(kind==1||kind==3)drawPath(part,tint.copy(alpha=fade*.9f),style=Stroke(1.1f*d))
        else {
            drawPath(part,tint.copy(alpha=fade*.72f))
            if(hit.large)drawPath(part,Color.White.copy(alpha=fade*.7f),style=Stroke(.7f*d))
        }
    }
    val start=center.x-108*d;val end=center.x+108*d
    drawRect(Brush.horizontalGradient(listOf(Color.Transparent,tint.copy(alpha=fade),Color.White.copy(alpha=fade),tint.copy(alpha=fade),Color.Transparent),start,end),
        Offset(start,center.y+12*d),Size(216*d,4*d))
}

/** TileBackdrop glow beneath the board. It is intentionally not the HUD or contact effect. */
internal fun DrawScope.drawBoardBackdropBloom(event:BoardImpact?,time:Double,accent:Color,style:BoardImpactStyle,reduced:Boolean) {
    if(!style.flashEnabled(reduced)||event==null)return
    val f=ScoreHudGeometry.bloom(time-event.time) ?: return
    val center=Offset(size.width*(event.lane+.5f)/4,size.height*event.y.toFloat())
    val r=size.width*f.radiusRatio.toFloat();if(r<=0f)return
    val tint=boardHitColor(style.color,event.label,accent);val fade=f.fade.toFloat()
    drawCircle(Brush.radialGradient(listOf(Color.White.copy(alpha=fade*.35f),tint.copy(alpha=fade*.17f),Color.Transparent),center,r),r,center)
}
