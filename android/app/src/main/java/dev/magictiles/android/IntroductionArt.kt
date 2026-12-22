package dev.magictiles.android

import android.database.ContentObserver
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import dev.magictiles.android.game.RhythmSlant
import dev.magictiles.android.game.RhythmSpectrum
import dev.magictiles.android.game.rhythmTap
import dev.magictiles.android.settings.tr
import kotlin.math.*

@Composable internal fun introReducedMotion():Boolean {
    val context=LocalContext.current
    val resolver=context.contentResolver
    fun reduced()=Settings.Global.getFloat(resolver,Settings.Global.ANIMATOR_DURATION_SCALE,1f)<=0f
    var value by remember(resolver){mutableStateOf(reduced())}
    DisposableEffect(resolver){
        val observer=object:ContentObserver(Handler(Looper.getMainLooper())){
            override fun onChange(selfChange:Boolean){value=reduced()}
        }
        resolver.registerContentObserver(Settings.Global.getUriFor(Settings.Global.ANIMATOR_DURATION_SCALE),false,observer)
        value=reduced()
        onDispose{resolver.unregisterContentObserver(observer)}
    }
    return value
}

internal enum class IntroGlyph{ Music,Person,Wave,Palette,Check,Left,Right,Globe }
@Composable internal fun IntroIcon(glyph:IntroGlyph,color:Color,extent:Dp){
    Canvas(Modifier.size(extent)){
        val factor=size.minDimension/24f
        scale(factor,factor,pivot=Offset.Zero){
            fun strokePath(path:Path,width:Float=1.6f)=drawPath(path,color,style=Stroke(width,cap=StrokeCap.Round,join=StrokeJoin.Round))
            fun line(vararg points:Float,width:Float=1.65f){
                val p=Path().apply{moveTo(points[0],points[1]);for(i in 2 until points.size step 2)lineTo(points[i],points[i+1])}
                strokePath(p,width)
            }
            when(glyph){
                IntroGlyph.Music->{
                    val p=Path().apply{moveTo(13.2f,3.8f);lineTo(21f,2.1f);lineTo(21f,6.1f);lineTo(14.4f,7.5f)
                        lineTo(14.4f,17.4f); cubicTo(14.4f,21.1f,11.6f,22.4f,9f,22.1f);cubicTo(5.3f,21.8f,5.6f,18.3f,8.1f,16.9f)
                        cubicTo(9.6f,16.1f,11.2f,15.9f,13.2f,15.6f); close()}
                    drawPath(p,color)
                }
                IntroGlyph.Person->{
                    drawCircle(color,9.5f,Offset(12f,12f),style=Stroke(1.45f))
                    drawCircle(color,2.9f,Offset(12f,9f),style=Stroke(1.45f))
                    strokePath(Path().apply{moveTo(5.8f,18.3f);cubicTo(7.5f,13.1f,16.5f,13.1f,18.2f,18.3f)},1.4f)
                }
                IntroGlyph.Wave->line(1f,12f,5f,12f,7.4f,8f,10f,17f,12.7f,3.7f,15.2f,20.2f,17.5f,10f,19f,12f,23f,12f)
                IntroGlyph.Palette->{
                    strokePath(Path().apply{moveTo(12f,2.5f);cubicTo(6f,2.5f,2.5f,7.2f,2.5f,13f);cubicTo(2.5f,18.8f,6.7f,21.5f,11.7f,21.5f)
                        cubicTo(14.8f,21.5f,15.1f,19.5f,14.4f,17.9f);cubicTo(13.6f,16.2f,13.4f,14.8f,16.7f,14.8f)
                        cubicTo(20.3f,14.8f,21.5f,12.2f,21.5f,9.8f);cubicTo(21.5f,5.6f,17f,2.5f,12f,2.5f);close()})
                    listOf(7f to 12f,9.1f to 7.6f,14.1f to 6.7f,17.4f to 10f).forEach{(x,y)->drawCircle(color,1.35f,Offset(x,y))}
                }
                IntroGlyph.Check->line(3.2f,12.6f,8.9f,18.4f,20.6f,4.7f,width=1.8f)
                IntroGlyph.Left->{line(20f,12f,4f,12f);line(10.9f,5f,4f,12f,10.9f,19f)}
                IntroGlyph.Right->{line(4f,12f,20f,12f);line(13.1f,5f,20f,12f,13.1f,19f)}
                IntroGlyph.Globe->{
                    drawCircle(color,9.5f,Offset(12f,12f),style=Stroke(1.45f))
                    drawOval(color,Offset(7.6f,2.5f),Size(8.8f,19f),style=Stroke(1.3f))
                    line(3f,12f,21f,12f,width=1.2f)
                    strokePath(Path().apply{moveTo(4.5f,6.7f);quadraticTo(12f,9.8f,19.5f,6.7f)},1.1f)
                    strokePath(Path().apply{moveTo(4.5f,17.3f);quadraticTo(12f,14.2f,19.5f,17.3f)},1.1f)
                }
            }
        }
    }
}

