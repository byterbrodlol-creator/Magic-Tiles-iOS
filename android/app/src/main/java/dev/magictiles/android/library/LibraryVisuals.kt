package dev.magictiles.android.library

import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.MotionDurationScale
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance
import dev.magictiles.android.player.LocalMusicAccent
import kotlinx.coroutines.currentCoroutineContext
import kotlin.math.*

/** Point geometry from OfflinePlayerLibrary.swift, MusicAppearance.swift and SpectrumVisuals.swift. */
internal object LibraryGeometry {
    const val sourceHeight=44
    const val sourcePlateHeight=32
    const val waveHeight=46
    const val sourceInset=4f
    const val openMs=380
    const val closeMs=180
    const val transferMs=280
    const val transferCycleMs=1720
    const val spectrumRow=68
    const val appleRow=60
    const val appleCategory=49
    const val appleGridGap=16
    const val appleGridRowGap=20
    const val appleGridMin=135
    const val appleGridMax=260

    fun artistHeroWidth(width:Float,spectrum:Boolean)=(width*(if(spectrum)1f else .86f)).coerceIn(290f,450f)
    fun appleColumns(width:Float)=max(1,floor((width+appleGridGap)/(appleGridMin+appleGridGap)).toInt())
    fun appleColumnWidth(width:Float,columns:Int) =
        ((width-(columns-1)*appleGridGap)/columns).coerceIn(1f,appleGridMax.toFloat())
    data class SourceCell(val start:Float,val width:Float,val left:Float,val right:Float)
    fun source(index:Int,wave:Boolean):SourceCell {
        val widths=if(wave)floatArrayOf(.39f,.27f,.34f)else floatArrayOf(1f/3,1f/3,1f/3)
        return SourceCell(widths.take(index).sum(),widths[index],if(index==0)0f else .20f,if(index==2)0f else .20f)
    }
    data class Aperture(val left:Float,val right:Float,val nearY:Float,val farY:Float)
    fun aperture(width:Float,height:Float,maxSlope:Float,fraction:Float):Aperture {
        val t=fraction.coerceIn(0f,1f)
        val edge=height*t
        val slope=min(maxSlope,height*.12f)*4*t*(1-t)
        return Aperture(width*.39f*(1-t),width*(.66f+.34f*t),edge,(edge-slope).coerceAtLeast(0f))
    }
}
internal val librarySpectrumBase=Color(.067f,.075f,.063f)
internal val librarySpectrumSurface=Color(.14f,.15f,.13f)
internal val libraryAppleAccent=Color(1f,.19f,.33f)
internal val libraryVinylPaper=Color(0xFF141519)
internal val libraryVinylSurface=Color(0xFF1B1D21)
internal val LocalLibraryVinyl=staticCompositionLocalOf { false }
internal fun libraryOverlay(base:Color,tint:Color,alpha:Float)=Color(
    red=base.red*(1-alpha)+tint.red*alpha,green=base.green*(1-alpha)+tint.green*alpha,
    blue=base.blue*(1-alpha)+tint.blue*alpha
)
internal val libraryCurve=CubicBezierEasing(.16f,.76f,.25f,1f)
internal val libraryEaseOut=CubicBezierEasing(0f,0f,.58f,1f)
internal fun librarySpring(response:Float,damping:Float):SpringSpec<Float> =
    spring(dampingRatio=damping,stiffness=(2f*PI.toFloat()/response).pow(2))
internal fun libraryInk(color:Color)=if(color.luminance()>=.179f)Color.Black else Color.White
@Composable internal fun libraryPaper()=if(LocalAppearance.current!=Appearance.Spectrum)Color.Black
    else if(LocalLibraryVinyl.current)libraryVinylPaper else librarySpectrumBase
@Composable internal fun librarySurface()=if(LocalLibraryVinyl.current)libraryVinylSurface else librarySpectrumSurface
@Composable internal fun libraryAccent()=if(LocalAppearance.current==Appearance.Spectrum)
    LocalMusicAccent.current?:MaterialTheme.colorScheme.primary
else libraryAppleAccent

internal class LibrarySlant(private val left:Float,private val right:Float):Shape {
    override fun createOutline(size:androidx.compose.ui.geometry.Size,layoutDirection:androidx.compose.ui.unit.LayoutDirection,density:androidx.compose.ui.unit.Density):Outline =
        Outline.Generic(librarySlantPath(0f,0f,size.width,size.height,left,right))
}
private fun librarySlantPath(x:Float,y:Float,w:Float,h:Float,left:Float,right:Float)=Path().apply{
    val a=min(w*.25f,left*h).coerceAtLeast(0f);val b=min(w*.25f,right*h).coerceAtLeast(0f)
    moveTo(x+a,y);lineTo(x+w,y);lineTo(x+w-b,y+h);lineTo(x,y+h);close()
}
internal fun Modifier.libraryWaveClip(fraction:State<Float>)=drawWithContent{
    val t=fraction.value
    if(t>=1f)drawContent() else if(t>0f){
        val b=LibraryGeometry.aperture(size.width,size.height,32.dp.toPx(),t)
        clipPath(Path().apply{moveTo(b.left,0f);lineTo(b.right,0f);lineTo(b.right,b.farY);lineTo(b.left,b.nearY);close()}){
            this@drawWithContent.drawContent()
        }
    }
}

