package dev.magictiles.android.game

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.unit.dp

internal fun boardHitColor(choice:String,quality:String,accent:Color)=when(choice) {
    "Theme"->accent
    "Blue"->Color(.22f,.64f,1f)
    "Green"->Color(.26f,.95f,.55f)
    "Violet"->Color(.76f,.46f,1f)
    "Gold"->Color(1f,.76f,.30f)
    "Judgment"->when(quality) {
        "PERFECT"->Color(0xFFFFCC00); "GREAT"->Color(.31f,.89f,.47f); "COOL"->Color(.52f,.86f,1f)
        "MISS"->Color(1f,.18f,.28f); else->accent
    }
    else->Color.White
}

internal fun DrawScope.drawBoardImpacts(log:BoardImpactLog,clock:Double,accent:Color,style:BoardImpactStyle,reduced:Boolean) {
    val flash=style.flashEnabled(reduced);val particles=style.sparksEnabled(reduced)
    if(!flash && !particles)return
    val unit=1.dp.toPx()
    log.forEachVisible(clock){fx,age->
        val center=Offset(size.width*fx.x.toFloat(),size.height*fx.y.toFloat())
        val t=age/.5;val fade=BoardImpactGeometry.fade(t).toFloat()
        val tint=boardHitColor(style.color,fx.label,accent)
        val clear=Color.Transparent
        val white=Color.White
        if(flash) {
            val left=RhythmBoardVisual.edge(size.width,fx.lane)
            val top=center.y-size.height*.16f;val bottom=center.y+size.height*.16f
            drawRect(Brush.verticalGradient(listOf(clear,tint.copy(alpha=fade*.25f),white.copy(alpha=fade*.42f),tint.copy(alpha=fade*.25f),clear),top,bottom),
                Offset(left,top),Size(RhythmBoardVisual.edge(size.width,fx.lane+1)-left,bottom-top))
        }
        if(particles) {
            val radius=BoardImpactGeometry.glow(t).toFloat()*unit
            drawCircle(Brush.radialGradient(listOf(white.copy(alpha=fade*.95f),tint.copy(alpha=fade*.6f),clear),center,radius),radius,center)
            drawRect(Brush.horizontalGradient(listOf(clear,tint.copy(alpha=fade),white.copy(alpha=fade),tint.copy(alpha=fade),clear),center.x-42*unit,center.x+42*unit),
                Offset(center.x-42*unit,center.y-3*unit),Size(84*unit,6*unit))
            drawCircle(white.copy(alpha=fade*.65f),BoardImpactGeometry.outerRing(t).toFloat()*unit,center,style=Stroke(unit))
            drawCircle(tint.copy(alpha=fade),BoardImpactGeometry.innerRing(t).toFloat()*unit,center,style=Stroke(2*(1-t).toFloat()*unit))
            val path=Path()
            BoardImpactGeometry.sparks(t){i,dx,dy,r,trailX,trailY->
                val x=center.x+dx.toFloat()*unit;val y=center.y+dy.toFloat()*unit;val s=r.toFloat()*unit
                path.reset();path.moveTo(x,y-s*3);path.lineTo(x+s,y);path.lineTo(x,y+s*3);path.lineTo(x-s,y);path.close()
                drawPath(path,(if(i%3==0)tint else white).copy(alpha=fade))
                if(i%2==0)drawLine(tint.copy(alpha=fade*.7f),Offset(x,y),Offset(x-trailX.toFloat()*unit,y-trailY.toFloat()*unit),1.5f*unit)
            }
            val shardFade=(1-age/.5).toFloat()
            BoardImpactGeometry.shards(age,fx.large){dx,dy,r->
                val x=center.x+dx.toFloat()*unit;val y=center.y+dy.toFloat()*unit;val s=r.toFloat()*unit
                path.reset();path.moveTo(x-s,y-s*.5f);path.lineTo(x+s,y-s);path.lineTo(x+s*.5f,y+s*1.3f);path.close()
                drawPath(path,tint.copy(alpha=shardFade*.85f))
                drawPath(path,white.copy(alpha=shardFade),style=Stroke(.8f*unit))
            }
        }
    }
}
