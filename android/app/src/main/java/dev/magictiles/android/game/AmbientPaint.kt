package dev.magictiles.android.game

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.unit.dp
import kotlin.math.*

private fun Path.radial(x:Float,y:Float,r:Float,n:Int,a:Double,star:Boolean=false) {
    reset()
    for(i in 0 until n){
        val angle=a+2*PI*i/n;val radius=if(star && i%2!=0)r*.18f else r
        val u=x+cos(angle).toFloat()*radius;val v=y+sin(angle).toFloat()*radius
        if(i==0)moveTo(u,v)else lineTo(u,v)
    }
    close()
}
internal fun DrawScope.drawAmbientParticles(seed:AmbientSeed,preset:String,look:String,accent:Color,dn:Float,time:Double,pulse:Double) {
    val d=1.dp.toPx();val minimal=look=="Minimal"
    val ink=if(minimal)Color.Black else Color.White
    val p=Path()
    seed.paint(preset,minimal,(size.width/d).toDouble(),(size.height/d).toDouble(),time,dn.toDouble(),pulse,
        AmbientSink{k,xx,yy,rr,opacity,a,tint->
            val x=xx.toFloat()*d;val y=yy.toFloat()*d;val r=rr.toFloat()*d;val c=Offset(x,y);val alpha=opacity.toFloat()
            val color=if(tint)accent else ink
            when(k){
                0->drawCircle(color.copy(alpha=alpha),r,c)
                1,6->{
                    val halo=r*(if(k==1)2.7f else 4f)
                    val stops=if(k==1)listOf(color.copy(alpha=alpha*.55f),Color.Transparent) else listOf(color.copy(alpha=alpha*.7f),color.copy(alpha=alpha*.16f),Color.Transparent)
                    drawCircle(Brush.radialGradient(stops,c,halo),halo,c)
                    p.radial(x,y,r*(if(k==1)1.65f else 2f),8,0.0,true);drawPath(p,color.copy(alpha=alpha))
                }
                5->drawCircle(color.copy(alpha=alpha),r,c,style=Stroke(d))
                else->{p.radial(x,y,r,if(k==2)3 else if(k==3)4 else 6,a);drawPath(p,color.copy(alpha=alpha))}
            }
        })
}
internal fun DrawScope.ambientSilhouettes(seed:AmbientSeed,look:String,pulse:Double,t:Double,dn:Float,symbolPaint:android.graphics.Paint) {
    val w=size.width;val h=size.height;val unit=1.dp.toPx();val p=Path()
    if(look=="Minimal"){
        for(i in 0 until (7*dn).toInt()){
            val life=AmbientSeed.unit(seed.s(i,21)+t*.026)
            val c=Offset((w*seed.s(i,20)+sin(t*.14+i)*w*.12).toFloat(),(h*(1.1-life*1.25)).toFloat())
            val r=(w*(.20+seed.s(i,22)*.25)).toFloat()
            drawCircle(Brush.radialGradient(listOf(Color.Gray.copy(alpha=(.16*sin(life*PI)).toFloat()),Color.Transparent),c,r),r,c)
        };return
    }
    for(i in 0..4){
        val x=(i*w*.54-w*1.1+sin(t*.085)*w*.15).toFloat()
        p.reset();p.moveTo(x,0f);p.lineTo(x+w*.28f,0f);p.lineTo(x+w*1.48f,h);p.lineTo(x+w*1.20f,h);p.close()
        drawPath(p,if(i%2==0)Color.White.copy(alpha=.11f) else Color.Black.copy(alpha=.07f))
    }
    for(i in 0..4){
        val base=w*(.13+seed.s(i,5)*.22);val margin=base*1.06+4*unit
        val life=AmbientSeed.unit(seed.s(i,3)+t*(.012+seed.s(i,4)*.012))
        p.radial((w*seed.s(i,2)).toFloat(),(h+margin-life*(h+2*margin)).toFloat(),(base*(1+pulse*.055)).toFloat(),
            if(i==2)6 else if(i==4)5 else 4,PI/4+t*.035+i)
        drawPath(p,Color.White.copy(alpha=.027f));drawPath(p,Color.White.copy(alpha=.09f),style=Stroke(3*unit))
    }
    // Same three Unicode silhouettes as Swift; platform text rasterization is not claimed pixel-identical.
    symbolPaint.textSize=w*.13f
    val textMid=(symbolPaint.ascent()+symbolPaint.descent())*.5f
    val margin=w*.15f
    for(i in 0..2)drawContext.canvas.nativeCanvas.drawText(when(i){0->"◇";1->"♪";else->"☆"},
        (w*(.15+seed.s(i,24)*.70)).toFloat(),(-margin+AmbientSeed.unit(seed.s(i,25)+t*.012)*(h+2*margin)).toFloat()-textMid,symbolPaint)
}