/** Android uses the existing animation scale; scale zero skips all timed decoration. */
@Composable internal fun libraryReducedMotion():Boolean {
    val context=LocalContext.current
    return remember(context) { runCatching {
        android.provider.Settings.Global.getFloat(context.contentResolver,android.provider.Settings.Global.ANIMATOR_DURATION_SCALE,1f)==0f
    }.getOrDefault(false) }
}

@Composable internal fun SpectrumLibrarySources(active:Int,onSelect:(Int)->Unit,modifier:Modifier=Modifier) {
    val l=libraryLabels()
    val accent=libraryAccent()
    val reduced=libraryReducedMotion()
    val transition=updateTransition(active,label="Library source")
    val spec: @Composable Transition.Segment<Int>.() -> FiniteAnimationSpec<Float> = {
        if(reduced)snap() else tween(if(targetState==1)LibraryGeometry.openMs else LibraryGeometry.closeMs,easing=libraryCurve)
    }
    val start by transition.animateFloat(transitionSpec=spec,label="plate start"){LibraryGeometry.source(it,it==1).start}
    val width by transition.animateFloat(transitionSpec=spec,label="plate width"){LibraryGeometry.source(it,it==1).width}
    val left by transition.animateFloat(transitionSpec=spec,label="plate left"){LibraryGeometry.source(it,it==1).left}
    val right by transition.animateFloat(transitionSpec=spec,label="plate right"){LibraryGeometry.source(it,it==1).right}
    val strip by transition.animateFloat(transitionSpec=spec,label="strip height"){
        if(it==1)LibraryGeometry.waveHeight.toFloat() else LibraryGeometry.sourceHeight.toFloat()
    }
    val plate by transition.animateFloat(transitionSpec=spec,label="plate height"){
        if(it==1)LibraryGeometry.waveHeight.toFloat() else LibraryGeometry.sourcePlateHeight.toFloat()
    }
    val inset by transition.animateFloat(transitionSpec=spec,label="plate inset"){if(it==1)0f else LibraryGeometry.sourceInset}
    val widths=(0..1).map{i->transition.animateFloat(transitionSpec=spec,label="source weight "+i){LibraryGeometry.source(i,it==1).width}.value}
    Box(modifier.fillMaxWidth().padding(horizontal=inset.dp*4).height(strip.dp)
        .background(libraryOverlay(libraryPaper(),accent,.09f))){
        Canvas(Modifier.matchParentSize()){
            val pad=inset.dp.toPx()
            val h=plate.dp.toPx()
            drawPath(librarySlantPath(size.width*start+pad,(size.height-h)*.5f,(size.width*width-2*pad).coerceAtLeast(1f),h,left,right),accent)
        }
        Row(Modifier.matchParentSize().selectableGroup()) {
            listOf("Music library","Wave","Online").forEachIndexed{i,label->
                val tint=if(active==i)libraryInk(accent) else Color.White.copy(alpha=.75f)
                val interaction=remember{MutableInteractionSource()}
                val pressed by interaction.collectIsPressedAsState()
                val scale by animateFloatAsState(if(pressed&&!reduced).965f else 1f,
                    if(reduced)snap() else if(pressed)tween(140,easing=libraryEaseOut) else librarySpring(.26f,.76f),label="source press")
                Box(Modifier.weight(if(i<2)widths[i] else 1f-widths.sum()).fillMaxHeight()
                    .clickable(interactionSource=interaction,indication=null,role=Role.Tab){onSelect(i)}
                    .semantics{selected=active==i},contentAlignment=Alignment.Center){
                    Row(Modifier.graphicsLayer{scaleX=scale;scaleY=scale;alpha=if(pressed).9f else 1f},
                        verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(4.dp)){
                        if(i==1)Icon(Icons.Default.GraphicEq,null,Modifier.size(15.dp),tint=tint)
                        Text(l(label),fontSize=13.sp,lineHeight=16.sp,letterSpacing=0.sp,color=tint,
                            fontWeight=if(active==i)FontWeight.Black else FontWeight.SemiBold,maxLines=1,overflow=TextOverflow.Ellipsis)
                    }
                }
            }
        }
    }
}

