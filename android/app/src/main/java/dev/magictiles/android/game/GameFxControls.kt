package dev.magictiles.android.game

import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.*
import androidx.compose.ui.input.key.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import kotlin.math.roundToInt

@Composable internal fun GameFxDisclosure(label:String,value:String,expanded:Boolean,accent:Color,spectrum:Boolean,set:()->Unit){
    val reduced=rhythmReduced()
    val turn by animateFloatAsState(if(expanded)180f else 0f,if(reduced)snap() else tween(240,easing=CubicBezierEasing(0f,0f,.58f,1f)),label="disclosure")
    Row(Modifier.fillMaxWidth().heightIn(min=48.dp).clip(if(spectrum)RectangleShape else RoundedCornerShape(12.dp))
        .background(if(spectrum)RhythmSpectrum.Base else Color(0xFF252527))
        .semantics(mergeDescendants=true){if(value.isNotEmpty())stateDescription=value}
        .rhythmTap(label=label,onClick=set).padding(12.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)){
        Text(label,Modifier.weight(1f),fontSize=15.sp,color=Color.White,fontWeight=FontWeight.Bold)
        if(value.isNotEmpty())Text(value,color=accent,fontWeight=FontWeight.Bold,fontSize=12.sp,maxLines=1)
        ImpactGlyph(false,accent,turn)
    }
}
@Composable internal fun GameFxChoice(title:String,value:String,labels:List<String>,selected:Int,accent:Color,spectrum:Boolean,choose:(Int)->Unit){
    var expanded by remember{mutableStateOf(false)}
    val reduced=rhythmReduced()
    Column {
        GameFxDisclosure(title,value,expanded,accent,spectrum){expanded=!expanded}
        val shift=with(LocalDensity.current){(-4).dp.roundToPx()}
        val ease=CubicBezierEasing(0f,0f,.58f,1f)
        AnimatedVisibility(expanded,enter=if(reduced)EnterTransition.None else fadeIn(tween(240,easing=ease))+slideInVertically(tween(240,easing=ease)){shift},
            exit=if(reduced)ExitTransition.None else fadeOut(tween(240,easing=ease))+slideOutVertically(tween(240,easing=ease)){shift}){
            Column(Modifier.fillMaxWidth().background(RhythmSpectrum.Base).padding(4.dp),verticalArrangement=Arrangement.spacedBy(2.dp)){
                labels.forEachIndexed{i,label->
                    val active=i==selected;val ink=if(active)RhythmSpectrum.ink(accent) else Color.White
                    val shape=if(spectrum)RhythmSlant(0f,if(active).12f else 0f) else RoundedCornerShape(8.dp)
                    Row(Modifier.fillMaxWidth().heightIn(min=44.dp).semantics{this.selected=active}.background(if(active)accent else RhythmSpectrum.Surface,shape)
                        .rhythmTap(label=label){choose(i);expanded=false}.padding(horizontal=12.dp),verticalAlignment=Alignment.CenterVertically){
                        Text(label,Modifier.weight(1f),fontSize=15.sp,fontWeight=FontWeight.SemiBold,color=ink)
                        if(active)ImpactGlyph(true,ink)
                    }
                }
            }
        }
    }
}
/** SpectrumValueSlider in normal points; interaction, accessibility increments and keyboard
 * changes all feed the same clamped value. Existing persistence policy still saves on release. */
@Composable internal fun GameFxSlider(label:String,value:Float,bounds:ClosedFloatingPointRange<Float>,accent:Color,spectrum:Boolean,
                                     change:(Float)->Unit,finish:()->Unit,step:Float?=null,enabled:Boolean=true,modifier:Modifier=Modifier){
    val reduced=rhythmReduced();var dragging by remember{mutableStateOf(false)}
    val zoom by animateFloatAsState(if(!reduced&&dragging)1.16f else 1f,if(reduced)snap() else spring(.69f,knobStiffness(.25f)),label="value knob")
    val current by rememberUpdatedState(value)
    val adjust by rememberUpdatedState(change);val done by rememberUpdatedState(finish)
    val lo=bounds.start;val hi=bounds.endInclusive;val span=hi-lo
    fun discrete(new:Float):Boolean{
        val target=RhythmControlRules.quantize(new,lo,hi,step);if(!enabled||target==current)return false
        adjust(target);done();return true
    }
    BoxWithConstraints(modifier.fillMaxWidth().height(44.dp).graphicsLayer{alpha=if(enabled)1f else .42f}.semantics {
        contentDescription=label;progressBarRangeInfo=ProgressBarRangeInfo(value,bounds,step?.let{((span/it).roundToInt()-1).coerceAtLeast(0)}?:0)
        if(enabled)setProgress{discrete(it)} else disabled()
    }.onKeyEvent{e->if(!enabled||e.type!=KeyEventType.KeyDown)false else when(e.key){
        Key.DirectionRight,Key.DirectionUp->discrete(current+(step?:span*.05f))
        Key.DirectionLeft,Key.DirectionDown->discrete(current-(step?:span*.05f))
        else->false
    }}.focusable(enabled).pointerInput(lo,hi,step,enabled){
        if(!enabled)return@pointerInput
        awaitEachGesture {
            val down=awaitFirstDown();val id=down.id
            val h=10.dp.toPx();val travel=(size.width-2*h).coerceAtLeast(1f)
            fun applyX(x:Float){adjust(RhythmControlRules.quantize(lo+span*((x-h)/travel).coerceIn(0f,1f),lo,hi,step))}
            dragging=true
            try {
                applyX(down.position.x);down.consume()
                while(true){
                    val p=awaitPointerEvent().changes.firstOrNull{it.id==id} ?: break
                    applyX(p.position.x);p.consume();if(!p.pressed)break
                }
            }finally{dragging=false;done()}
        }
    },contentAlignment=Alignment.CenterStart){
        val travel=(maxWidth-20.dp).coerceAtLeast(0.dp)
        val fraction=if(span>0f)((value-lo)/span).coerceIn(0f,1f) else 0f
        val trackHeight=if(spectrum)6.dp else 4.dp
        val railShape=if(spectrum)RectangleShape else CircleShape
        Box(Modifier.padding(horizontal=10.dp).fillMaxWidth().height(trackHeight).background(if(spectrum)RhythmSpectrum.Base else Color(0xFF48484A),railShape))
        Box(Modifier.offset(x=10.dp).width(travel*fraction).height(trackHeight).background(accent,railShape))
        Box(Modifier.offset(x=travel*fraction).graphicsLayer{scaleX=zoom;scaleY=zoom}
            .size(20.dp,if(spectrum)22.dp else 20.dp)
            .background(if(spectrum)accent else Color.White,if(spectrum)RhythmSlant(.15f,.15f) else CircleShape),contentAlignment=Alignment.Center){
            if(spectrum)Box(Modifier.size(2.dp,10.dp).background(RhythmSpectrum.ink(accent)))
        }
    }
}
