package dev.magictiles.android.game

import android.provider.Settings
import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowForward
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import dev.magictiles.android.settings.tr
import kotlin.math.*

/** App-owned visual constants from iOS 0.45.12 SpectrumVisuals/MenuMotionButtonStyle, not gameplay. */
internal object RhythmSpectrum {
    val Base=Color(.067f,.075f,.063f)
    val Surface=Color(.14f,.15f,.13f)
    val Quiet=Color.White.copy(alpha=.75f)
    val Plate=Color(.94f,.94f,.94f)
    val Motion by lazy {CubicBezierEasing(.16f,.76f,.25f,1f)}
    const val pressMs=140
    const val sweepLayerMs=270
    const val sweepDelayMs=30
    const val sweepMs=sweepLayerMs+3*sweepDelayMs
    const val stripeMs=220
    const val stripeDelayMs=26
    const val stripeTotalMs=stripeMs+5*stripeDelayMs
    const val heroHeight=150
    const val coverSize=108
    const val actionHeight=52
    fun stiffness(response:Double)=(2*PI/response).pow(2).toFloat()
    fun layer(elapsed:Float,index:Int,length:Int,delay:Int)=((elapsed-index*delay)/length).coerceIn(0f,1f)
    fun cut(width:Float,height:Float,factor:Float)=min(width*.25f,max(0f,factor*height))
    fun mix(a:Color,b:Color,t:Float)=Color(
        a.red*a.alpha*(1-t)+b.red*b.alpha*t,
        a.green*a.alpha*(1-t)+b.green*b.alpha*t,
        a.blue*a.alpha*(1-t)+b.blue*b.alpha*t
    )
    private fun luminance(a:Color):Float{
        fun linear(v:Float)=if(v<=.04045f)v/12.92f else ((v+.055f)/1.055f).pow(2.4f)
        return linear(a.red*a.alpha)*.2126f+linear(a.green*a.alpha)*.7152f+linear(a.blue*a.alpha)*.0722f
    }
    fun contrast(a:Color,b:Color):Float{
        val x=luminance(a);val y=luminance(b)
        return (max(x,y)+.05f)/(min(x,y)+.05f)
    }
    fun accent(color:Color):Color {
        for(i in 0..40){val candidate=mix(color,Color.White,i/40f);if(contrast(candidate,Surface)>=4.5f)return candidate}
        return Color.White
    }
    fun ink(color:Color)=if(contrast(color,Color.Black)>=contrast(color,Color.White))Color.Black else Color.White
}
internal data class RhythmSlant(val left:Float,val right:Float):Shape {
    override fun createOutline(size:Size,layoutDirection:LayoutDirection,density:Density):Outline=Outline.Generic(Path().apply{
        val l=RhythmSpectrum.cut(size.width,size.height,left);val r=RhythmSpectrum.cut(size.width,size.height,right)
        moveTo(l,0f);lineTo(size.width,0f);lineTo(size.width-r,size.height);lineTo(0f,size.height);close()
    })
}
@Composable internal fun rhythmReduced():Boolean {
    val context=LocalContext.current
    return remember(context){Settings.Global.getFloat(context.contentResolver,Settings.Global.ANIMATOR_DURATION_SCALE,1f)<=0f}
}
@Composable internal fun Modifier.rhythmTap(
    enabled:Boolean=true,label:String?=null,scale:Float=.965f,onClick:()->Unit
):Modifier {
    val input=remember{MutableInteractionSource()};val pressed by input.collectIsPressedAsState()
    val reduced=rhythmReduced()
    val zoom by animateFloatAsState(if(pressed&&!reduced)scale else 1f,
        if(reduced)snap() else if(pressed)tween(RhythmSpectrum.pressMs,easing=LinearOutSlowInEasing)
        else spring(dampingRatio=.76f,stiffness=RhythmSpectrum.stiffness(.26)),label="Spectrum press")
    val shade by animateFloatAsState(if(pressed).90f else 1f,
        if(reduced)snap() else if(pressed)tween(RhythmSpectrum.pressMs,easing=LinearOutSlowInEasing)
        else spring(dampingRatio=.76f,stiffness=RhythmSpectrum.stiffness(.26)),label="Spectrum press alpha")
    return this.then(if(label==null)Modifier else Modifier.semantics{contentDescription=label})
        .clickable(interactionSource=input,indication=null,enabled=enabled,role=Role.Button,onClick=onClick)
        .graphicsLayer{scaleX=zoom;scaleY=zoom;alpha=shade}
}
@Composable internal fun RhythmSegments(
    labels:List<String>,selected:Int,accent:Color,modifier:Modifier=Modifier,height:Dp=56.dp,
    enabled:Boolean=true,legacy:Boolean=false,onSelect:(Int)->Unit
){
    if(labels.isEmpty())return
    val reduced=rhythmReduced()
    val position by animateFloatAsState(selected.coerceIn(labels.indices).toFloat(),
        if(reduced)snap() else spring(dampingRatio=.70f,stiffness=RhythmSpectrum.stiffness(.24)),
        label="Spectrum single selection marker")
    val plate=if(legacy)Color.Black.copy(alpha=.15f) else RhythmSpectrum.Surface
    BoxWithConstraints(modifier.fillMaxWidth().height(height).background(plate).selectableGroup()){
        val slot=maxWidth/labels.size
        val inset=minOf(4.dp,slot*.10f)
        val shape=if(legacy)androidx.compose.foundation.shape.RoundedCornerShape(8.dp)
            else RhythmSlant(position.coerceIn(0f,1f)*.18f,(labels.lastIndex-position).coerceIn(0f,1f)*.18f)
        Box(Modifier.align(Alignment.CenterStart).offset(x=slot*position+inset)
            .width((slot-inset*2).coerceAtLeast(1.dp)).height((height-12.dp).coerceAtLeast(1.dp)).background(accent,shape))
        Row(Modifier.fillMaxSize()){
            labels.forEachIndexed{i,label->
                val interactions=remember{MutableInteractionSource()};val pressed by interactions.collectIsPressedAsState()
                val scale by animateFloatAsState(if(!reduced&&pressed).965f else 1f,
                    if(reduced)snap() else if(pressed)tween(RhythmSpectrum.pressMs,easing=LinearOutSlowInEasing)
                    else spring(.76f,RhythmSpectrum.stiffness(.26)),label="Difficulty press")
                Box(Modifier.weight(1f).fillMaxHeight().selectable(selected==i,interactions,null,enabled,Role.Tab){onSelect(i)},
                    contentAlignment=Alignment.Center){
                    Text(tr(label),Modifier.graphicsLayer{scaleX=scale;scaleY=scale},color=if(selected==i)RhythmSpectrum.ink(accent) else RhythmSpectrum.Quiet,
                        fontSize=12.sp,lineHeight=14.sp,fontWeight=FontWeight.Bold,maxLines=2,textAlign=TextAlign.Center,overflow=TextOverflow.Ellipsis)
                }
            }
        }
    }
}