@Composable internal fun SpectrumLibraryFilters(active:String,select:(String)->Unit) {
    val l=libraryLabels();val accent=libraryAccent();val reduced=libraryReducedMotion()
    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).selectableGroup(),
        horizontalArrangement=Arrangement.spacedBy(6.dp)){
        listOf("Songs","Favorites","Playlists","FLAC").forEach{item->
            val chosen=item==active
            val interaction=remember{MutableInteractionSource()}
            val pressed by interaction.collectIsPressedAsState()
            val scale by animateFloatAsState(if(pressed&&!reduced).97f else 1f,
                if(reduced)snap() else tween(200,easing=libraryEaseOut),label="library filter press")
            Box(Modifier.defaultMinSize(minWidth=44.dp,minHeight=44.dp)
                .clickable(interactionSource=interaction,indication=null,role=Role.Tab){if(!chosen)select(item)}
                .semantics{selected=chosen}
                .graphicsLayer{scaleX=scale;scaleY=scale;transformOrigin=TransformOrigin(0f,.5f)}
                .background(if(chosen)accent else librarySurface()).padding(horizontal=12.dp),
                contentAlignment=Alignment.Center){
                Text(l(if(item=="Songs")"All" else item),fontSize=12.sp,lineHeight=15.sp,
                    letterSpacing=0.sp,maxLines=1,fontWeight=FontWeight.Bold,color=if(chosen)libraryInk(accent) else Color.White)
            }
        }
    }
}

@Composable internal fun SpectrumSearch(query:String,change:(String)->Unit) {
    val hint=libraryLabels()("Search songs or artists")
    val accent=libraryAccent()
    BasicTextField(query,change,Modifier.fillMaxWidth().background(libraryOverlay(libraryPaper(),accent,.09f))
        .defaultMinSize(minHeight=44.dp).semantics{contentDescription=hint},singleLine=true,
        textStyle=TextStyle(color=Color.White,fontSize=17.sp,lineHeight=22.sp),
        cursorBrush=SolidColor(accent),
        keyboardOptions=androidx.compose.foundation.text.KeyboardOptions(imeAction=androidx.compose.ui.text.input.ImeAction.Search),
        decorationBox={field->Box(Modifier.fillMaxWidth().padding(12.dp),contentAlignment=Alignment.CenterStart){
            if(query.isEmpty())Text(hint,fontSize=17.sp,lineHeight=22.sp,color=Color.White.copy(alpha=.32f),maxLines=1)
            field()
        }}
    )
}

/** A local frame clock drives only the drawn band; the album layout never remeasures with progress. */
@Composable internal fun LibraryTransferRail(fraction:Float?=null,modifier:Modifier=Modifier) {
    val accent=libraryAccent();val reduced=libraryReducedMotion()
    val owner=LocalLifecycleOwner.current
    val known=fraction?.takeIf{it.isFinite()}?.coerceIn(0f,1f)
    val progress by animateFloatAsState(known?:0f,if(reduced)snap()else tween(LibraryGeometry.transferMs,easing=libraryCurve),label="transfer progress")
    val phase=remember{mutableFloatStateOf(.5f)}
    LaunchedEffect(owner,known==null,reduced) {
        if(known!=null||reduced||currentCoroutineContext()[MotionDurationScale]?.scaleFactor==0f)return@LaunchedEffect
        owner.lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED){
            while(true)withFrameNanos{phase.floatValue=((it/1_000_000L)%LibraryGeometry.transferCycleMs)/LibraryGeometry.transferCycleMs.toFloat()}
        }
    }
    Canvas(modifier.fillMaxWidth().height(4.dp).clearAndSetSemantics {}){
        drawRect(accent.copy(alpha=.13f))
        if(known!=null)drawRect(accent,size=androidx.compose.ui.geometry.Size(size.width*progress,size.height))
        else{
            val w=size.width*.40f
            val x=(size.width+w)*phase.floatValue-w
            clipPath(librarySlantPath(x,0f,w,size.height,.4f,.4f)){
                drawRect(Brush.horizontalGradient(0f to accent.copy(alpha=0f),.28f to accent.copy(alpha=.45f),
                    .58f to accent,1f to accent.copy(alpha=0f),startX=x,endX=x+w))
            }
        }
    }
}

/** Angular Spectrum heart, preserving the 20 pt reference glyph and 44 pt hit box. */
@Composable internal fun SpectrumLibraryHeart(filled:Boolean,tint:Color){
    Canvas(Modifier.size(20.dp)){
        val h=size.height;val w=size.width
        val heart=Path().apply{
            moveTo(w*.50f,h*.90f);lineTo(w*.12f,h*.53f);lineTo(w*.12f,h*.24f);
            lineTo(w*.29f,h*.10f);lineTo(w*.50f,h*.27f);lineTo(w*.71f,h*.10f);
            lineTo(w*.88f,h*.24f);lineTo(w*.88f,h*.53f);close()
        }
        if(filled)drawPath(heart,tint)else drawPath(heart,tint,style=androidx.compose.ui.graphics.drawscope.Stroke(1.35.dp.toPx(),join=StrokeJoin.Round))
    }
}
