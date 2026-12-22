package dev.magictiles.android.player

import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.magictiles.android.settings.tr
import kotlin.math.*

@Composable private fun RailInput(
    fraction:Float,padding:Float,enabled:Boolean,apple:Boolean,horizontalOnly:Boolean,modifier:Modifier=Modifier,
    onPreview:(Float?)->Unit,onCommit:(Float)->Unit,onVertical:((Float)->Unit)?=null
){
    val position by rememberUpdatedState(fraction)
    val railPadding by rememberUpdatedState(padding)
    val preview by rememberUpdatedState(onPreview)
    val commit by rememberUpdatedState(onCommit)
    val vertical by rememberUpdatedState(onVertical)
    Box(modifier.then(if(enabled)Modifier.pointerInput(apple,horizontalOnly){
        awaitEachGesture {
            val down=awaitFirstDown(requireUnconsumed=false)
            val density=1.dp.toPx()
            val width=size.width
            if(width<=0 || down.isConsumed)return@awaitEachGesture
            val start=down.position/density
            val g=PlayerRailGesture(start.x,start.y,width/density,railPadding,position,apple,horizontalOnly)
            if(apple){
                down.consume();preview(g.preview(start.x))
            }
            try{
                while(true){
                    val event=awaitPointerEvent()
                    val point=event.changes.firstOrNull{it.id==down.id} ?: break
                    if(point.isConsumed || size.width!=width || event.changes.any{it.id!=down.id&&it.pressed})break
                    val p=point.position/density
                    val axis=g.update(p.x,p.y)
                    if(!point.pressed){
                        point.consume()
                        if(axis==RailAxis.Vertical)vertical?.invoke(p.y-start.y) else g.commit(p.x)?.let(commit)
                        break
                    }
                    if(axis!=RailAxis.Pending || apple){
                        point.consume();preview(g.preview(p.x))
                    }
                }
            }finally{preview(null)}
        }
    }else Modifier))
}

@Composable private fun ApplePaintedRail(fraction:Float,editing:Boolean,interpolate:Boolean,modifier:Modifier=Modifier){
    val thickness=animateFloatAsState(if(editing)12f else 7f,spring(dampingRatio=.96f,stiffness=500f),label="rail height")
    val fill=animateFloatAsState(fraction,if(interpolate&&!editing)tween(100,easing=LinearEasing)else snap(),label="rail playhead")
    Canvas(modifier){
        val h=thickness.value.dp.toPx()
        val y=(size.height-h)*.5f
        val clip=Path().apply{addRoundRect(RoundRect(Rect(0f,y,size.width,y+h),CornerRadius(h*.5f)))}
        clipPath(clip){
            drawRect(Color.White.copy(alpha=if(editing).32f else .22f),Offset(0f,y),Size(size.width,h))
            drawRect(Color.White.copy(alpha=if(editing)1f else .68f),Offset(0f,y),Size(size.width*fill.value,h))
        }
    }
}

