package dev.magictiles.android

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.*
import androidx.compose.animation.fadeIn
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.togetherWith
import androidx.compose.animation.ExitTransition
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.magictiles.android.settings.tr
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.hypot

/** Pinned to Native/SpectrumModePanel.swift, not ViewConfiguration's platform long-press timeout. */
internal object SpectrumShellMotion {
    const val travelMs=460
    const val gameLift=.27f
    const val dockHeight=62
    const val dockHorizontal=8
    const val dockVertical=2
    const val markerHeight=50
    const val markerInset=4
    const val holdMs=650L
    const val holdDrift=24
    const val morphMs=440
    const val markerMs=280
    const val cutMs=240
    const val labelMs=170
    const val selectedInkMs=200
    const val paletteMs=420
    const val holdCancelMs=180
    const val holdCommitMs=240
    val hostEase=CubicBezierEasing(.22f,.78f,.22f,1f)
    val markerEase=CubicBezierEasing(.16f,.76f,.25f,1f)
    val glyphEase=CubicBezierEasing(1f/3,0f,2f/3,1f)
    val labelEase=CubicBezierEasing(.16f,1f,.3f,1f)
    val easeInOut=CubicBezierEasing(.42f,0f,.58f,1f)
    val retractEase=CubicBezierEasing(1f/3,2f/3,2f/3,1f)
    fun driftCancelled(dx:Float,dy:Float,threshold:Float)=hypot(dx,dy)>threshold
    fun eligibleHold(elapsed:Long,enabled:Boolean)=enabled&&elapsed>=holdMs
}
internal val ShellBase=Color(.067f,.075f,.063f)
internal val ShellSurface=Color(.14f,.15f,.13f)
private val restingInk=Color(.773f,.776f,.765f)
private fun tintBlend(a:Color,b:Color,t:Float)=Color(
    a.red*a.alpha*(1-t)+b.red*b.alpha*t,a.green*a.alpha*(1-t)+b.green*b.alpha*t,a.blue*a.alpha*(1-t)+b.blue*b.alpha*t
)
private fun marker(w:Float,h:Float,left:Float,right:Float)=Path().apply {
    moveTo(minOf(w*.25f,h*left),0f);lineTo(w,0f);lineTo(w-minOf(w*.25f,h*right),h);lineTo(0f,h);close()
}

@Composable
internal fun SpectrumModeDock(music:Boolean,tab:Int,accent:Color,enabled:Boolean,reduced:Boolean,
    select:(Int)->Unit,switchMode:()->Unit,modifier:Modifier=Modifier) {
    val spec=SpectrumShellMotion
    val titles=if(music)listOf(tr("Music library"),tr("Player"),tr("Settings"))
        else listOf(tr("Profile"),tr("Play"),tr("Settings"))
    val ids=if(music)listOf("Open library","Open player","Open settings") else listOf("Open profile","Open play","Open game settings")
    val switchLabel=tr(if(music)"Return to game" else "Open player")
    val chosen=tab.coerceIn(0,2)
    val selectedX by animateFloatAsState(chosen.toFloat(),if(reduced)snap()else tween(spec.markerMs,easing=spec.markerEase),label="Spectrum dock translation")
    val left by animateFloatAsState(if(chosen==0)0f else .18f,if(reduced)snap()else tween(spec.cutMs,easing=spec.easeInOut),label="Spectrum dock left slant")
    val right by animateFloatAsState(if(chosen==2)0f else .18f,if(reduced)snap()else tween(spec.cutMs,easing=spec.easeInOut),label="Spectrum dock right slant")
    val tone by animateColorAsState(accent,if(reduced)snap()else tween(spec.paletteMs,easing=spec.easeInOut),label="Spectrum dock palette")
    val shapeProgress by animateFloatAsState(if(music)1f else 0f,if(reduced)snap()else tween(spec.morphMs,easing=spec.glyphEase),label="Spectrum dock glyph morph")
    var tracking by remember{mutableStateOf(false)}
    BoxWithConstraints(modifier.fillMaxWidth().padding(horizontal=spec.dockHorizontal.dp,vertical=spec.dockVertical.dp)
        .height(spec.dockHeight.dp).background(ShellSurface).selectableGroup().testTag("spectrum.mode.dock")){
        val w=maxWidth/3
        val inset=spec.markerInset.dp
        Canvas(Modifier.align(Alignment.CenterStart).offset(x=w*selectedX+inset)
            .width((w-inset*2).coerceAtLeast(0.dp)).height(spec.markerHeight.dp).testTag("spectrum.mode.marker")){
            drawPath(marker(size.width,size.height,left,right),tone)
        }
        Row(Modifier.fillMaxSize()){
            for(i in 0..2)key(i){
                val selected=i==chosen
                val ink by animateColorAsState(if(selected)ShellBase else restingInk,
                    if(reduced)snap()else tween(spec.selectedInkMs,easing=spec.easeInOut),label="Spectrum dock label ink")
                val bounds=Modifier.weight(1f).fillMaxHeight().testTag("spectrum.mode.tab.$i")
                if(i==1){
                    SpectrumHoldCell(bounds,enabled,reduced,selected,
                        if(selected)tintBlend(accent,Color.White,.4f)else tintBlend(accent,ShellBase,.6f),
                        ids[i],switchLabel,{tracking=it},{select(i)},switchMode){
                        SpectrumDockFace(i,shapeProgress,titles[i],ink,reduced)
                    }
                } else Box(bounds
                    .selectable(selected,enabled=enabled&&!tracking,role=Role.Tab,onClick={select(i)})
                    .semantics{contentDescription=ids[i]}){
                    SpectrumDockFace(i,shapeProgress,titles[i],ink,reduced)
                }
            }
        }
    }
}