@Composable internal fun IntroEmblem(icon:IntroGlyph,accent:Color){
    val shape=RhythmSlant(.22f,.22f)
    Box(Modifier.fillMaxWidth().height(148.dp).testTag("intro.emblem").clearAndSetSemantics{}.background(RhythmSpectrum.mix(RhythmSpectrum.Base,accent,.06f)),
        contentAlignment=Alignment.Center){
        Box(Modifier.size(176.dp,126.dp).background(accent.copy(alpha=.12f),shape))
        Box(Modifier.size(140.dp,100.dp).border(1.dp,accent.copy(alpha=.35f),shape))
        IntroIcon(icon,accent,48.dp)
    }
}

@Composable internal fun IntroTips(on:Boolean,accent:Color,reduced:Boolean,detail:Boolean=true,change:()->Unit){
    val x by animateDpAsState(if(on)23.dp else 4.dp,if(reduced)snap() else spring(.70f,RhythmSpectrum.stiffness(.26)),label="Tips marker")
    val state=tr(if(on)"On" else "Off")
    Row(Modifier.fillMaxWidth().testTag("intro.tips").semantics{stateDescription=state;selected=on}.toggleable(
        value=on,interactionSource=remember{androidx.compose.foundation.interaction.MutableInteractionSource()},indication=null,role=Role.Switch){change()}
        .background(RhythmSpectrum.Surface).padding(12.dp).heightIn(min=44.dp),
        horizontalArrangement=Arrangement.spacedBy(10.dp),verticalAlignment=Alignment.CenterVertically){
        Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(6.dp)){
            IntroText(tr("onboard.quick"),17,FontWeight.SemiBold)
            if(detail)IntroText(tr("onboard.quick.detail"),12,color=Color.White.copy(alpha=.62f))
        }
        Box(Modifier.size(42.dp,23.dp).background(if(on)accent else RhythmSpectrum.Base)
            .border(1.dp,if(on)accent else Color.White.copy(alpha=.2f)),contentAlignment=Alignment.CenterStart){
            Box(Modifier.offset(x=x).size(15.dp).background(if(on)RhythmSpectrum.ink(accent) else Color.White.copy(alpha=.65f)))
        }
    }
}