@Composable internal fun AppleTimeline(ctl:PlaybackController,modifier:Modifier=Modifier){
    val duration=ctl.durationMs.coerceAtLeast(0)
    var draft by remember(ctl.track?.id){mutableStateOf<Float?>(null)}
    val real=ctl.positionMs.coerceIn(0,duration)
    val p=draft ?: if(duration>0)(real.toDouble()/duration).toFloat() else 0f
    val current=if(draft==null)real else (p*duration).roundToLong().coerceIn(0,duration)
    val seek=tr("Offline seek")
    val positionLabel=applePlayerStamp(current)
    // MusicTimeline's -5pt gap contributes to the measured stack, not only to caption paint.
    // Keeping it in measurement also positions the weighted cover stage against the real viewport.
    Column(modifier.testTag("apple-player-timeline"),verticalArrangement=Arrangement.spacedBy((-5).dp)){
        Box(Modifier.fillMaxWidth().height(44.dp).testTag("player-seek").semantics{
            contentDescription=seek
            stateDescription=positionLabel
            progressBarRangeInfo=ProgressBarRangeInfo(p,0f..1f)
            if(duration>0)setProgress{v->ctl.seek((v.coerceIn(0f,1f)*duration).roundToLong());true}
        }){
            ApplePaintedRail(p,draft!=null,ctl.playing,Modifier.matchParentSize())
            RailInput(p,0f,duration>0,true,true,Modifier.matchParentSize(),{draft=it},{ctl.seek((it*duration).roundToLong())})
        }
        Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceBetween){
            val color=Color.White.copy(alpha=if(draft==null).62f else 1f)
            // Swift uses tabular *digits*; colon/minus retain the system typeface's own widths.
            val time=TextStyle(fontSize=12.sp,lineHeight=14.sp,fontWeight=FontWeight.SemiBold,
                letterSpacing=0.sp,fontFeatureSettings="tnum")
            Text(positionLabel,color=color,style=time)
            Text("−"+applePlayerStamp(duration-current),color=color,style=time)
        }
    }
}
@Composable internal fun AppleVolume(ctl:PlaybackController,modifier:Modifier=Modifier){
    var draft by remember{mutableStateOf<Float?>(null)}
    var before by remember{mutableStateOf<Float?>(null)}
    val volume=tr("Volume")
    val p=(draft ?: ctl.volume).coerceIn(0f,1f)
    val quiet=Color.White.copy(alpha=.72f)
    Row(modifier,verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)){
        AppleSpeaker(quiet,loud=false)
        Box(Modifier.weight(1f).height(44.dp).testTag("apple-player-volume").semantics{
            contentDescription=volume
            progressBarRangeInfo=ProgressBarRangeInfo(p,0f..1f)
            setProgress{ctl.adjustSystemVolume(it.coerceIn(0f,1f));true}
        }){
            ApplePaintedRail(p,draft!=null,false,Modifier.matchParentSize())
            RailInput(p,0f,true,true,false,Modifier.matchParentSize(),{preview->
                if(preview==null){
                    before?.let(ctl::adjustSystemVolume);before=null;draft=null
                }else {
                    if(before==null)before=ctl.volume
                    draft=preview;ctl.adjustSystemVolume(preview)
                }
            },{value->before=null;ctl.adjustSystemVolume(value)})
        }
        AppleSpeaker(quiet,loud=true)
    }
}
/** Apple caption-size speaker mounts. Keep the 44dp seek inputs independent from paint. */
@Composable private fun AppleSpeaker(ink:Color,loud:Boolean){
    Canvas(Modifier.size(if(loud)19.dp else 12.dp,12.dp)){
        val u=size.height/12f
        val x=(if(loud)1.9f else 1.7f)*u
        val cone=Path().apply{
            moveTo(x,4.2f*u);quadraticTo(x,3.8f*u,x+.65f*u,3.8f*u)
            lineTo(x+2.9f*u,3.8f*u);lineTo(x+5.85f*u,1.05f*u)
            quadraticTo(x+6.9f*u,.25f*u,x+6.9f*u,1.45f*u)
            lineTo(x+6.9f*u,10.55f*u);quadraticTo(x+6.9f*u,11.75f*u,x+5.85f*u,10.95f*u)
            lineTo(x+2.9f*u,8.2f*u);lineTo(x+.65f*u,8.2f*u)
            quadraticTo(x,8.2f*u,x,7.8f*u);close()
        }
        drawPath(cone,ink)
        if(loud)for(i in 0..2){
            val d=i.toFloat(); val start=(10.5f+2.05f*d)*u; val h=(1.9f+1.55f*d)*u
            val wave=Path().apply{
                moveTo(start,center.y-h)
                quadraticTo(start+(1.45f+1.05f*d)*u,center.y,start,center.y+h)
            }
            drawPath(wave,ink,style=Stroke(.9f*u,cap=StrokeCap.Round))
        }
    }
}

private fun applePlayerStamp(ms:Long):String {
    val seconds=ms.coerceAtLeast(0)/1000L
    return "${seconds/60}:${(seconds%60).toString().padStart(2,'0')}"
}