@Composable private fun SpectrumDockFace(index:Int,progress:Float,title:String,ink:Color,reduced:Boolean) {
    val spec=SpectrumShellMotion
    val titleTravel=with(LocalDensity.current){3.dp.roundToPx()}
    Column(Modifier.fillMaxSize(),verticalArrangement=Arrangement.spacedBy(4.dp,Alignment.CenterVertically),
        horizontalAlignment=Alignment.CenterHorizontally){
        SpectrumVector(index,progress,ink)
        AnimatedContent(targetState=title,transitionSpec={
            if(reduced) (fadeIn(snap()) togetherWith ExitTransition.None)
            else (slideInVertically(tween(spec.labelMs,easing=spec.labelEase)){titleTravel}+
                fadeIn(tween(spec.labelMs,easing=spec.labelEase))) togetherWith ExitTransition.None
        },label="Spectrum dock title"){
            Text(it,maxLines=1,overflow=TextOverflow.Ellipsis,color=ink,
                style=TextStyle(fontSize=12.sp,lineHeight=14.sp,fontWeight=FontWeight.Bold,
                    platformStyle=PlatformTextStyle(includeFontPadding=false)))
        }
    }
}

@Composable private fun SpectrumHoldCell(
    modifier:Modifier,enabled:Boolean,reduced:Boolean,isSelected:Boolean,tint:Color,accessName:String,switchLabel:String,
    onTracking:(Boolean)->Unit,onSelect:()->Unit,onSwitch:()->Unit,face:@Composable ()->Unit
){
    val spec=SpectrumShellMotion
    val scope=rememberCoroutineScope()
    val fill=remember{Animatable(0f)}
    var paint by remember{mutableStateOf<Job?>(null)}
    val latestTracking by rememberUpdatedState(onTracking)
    val latestSelect by rememberUpdatedState(onSelect)
    val latestSwitch by rememberUpdatedState(onSwitch)
    val latestReduced by rememberUpdatedState(reduced)
    val latestEnabled by rememberUpdatedState(enabled)
    fun retract(confirmed:Boolean){
        paint?.cancel()
        paint=scope.launch{fill.animateTo(0f,if(latestReduced)snap()else
            tween(if(confirmed)spec.holdCommitMs else spec.holdCancelMs,easing=spec.retractEase))}
    }
    DisposableEffect(Unit){onDispose{paint?.cancel();latestTracking(false)}}
    Box(modifier
        .clearAndSetSemantics {
            contentDescription=accessName;role=Role.Tab;selected=isSelected
            if(enabled){
                onClick{latestSelect();true}
                customActions=listOf(CustomAccessibilityAction(switchLabel){latestSwitch();true})
            }else disabled()
        }
        .pointerInput(enabled){
            val drift=spec.holdDrift.dp.toPx()
            awaitEachGesture {
                val down=awaitFirstDown(requireUnconsumed=false)
                if(!enabled)return@awaitEachGesture
                down.consume()
                latestTracking(true)
                var finished=false
                var timer:Job?=null
                fun finish(confirmed:Boolean,tap:Boolean=false){
                    if(finished)return
                    finished=true
                    latestTracking(false)
                    timer?.cancel()
                    retract(confirmed)
                    if(confirmed&&latestEnabled)latestSwitch()
                    else if(tap&&latestEnabled)latestSelect()
                }
                paint?.cancel()
                if(!latestReduced)paint=scope.launch{
                    fill.animateTo(1f,tween(spec.holdMs.toInt(),easing=LinearEasing))
                }
                // Independent of animation scale: turning animations off must not turn a hold into a tap.
                timer=scope.launch{delay(spec.holdMs);finish(confirmed=latestEnabled)}
                try{
                    while(!finished){
                        val change=awaitPointerEvent().changes.firstOrNull{it.id==down.id}?:break
                        val delta=change.position-down.position
                        if(change.isConsumed||spec.driftCancelled(delta.x,delta.y,drift))break
                        if(!change.pressed){
                            change.consume()
                            finish(spec.eligibleHold(change.uptimeMillis-down.uptimeMillis,latestEnabled),tap=true)
                            break
                        }
                        change.consume()
                    }
                } finally {finish(confirmed=false)}
            }
        },contentAlignment=Alignment.Center){
        Canvas(Modifier.fillMaxWidth().padding(horizontal=spec.markerInset.dp).height(spec.markerHeight.dp)
            .testTag("spectrum.mode.hold-fill")){
            val amount=fill.value
            if(amount>0f)clipRect(right=size.width*amount){drawPath(marker(size.width,size.height,.18f,.18f),tint)}
        }
        face()
    }
}