@Composable internal fun RhythmSweep(accent:Color,title:String,ready:Boolean,trigger:Any?,onClick:()->Unit,modifier:Modifier=Modifier){
    val reduced=rhythmReduced()
    val time=remember{Animatable(RhythmSpectrum.sweepMs.toFloat())}
    LaunchedEffect(ready,trigger,reduced){
        if(!ready||reduced){time.snapTo(RhythmSpectrum.sweepMs.toFloat());return@LaunchedEffect}
        time.snapTo(0f)
        withFrameNanos{}
        time.animateTo(RhythmSpectrum.sweepMs.toFloat(),tween(RhythmSpectrum.sweepMs,easing=LinearEasing))
    }
    val shape=RhythmSlant(0f,.29f)
    val text=tr(title)
    Box(modifier.height(RhythmSpectrum.actionHeight.dp).semantics{contentDescription=text}
        .clickable(interactionSource=remember{MutableInteractionSource()},indication=null,enabled=ready,role=Role.Button,onClick=onClick)
        .graphicsLayer{alpha=if(ready)1f else .35f}.clip(shape).background(RhythmSpectrum.Surface)){
        listOf(.70f,.48f,.24f,0f).forEachIndexed{i,tint->
            Box(Modifier.matchParentSize().graphicsLayer{
                val v=RhythmSpectrum.layer(time.value,i,RhythmSpectrum.sweepLayerMs,RhythmSpectrum.sweepDelayMs)
                translationX=-size.width*1.04f*(1-RhythmSpectrum.Motion.transform(v))
            }.background(RhythmSpectrum.mix(accent,RhythmSpectrum.Base,tint),shape)){
                if(i==3)Row(Modifier.fillMaxSize().padding(start=15.dp,end=21.dp),verticalAlignment=Alignment.CenterVertically){
                    Text(text,Modifier.weight(1f),fontSize=21.sp,fontWeight=FontWeight.W800,fontStyle=FontStyle.Italic,
                        color=RhythmSpectrum.ink(accent),maxLines=1,overflow=TextOverflow.Ellipsis)
                    Icon(Icons.Default.ArrowForward,null,Modifier.size(21.dp),tint=RhythmSpectrum.ink(accent))
                }
            }
        }
    }
}
@Composable internal fun RhythmHeading(title:String,subtitle:String,action:(@Composable ()->Unit)?=null){
    Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
        Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(5.dp)){
            Text(tr(subtitle),color=Color.White.copy(alpha=.62f),fontSize=11.sp,fontWeight=FontWeight.Bold,letterSpacing=1.5.sp)
            Text(tr(title),color=Color.White,fontWeight=FontWeight.W800,fontStyle=FontStyle.Italic,fontSize=32.sp,lineHeight=35.sp,maxLines=2)
        }
        action?.invoke()
    }
}