@Composable internal fun SpectrumTimeline(ctl:PlaybackController,accent:Color,vinyl:Boolean,modifier:Modifier=Modifier){
    val context=LocalContext.current.applicationContext
    val track=ctl.track
    val source=track?.uri
    val mediaId=track?.id
    var wave by rememberSaveable{mutableStateOf(false)}
    var draft by remember(mediaId){mutableStateOf<Float?>(null)}
    var peaks by remember(mediaId,source){mutableStateOf<FloatArray?>(null)}
    var local by remember(mediaId,source){mutableStateOf<String?>(null)}
    LaunchedEffect(mediaId,source){
        local=if(mediaId!=null&&source!=null)LocalAnalysisInput.resolve(context,source,mediaId)?.toString() else null
    }
    LaunchedEffect(local,wave){
        if(wave)peaks=local?.let{u->LocalWaveform.load(context,u,PlayerVisualGeometry.SPECTRUM_WAVE_BINS)}
            ?.let{bins->FloatArray(bins.size){i->bins[i].pow(2.45f)}}
    }
    val expanded=wave && local!=null
    val reveal=animateFloatAsState(if(expanded)1f else 0f,tween(320,easing=CubicBezierEasing(.16f,1f,.3f,1f)),label="waveform morph")
    val duration=ctl.durationMs.coerceAtLeast(0)
    val elapsed=(draft?.let{(it*duration).roundToLong()} ?: ctl.positionMs).coerceIn(0,duration)
    val p=if(duration>0)elapsed.toFloat()/duration else 0f
    val seek=tr("Offline seek");val waveform=tr("Offline waveform")
    val codec=source?.let{android.net.Uri.parse(it).lastPathSegment}?.substringAfterLast('.', "")
        ?.uppercase(java.util.Locale.ROOT)?.takeIf{it.length in 2..6 && it.all(Char::isLetterOrDigit)}
    // These values update at playback/draft frequency. Reading them only while
    // drawing keeps palette/seek changes separate from rebuilding the waveform path.
    val drawPosition=rememberUpdatedState(p)
    val drawAccent=rememberUpdatedState(accent)
    val outlineBins=peaks
    val railPaint=remember(reveal,outlineBins,vinyl,drawPosition,drawAccent){
        Modifier.drawWithCache {
            val m=if(outlineBins==null)0f else reveal.value
            val unit=1.dp.toPx()
            val pad=6f*unit*(1-m);val width=(size.width-pad*2).coerceAtLeast(1f)
            val path=Path()
            spectrumRailRects(pad,width,size.height,unit,m,vinyl,outlineBins){l,t,r,b->
                path.addRect(Rect(l,t,r,b))
            }
            onDrawBehind {
                val position=drawPosition.value
                val ink=drawAccent.value
                val playhead=pad+width*position
                drawPath(path,Color.White.copy(alpha=.24f))
                if(playhead>0)clipRect(right=playhead){drawPath(path,ink)}
                if(m<1f)drawCircle(Color.White.copy(alpha=1-m),6f*unit,Offset(playhead,size.height*.5f))
                if(vinyl && m>0 && position>0)drawLine(ink.copy(alpha=m),Offset(playhead,0f),Offset(playhead,size.height),1.dp.toPx())
            }
        }
    }
    Column(modifier){
        Row(Modifier.fillMaxWidth().height(24.dp),verticalAlignment=Alignment.CenterVertically){
            if(codec!=null)Box(Modifier.size(58.dp,24.dp).background(accent),contentAlignment=Alignment.Center){
                Text(codec,color=spectrumInk(accent),fontFamily=FontFamily.Monospace,fontWeight=FontWeight.Black,fontSize=11.sp,maxLines=1)
            }
            Spacer(Modifier.weight(1f))
            Text(spectrumStamp(elapsed),color=accent,fontFamily=FontFamily.Monospace,fontWeight=FontWeight.SemiBold,fontSize=12.sp)
            Text(" / "+spectrumStamp(duration),color=Color(0xffa6a8ad),fontFamily=FontFamily.Monospace,fontWeight=FontWeight.SemiBold,fontSize=12.sp)
        }
        Box(Modifier.fillMaxWidth().height((40f+24f*reveal.value).dp).testTag("player-seek").semantics{
            contentDescription=seek
            stateDescription=spectrumStamp(elapsed)
            progressBarRangeInfo=ProgressBarRangeInfo(p,0f..1f)
            if(duration>0)setProgress{v->ctl.seek((v.coerceIn(0f,1f)*duration).roundToLong());true}
            if(local!=null)customActions=listOf(CustomAccessibilityAction(waveform){wave=!wave;true})
        }){
            Spacer(Modifier.matchParentSize().then(railPaint))
            RailInput(p,if(expanded&&peaks!=null)0f else PlayerVisualGeometry.SPECTRUM_PAD,duration>0,false,true,
                Modifier.matchParentSize(),{draft=it},{ctl.seek((it*duration).roundToLong())},{
                    if(local!=null)PlayerVisualGeometry.disclosure(it)?.let{next->wave=next}
                })
        }
    }
}
private fun spectrumStamp(ms:Long):String{
    val n=ms.coerceAtLeast(0)/1000L
    return (n/60).toString().padStart(2,'0')+":"+(n%60).toString().padStart(2,'0')
}
internal fun spectrumInk(color:Color):Color=if(color.luminance()>=.179f)Color.Black else Color.White