private val profile=arrayOf(
    floatArrayOf(5f,8f,8f,3f,16f,3f,19f,8f),floatArrayOf(19f,8f,16f,13f,8f,13f,5f,8f),
    floatArrayOf(3f,21f,3f,17f,8f,14f,16f,14f,21f,17f,21f,21f,3f,21f),
    floatArrayOf(16f,14f,16f,14f,21f,17f,21f,21f,21f,21f,21f,21f,21f,21f))
private val library=arrayOf(
    floatArrayOf(3f,5f,8f,5f,16f,5f,21f,5f),floatArrayOf(21f,10f,16f,10f,8f,10f,3f,10f),
    floatArrayOf(3f,20f,3f,15f,8f,15f,16f,15f,21f,15f,21f,20f,3f,20f),
    floatArrayOf(16f,15f,16f,15f,16f,15f,16f,20f,16f,20f,16f,20f,16f,20f))
private fun polyline(vararg values:Float,close:Boolean=false)=Path().apply {
    moveTo(values[0],values[1]);for(i in 2 until values.size step 2)lineTo(values[i],values[i+1]);if(close)close()
}
@Composable private fun SpectrumVector(index:Int,progress:Float,ink:Color) {
    Canvas(Modifier.size(21.dp)){
        val factor=size.width/24f
        val t=progress.coerceIn(0f,1f)
        val stroke=Stroke(width=1.7f,cap=StrokeCap.Square,join=StrokeJoin.Miter)
        withTransform({scale(factor,factor,Offset.Zero)}){
            when(index){
                0->for(i in profile.indices){
                    val p=profile[i];val q=library[i]
                    val shape=polyline(*FloatArray(p.size){j->p[j]+(q[j]-p[j])*t})
                    drawPath(shape,ink,alpha=if(i==3)t else 1f,style=stroke)
                }
                1->{
                    val shape=polyline(6f-t,3f,21f,12f,6f-t,21f,close=true)
                    drawPath(shape,ink,alpha=((t-.35f)/.65f).coerceAtLeast(0f))
                    drawPath(shape,ink,style=stroke)
                    val x=2f+3f*t
                    drawPath(polyline(x,6f-3f*t,x,18f+3f*t),ink,alpha=((1f-t)/.35f).coerceAtMost(1f),style=stroke)
                }
                else->{
                    for(i in 0..2){
                        val from=if(i==1)15f else 7f
                        val to=when(i){0->14f;1->5f;else->12f}
                        val x=from+(to-from)*t
                        val y=6f+6f*i
                        drawPath(polyline(3f,y,x,y),ink,style=stroke)
                        drawPath(polyline(x+5f,y,21f,y),ink,style=stroke)
                        drawPath(Path().apply{addRect(Rect(x,y-3f,x+5f,y+3f))},ink,style=stroke)
                    }
                }
            }
        }
    }
}