@Composable internal fun IntroLanguages(language:String,accent:Color,enabled:Boolean,reduced:Boolean,select:(String)->Unit){
    val langs=listOf("system","ru","en");val heights=remember{mutableStateMapOf<String,Int>()}
    val index=langs.indexOf(language).coerceAtLeast(0)
    val d=LocalDensity.current
    val top=with(d){langs.take(index).sumOf{heights[it] ?: 56.dp.roundToPx()}.toDp()}+6.dp*index
    val height=with(d){(heights[langs[index]] ?: 56.dp.roundToPx()).toDp()}
    val movement=if(reduced)snap<Dp>() else spring(.73f,RhythmSpectrum.stiffness(.31))
    val y by animateDpAsState(top,movement,label="Language selection y")
    val h by animateDpAsState(height,movement,label="Language selection height")
    Box(Modifier.fillMaxWidth()){
        Column(verticalArrangement=Arrangement.spacedBy(6.dp)){
            langs.forEach{id->
                val active=language==id;val label=when(id){"system"->tr("System default");"ru"->"Русский";else->"English"}
                Row(Modifier.fillMaxWidth().onSizeChanged{heights[id]=it.height}.testTag("intro.lang."+id)
                    .semantics{selected=active}.rhythmTap(enabled){select(id)}.background(RhythmSpectrum.Surface).heightIn(min=56.dp).padding(10.dp),
                    verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)){
                    val ink=if(active)RhythmSpectrum.ink(accent) else Color.White.copy(alpha=.62f)
                    Box(Modifier.size(36.dp).background(if(active)accent else RhythmSpectrum.Base),contentAlignment=Alignment.Center){
                        if(id=="system")IntroIcon(IntroGlyph.Globe,ink,18.dp) else IntroText(id.uppercase(),12,FontWeight.Bold,ink)
                    }
                    Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(4.dp)){
                        IntroText(label,15,FontWeight.Bold,if(active)accent else Color.White)
                        if(id=="system")IntroText(tr("onboard.system.detail"),11,color=Color.White.copy(alpha=.62f))
                    }
                    if(active)IntroIcon(IntroGlyph.Check,accent,17.dp)
                }
            }
        }
        Box(Modifier.offset(y=y).fillMaxWidth().height(h).border(1.5.dp,accent))
    }
}
private val land = listOf(
    listOf(-168 to 66,-145 to 70,-120 to 72,-95 to 77,-65 to 64,-60 to 48,-80 to 27,-98 to 18,-116 to 30,-124 to 45,-148 to 59,-168 to 66),
    listOf(-82 to 10,-65 to 11,-48 to 1,-35 to -7,-48 to -25,-57 to -38,-70 to -55,-76 to -31,-81 to -8,-82 to 10),
    listOf(-12 to 36,-9 to 47,10 to 60,28 to 71,60 to 73,100 to 77,142 to 67,174 to 63,157 to 48,140 to 35,122 to 20,108 to 9,100 to 20,80 to 8,66 to 23,48 to 30,35 to 43,18 to 39,-12 to 36),
    listOf(-17 to 32,5 to 37,30 to 31,45 to 12,39 to -16,28 to -34,12 to -34,0 to -12,-12 to 6,-17 to 32),
    listOf(112 to -11,137 to -12,153 to -24,151 to -39,126 to -36,113 to -24,112 to -11),
    listOf(-55 to 60,-30 to 68,-25 to 80,-50 to 83,-65 to 75,-55 to 60),
    listOf(47 to -13,50 to -17,45 to -26,43 to -18,47 to -13)
)

private val grid= (-60..60 step 30).map{lat->(0..360 step 3).map{lon->lon.toDouble() to lat.toDouble()}}+
    (0 until 360 step 30).map{lon->(-90..90 step 3).map{lat->lon.toDouble() to lat.toDouble()}}
private val coasts=land.map{edge->edge.zipWithNext().flatMap{(a,b)->
    val dx=(b.first-a.first).toDouble();val dy=(b.second-a.second).toDouble()
    val n=ceil(hypot(dx,dy)/2).toInt().coerceAtLeast(1)
    (0..n).map{i-> val t=i.toDouble()/n; (a.first+dx*t) to (a.second+dy*t)}
}}
private class GlobePoint(lon:Double,lat:Double){
    val x=sin(Math.toRadians(lon))*cos(Math.toRadians(lat))
    val y=sin(Math.toRadians(lat))
    val z=cos(Math.toRadians(lon))*cos(Math.toRadians(lat))
}
private fun List<List<Pair<Double,Double>>>.projectable()=map{it.map{(lon,lat)->GlobePoint(lon,lat)}}
private val globeLines=grid.projectable()
private val globeShores=coasts.projectable()

