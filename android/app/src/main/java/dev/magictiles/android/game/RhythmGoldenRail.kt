package dev.magictiles.android.game

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.layout.Spacer
import dev.magictiles.android.settings.tr
import kotlin.math.PI
import kotlin.math.floor

private val bloomPalette=listOf(railWhiteGold,railPale,railGold,railDark)
private fun degrees(radians:Double)=(radians*180/PI).toFloat()

private class RailCanvas(scope:DrawScope,private val p:Float,private val path:Path):DrawScope by scope,GoldenRailInk {
    private fun pt(x:Double,y:Double)=Offset(x.toFloat()*p,y.toFloat()*p)
    private fun f(x:Double)=x.toFloat()*p
    private fun a(x:Double)=x.toFloat().coerceIn(0f,1f)
    private fun Color.invisible()=copy(alpha=0f)
    private fun quad(x1:Double,y1:Double,x2:Double,y2:Double,x3:Double,y3:Double,x4:Double,y4:Double){
        path.reset()
        path.moveTo(f(x1),f(y1))
        path.lineTo(f(x2),f(y2))
        path.lineTo(f(x3),f(y3))
        path.lineTo(f(x4),f(y4))
        path.close()
    }

    override fun medal(x:Double,y:Double,index:Int,active:Boolean,sx:Double,sy:Double,alpha:Double,angle:Double,flash:Double){
        if(alpha>0)drawGoldenRailMark(index>3,active,f(x),f(y),p,sx.toFloat(),sy.toFloat(),a(alpha),degrees(angle),a(flash))
    }
    override fun glow(x:Double,y:Double,radius:Double,alpha:Double){
        val center=pt(x,y)
        val r=f(radius)
        drawCircle(Brush.radialGradient(listOf(railWhiteGold.copy(alpha=a(alpha)),railGold.copy(alpha=a(alpha*.55)),railGold.invisible()),center,r),r,center)
    }
    override fun ray(x:Double,y:Double,angle:Double,reach:Double,halfWidth:Double,alpha:Double){
        if(alpha<=0)return
        val tx=f(x)
        val ty=f(y)
        val opacity=a(alpha)
        quad(9.0,0.0,reach*.48,halfWidth,reach,0.0,reach*.48,-halfWidth)
        val shape=path
        val brush=Brush.linearGradient(listOf(railPale.invisible(),railWhiteGold,railGold,railGold.invisible()),
            pt(9.0,0.0),pt(reach,0.0))
        withTransform({translate(tx,ty);rotate(degrees(angle),Offset.Zero)}){
            drawPath(shape,brush,alpha=opacity)
        }
    }
    override fun sweep(x:Double,y:Double,alpha:Double){
        drawRect(Brush.linearGradient(listOf(railPale.invisible(),railPale.copy(alpha=a(alpha)),railPale.invisible()),pt(x-38,y),pt(x+38,y)),
            pt(x-38,y-1.6),Size(f(76.0),f(3.2)))
    }
    override fun tail(x:Double,y:Double,startX:Double,startY:Double,radius:Double,alpha:Double,ink:Int){
        val color=bloomPalette[ink]
        val end=pt(x,y)
        val start=pt(startX,startY)
        drawLine(Brush.linearGradient(listOf(color.invisible(),color),start,end),start,end,f(radius+.3),StrokeCap.Round,alpha=a(alpha))
        drawCircle(color.copy(alpha=a(alpha)),f(radius*.75),end)
    }
    override fun sparkle(x:Double,y:Double,radius:Double,alpha:Double,angle:Double,ink:Int){
        if(radius<=0||alpha<=0)return
        val r=f(radius)
        val u=r*.19f
        val w=r*.67f
        val tx=f(x)
        val ty=f(y)
        val opacity=a(alpha)
        path.reset()
        path.moveTo(0f,-r)
        path.lineTo(u,-u);path.lineTo(w,0f);path.lineTo(u,u)
        path.lineTo(0f,r);path.lineTo(-u,u);path.lineTo(-w,0f);path.lineTo(-u,-u)
        path.close()
        val shape=path
        withTransform({translate(tx,ty);rotate(degrees(angle),Offset.Zero)}){
            drawPath(shape,bloomPalette[ink],alpha=opacity)
        }
    }
    override fun fall(x:Double,y:Double,alpha:Double){
        if(alpha<=0)return
        path.reset()
        path.moveTo(f(x),f(y-52))
        path.lineTo(f(x+2),f(y-9))
        path.lineTo(f(x-2),f(y-9))
        path.close()
        drawPath(path,Brush.linearGradient(listOf(railPale.invisible(),railPale),pt(x,y-52),pt(x,y-9)),alpha=a(alpha))
    }
}

@Composable
internal fun RhythmGoldenRail(progress:Double,live:Boolean,modifier:Modifier=Modifier){
    val reduced=rhythmReduced()
    val quiet=reduced || !live
    val earned=floor(progress*6+1e-8).toInt().coerceIn(0,6)
    val timeline=remember{GoldenRailTimeline(earned)}
    val clock=remember{mutableLongStateOf(0L)}
    LaunchedEffect(earned,quiet){
        if(quiet || (!timeline.requiresFrame(earned,false) && !timeline.hasMotion(clock.longValue))){
            timeline.update(earned,clock.longValue,quiet)
        }else do {
            // Frame time stays UI-local; no inputs go back to chart/playback.
            withFrameNanos{now->
                timeline.update(earned,now,quiet)
                clock.longValue=now
            }
        }while(timeline.hasMotion(clock.longValue))
    }
    val description="${earned.coerceIn(0,3)} ${tr("STARS")}, ${(earned-3).coerceIn(0,3)} ${tr("CROWNS")}"
    val progressForDraw=rememberUpdatedState(progress)
    val quietForDraw=rememberUpdatedState(quiet)
    val earnedForDraw=rememberUpdatedState(earned)
    val canvas=remember(timeline,clock){Modifier.drawWithCache {
        val path=Path()
        val p=1.dp.toPx()
        val width=(size.width/p-24).toDouble().coerceAtLeast(1.0)
        val extent=(width*p).toFloat()
        val x=12*p
        val y=13*p // Swift: 109pt Canvas baseline less 96pt overlay offset.
        onDrawBehind{
            val now=clock.longValue // invalidates drawing only, never layout/recomposition
            drawRect(Color.White.copy(alpha=.5f),Offset(x,y-p),Size(extent,2*p))
            drawRect(railGold,Offset(x,y-p),Size(extent*progressForDraw.value.coerceIn(0.0,1.0).toFloat(),2*p))
            drawCircle(railGold,3.5f*p,Offset(x,y))
            val visible=earnedForDraw.value
            GoldenRailMotion.frame(RailCanvas(this,p,path),12.0,width,13.0,visible,quietForDraw.value){timeline.age(it,now,visible)}
        }
    }}
    Spacer(modifier.fillMaxWidth().height(26.dp).semantics{contentDescription=description}.then(canvas))
}
