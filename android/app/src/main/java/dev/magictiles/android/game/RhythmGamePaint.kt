package dev.magictiles.android.game

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import dev.magictiles.android.settings.tr
import kotlin.math.*

/** Values are render-only. The touch target and gameplay clock remain at the existing .72 hit center. */
internal object RhythmBoardVisual {
    const val bandCenter=.52f
    const val bandHeight=64f
    const val startX=.375f
    const val startY=.66f
    const val startHeight=.225f
    fun edge(width:Float,lane:Int)=(width*lane/4f).roundToInt().toFloat()
    fun holdRing(bottom:Float,height:Float,dp:Float)=bottom-min(22*dp,height*.14f)
    fun checkpoint(index:Int)=index/5.0
}
internal fun DrawScope.drawRhythmBoard(run:GameRun,palette:GamePalette,style:String,showNotes:Boolean,
                                     impactStyle:BoardImpactStyle,reduceImpacts:Boolean){
    val width=size.width;val height=size.height;val unit=1.dp.toPx()
    val bandY=height*RhythmBoardVisual.bandCenter-32.dp.toPx()
    val bandH=RhythmBoardVisual.bandHeight.dp.toPx()
    drawRect(Brush.verticalGradient(listOf(Color.Transparent,Color.White.copy(alpha=.06f),Color.White.copy(alpha=.48f),Color.White.copy(alpha=.06f),Color.Transparent),bandY,bandY+bandH),Offset(0f,bandY),Size(width,bandH))
    if(showNotes)for(tile in run.visible()){
        val begin=RhythmBoardVisual.edge(width,tile.lane);val end=RhythmBoardVisual.edge(width,tile.lane+1)
        val top=tile.top(run.clock).toFloat()*height;val bottom=tile.bottom(run.clock).toFloat()*height
        if(bottom<0f||top>height||bottom<=top)continue
        val h=bottom-top;val lane=end-begin;val center=(begin+end)/2
        val rect=Size(lane,h)
        if(tile.id==run.failedNote){drawRect(Color(.93f,.10f,.29f),Offset(begin,top),rect);continue}
        val held=run.held(tile.id)
        if(tile.bends.size>=2){
            fun pt(f:Double)=Offset(center+lane*((tile.x(f)*4)-(tile.lane+.5)).toFloat(),bottom-h*f.toFloat())
            val points=tile.bends.indices.map{pt(it.toDouble()/tile.bends.lastIndex)}
            val outline=Path().apply{
                points.forEachIndexed{i,p->if(i==0)moveTo(p.x-lane/2,p.y) else lineTo(p.x-lane/2,p.y)}
                points.asReversed().forEach{lineTo(it.x+lane/2,it.y)};close()
            }
            clipPath(outline){
                val pink=palette.slide.first();val purple=palette.slide.last()
                drawRect(Brush.verticalGradient(listOf(pink,purple,pink,purple),top,bottom))
                if(held!=null){
                    val q=pt(held)
                    if(bottom>q.y)drawRect(Brush.verticalGradient(palette.slideFill,q.y,bottom),Offset(0f,q.y),Size(width,bottom-q.y))
                    drawCircle(Brush.radialGradient(listOf(Color.White,palette.slideFill.first().copy(alpha=.7f),Color.Transparent),q,36*unit),36*unit,q)
                }
                val trace=Path().apply{points.forEachIndexed{i,p->if(i==0)moveTo(p.x,p.y) else lineTo(p.x,p.y)}}
                drawPath(trace,Color.White.copy(alpha=.7f),style=Stroke(1.6f*unit))
                for(i in 1..4){
                    val f=RhythmBoardVisual.checkpoint(i);val q=pt(f);val next=pt(min(1.0,f+.02));val a=atan2(next.y-q.y,next.x-q.x)+PI.toFloat()/2
                    fun rot(x:Float,y:Float)=Offset(q.x+(x*cos(a)-y*sin(a))*unit,q.y+(x*sin(a)+y*cos(a))*unit)
                    val path=Path().apply{val p=rot(-7f,6f);val v=rot(0f,-6f);val p2=rot(7f,6f);moveTo(p.x,p.y);lineTo(v.x,v.y);lineTo(p2.x,p2.y)}
                    val passed=held!=null&&held>=f
                    if(passed)drawPath(path,palette.slideFill.first().copy(alpha=.7f),style=Stroke(7*unit))
                    drawPath(path,Color.White.copy(alpha=if(passed)1f else .8f),style=Stroke((if(passed)3 else 2)*unit))
                }
            }
            continue
        }
        val stops=if(tile.hold>0)palette.longTile else palette.tile
        drawRect(Brush.verticalGradient(stops,top,bottom),Offset(begin,top),rect)
        if(style=="Neon"||style=="Glass")drawRect(if(style=="Neon")palette.accent else Color.White.copy(alpha=.8f),Offset(begin+unit,top+unit),Size((lane-2*unit).coerceAtLeast(0f),(h-2*unit).coerceAtLeast(0f)),style=Stroke(2*unit))
        drawRect(Color.White.copy(alpha=.16f),Offset(begin,top),Size(lane,1.5f*unit))
        if(tile.hold<=0)continue
        val ring=RhythmBoardVisual.holdRing(bottom,h,unit);val railTop=top+12*unit
        val white=Color.White.copy(alpha=.88f)
        drawRoundRect(white,Offset(center-2*unit,railTop),Size(4*unit,max(unit,ring-railTop)),CornerRadius(2*unit))
        drawCircle(white,15*unit,Offset(center,ring),style=Stroke(2*unit))
        if(held!=null&&held>0){
            val y=bottom-h*held.toFloat();if(y>=bottom)continue
            val cap=min(lane/2,min(bottom-y,y-top)).coerceAtLeast(0f)
            val fill=Path().apply{
                moveTo(begin,bottom);lineTo(begin,y+cap);quadraticTo(begin,y,center,y);quadraticTo(end,y,end,y+cap);lineTo(end,bottom);close()
            }
            drawPath(fill,Brush.verticalGradient(palette.hold,y,bottom))
            clipPath(fill){
                val aqua=palette.hold.first();val capTop=y-8*unit;val capBottom=y+8*unit
                drawRect(Brush.verticalGradient(listOf(Color.Transparent,Color.White.copy(alpha=.94f),aqua,Color.Transparent),capTop,capBottom),Offset(begin,capTop),Size(lane,capBottom-capTop))
                val pos=Offset(center,y);val r=min(lane*.52f,42*unit)
                if(r>0f)drawCircle(Brush.radialGradient(listOf(Color.White.copy(alpha=.95f),aqua.copy(alpha=.65f),Color.Transparent),pos,r),r,pos)
            }
        }
    }
    // Native/TileBoard.swift: impacts overlay notes; one-physical-pixel lane dividers go last.
    if(showNotes) drawBoardImpacts(run.boardImpacts,run.clock,palette.accent,impactStyle,reduceImpacts)
    for(i in 1..3) drawRect(Color.White.copy(alpha=.55f),Offset(RhythmBoardVisual.edge(width,i)-.5f,0f),Size(1f,height))
}
@Composable internal fun RhythmReadyTile(title:String,enabled:Boolean,onBegin:()->Unit){
    BoxWithConstraints(Modifier.fillMaxSize()){
        val w=maxWidth;val h=maxHeight
        // The title + gap are centered with the black tile as one group, just like the iOS VStack.
        Column(Modifier.width(w*.7f).height(h*RhythmBoardVisual.startHeight+52.dp)
            .offset(x=w*(RhythmBoardVisual.startX-.35f),y=h*(RhythmBoardVisual.startY-RhythmBoardVisual.startHeight/2)-26.dp),
            horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.Center){
            Text(title,color=Color.White,fontWeight=FontWeight.Bold,fontSize=17.sp,lineHeight=19.sp,maxLines=2,overflow=TextOverflow.Ellipsis)
            Spacer(Modifier.height(10.dp))
            Box(Modifier.width(w/4-1.dp).height(h*RhythmBoardVisual.startHeight).background(Color.Black)
                .rhythmTap(enabled,tr("Start"),onClick=onBegin),contentAlignment=Alignment.Center){
                Text("НАЧАТЬ",color=Color.White,fontSize=15.sp,fontWeight=FontWeight.W800)
            }
        }
    }
}
@Composable internal fun RhythmBoardControl(pause:Boolean,spectrum:Boolean,modifier:Modifier,onClick:()->Unit){
    Box(modifier.size(44.dp).rhythmTap(label=tr(if(pause)"Pause" else "Exit"),onClick=onClick),contentAlignment=Alignment.Center){
        Canvas(Modifier.size(32.dp).background(Color.Black.copy(alpha=if(spectrum).20f else .13f),CircleShape)){
            val p=1.dp.toPx();val x=center.x;val y=center.y
            if(pause){drawRect(Color.White,Offset(x-6*p,y-7*p),Size(4*p,14*p));drawRect(Color.White,Offset(x+2*p,y-7*p),Size(4*p,14*p))}
            else {drawLine(Color.White,Offset(x-6*p,y-6*p),Offset(x+6*p,y+6*p),2*p,StrokeCap.Square);drawLine(Color.White,Offset(x+6*p,y-6*p),Offset(x-6*p,y+6*p),2*p,StrokeCap.Square)}
        }
    }
}
@Composable internal fun RhythmGoldenRail(progress:Double,earned:Int= floor(progress*6+1e-8).toInt()){
    val reduced=rhythmReduced();var now by remember{mutableLongStateOf(0L)}
    val previous=remember{IntArray(1){earned}}
    val impacts=remember{LongArray(6)}
    LaunchedEffect(earned,reduced){
        val old=previous[0];previous[0]=earned
        if(earned<old)impacts.fill(0)
        if(reduced||earned<=old)return@LaunchedEffect
        // Local drawing clock only; not used by GameRun, audio playback, or timing/rating.
        withFrameNanos{time->now=time;for(i in old.coerceIn(0,6) until earned.coerceIn(0,6))impacts[i]=time}
        val end=now+1_150_000_000L
        while(now<end)withFrameNanos{now=it}
    }
    val star=listOf(0f to -16f,5f to -5f,16f to -4f,8f to 3f,10f to 15f,0f to 9f,-10f to 15f,-8f to 3f,-16f to -4f,-5f to -5f)
    val crown=listOf(-16f to -12f,-7f to -4f,0f to -16f,7f to -4f,16f to -12f,11f to 12f,-11f to 12f)
    Canvas(Modifier.fillMaxWidth().height(26.dp).semantics{contentDescription="${earned.coerceIn(0,3)} stars, ${(earned-3).coerceIn(0,3)} crowns"}){
        val p=1.dp.toPx();val left=12*p;val length=(size.width-24*p).coerceAtLeast(1f);val y=13*p
        val gold=Color(1f,.83f,.36f);val pale=Color(1f,.96f,.77f);val dark=Color(.83f,.57f,.12f)
        drawRect(Color.White.copy(alpha=.5f),Offset(left,y-p),Size(length,2*p))
        drawRect(gold,Offset(left,y-p),Size(length*progress.coerceIn(0.0,1.0).toFloat(),2*p));drawCircle(gold,3.5f*p,Offset(left,y))
        for(i in 0..5){
            val x=left+length*(i+1)/6;val active=i<earned;var dy=0f;var sx=1f;var sy=1f;var alpha=1f;var flash=0f
            val t=if(reduced||impacts[i]==0L)2f else ((now-impacts[i])*1e-9f).coerceAtLeast(0f)
            if(active && t<.22f){val u=t/.22f;dy=-90*p*(1-u*u*u);sx=.72f+.28f*u;sy=.8f+.35f*u;alpha=(u*6).coerceIn(0f,1f)}
            else if(active&&t<1.15f){val q=t-.22f;val k=exp(-q*10.5f);val wave=cos(q*29f);dy=-max(0f,sin(q*24f))*17*p*k;sx=1+.32f*k*wave;sy=1-.28f*k*wave;flash=exp(-q*22f)*.9f
                if(q<.29f){val r=(12+67*(1-(1-q/.29f).pow(3)))*p;val glow=(1-q/.29f).pow(2)*.7f
                    drawCircle(Brush.radialGradient(listOf(pale.copy(alpha=glow),gold.copy(alpha=glow*.55f),Color.Transparent),Offset(x,y),r),r,Offset(x,y))}}
            val mark=if(i<3)star else crown
            val path=Path().apply{mark.forEachIndexed{j,(a,b)->val vx=x+a*.70f*p*sx;val vy=y+dy+b*.70f*p*sy;if(j==0)moveTo(vx,vy)else lineTo(vx,vy)};close()}
            if(active){drawPath(path,Brush.linearGradient(listOf(pale,gold,dark),Offset(x-14*p,y+dy-16*p),Offset(x+12*p,y+dy+16*p)),alpha=alpha)
                if(flash>0f)drawPath(path,Color(1f,.98f,.88f).copy(alpha=flash))
                drawPath(path,pale.copy(alpha=alpha),style=Stroke(1.2f*.70f*p))}
            else {drawPath(path,Color(.20f,.25f,.30f,.65f));drawPath(path,Color.White.copy(alpha=.62f),style=Stroke(1.25f*.70f*p))}
            if(i>=3)drawLine(if(active)gold.copy(alpha=alpha)else Color.White.copy(alpha=.62f),Offset(x-7.7f*p*sx,y+dy+11.2f*p*sy),Offset(x+7.7f*p*sx,y+dy+11.2f*p*sy),1.26f*p)
        }
    }
}