@Composable internal fun IntroGlobe(accent:Color,confirmation:Float,reduced:Boolean){
    val russian=LocalConfiguration.current.locales[0].language=="ru"
    val active=LocalWindowInfo.current.isWindowFocused
    val phase=remember{mutableDoubleStateOf(.5)}
    LaunchedEffect(active,reduced){
        if(reduced){phase.doubleValue=.5;return@LaunchedEffect}
        if(!active)return@LaunchedEffect
        var last=-1L
        while(true)withInfiniteAnimationFrameNanos{time->
            if(last<0 || time-last>=32_000_000L){
                // Match the source clock relative to 2001-01-01. Pause when not visible.
                phase.doubleValue=((System.currentTimeMillis()-978307200000L)%26400L)/26400.0*2*PI
                last=time
            }
        }
    }
    Box(Modifier.fillMaxWidth().height(188.dp).clipToBounds().clearAndSetSemantics{}.background(RhythmSpectrum.mix(RhythmSpectrum.Base,accent,.065f))){
        Canvas(Modifier.fillMaxSize()){
            val radius=size.minDimension*.355f
            val r=(radius-1.dp.toPx()).coerceAtLeast(0f);val color=accent.copy(alpha=.23f*(1-confirmation))
            for(i in -5..20){val x=32.dp.toPx()*i;drawLine(Color.White.copy(alpha=.055f),Offset(x,size.height),Offset(x+size.height*.55f,0f),.5.dp.toPx())}
            drawCircle(color,radius*1.14f*(1+confirmation*1.05f),style=Stroke(1.dp.toPx()))
            drawCircle(color,radius*1.24f*(1+confirmation*1.05f),style=Stroke(1.dp.toPx(),pathEffect=PathEffect.dashPathEffect(floatArrayOf(2.dp.toPx(),4.dp.toPx()))))
            drawCircle(RhythmSpectrum.Base,r)
            val a=phase.doubleValue;val co=cos(a);val si=sin(a);val tilt=-.27;val ct=cos(tilt);val st=sin(tilt)
            fun line(points:List<GlobePoint>,tint:Color,width:Dp){
                val p=Path();var visible=false
                for(pt in points){
                    if(pt.z*co-pt.x*si<0){visible=false;continue}
                    val x=pt.x*co+pt.z*si
                    val sx=center.x+r*(x*ct-pt.y*st).toFloat();val sy=center.y-r*(x*st+pt.y*ct).toFloat()
                    if(visible)p.lineTo(sx,sy) else p.moveTo(sx,sy);visible=true
                }
                drawPath(p,tint,style=Stroke(width.toPx()))
            }
            globeLines.forEach{line(it,accent.copy(alpha=.30f),.7.dp)}
            globeShores.forEach{line(it,accent.copy(alpha=.85f),1.15.dp)}
            drawCircle(accent,r,style=Stroke(1.2.dp.toPx()))
        }
        Column(Modifier.fillMaxSize().padding(horizontal=22.dp,vertical=30.dp),verticalArrangement=Arrangement.SpaceBetween){
            listOf("RU" to russian,"EN" to !russian).forEachIndexed{i,(label,selected)->
                val alpha by animateFloatAsState(if(selected)1f else .24f,if(reduced)snap() else tween(260,easing=EaseInOut),label="Language mark")
                Column(Modifier.align(if(i==0)Alignment.Start else Alignment.End),verticalArrangement=Arrangement.spacedBy(5.dp)){
                    IntroText(label,16,FontWeight.ExtraBold,accent.copy(alpha=alpha))
                    Box(Modifier.size(32.dp,if(selected)2.dp else 1.dp).background(accent.copy(alpha=alpha)))
                }
            }
        }
    }
}
