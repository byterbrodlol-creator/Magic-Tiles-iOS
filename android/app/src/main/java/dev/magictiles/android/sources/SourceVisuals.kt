package dev.magictiles.android.sources

import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.input.key.*
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import dev.magictiles.android.R
import dev.magictiles.android.game.GameLooks
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance
import dev.magictiles.android.settings.tr
import java.util.Locale
import kotlin.math.PI
import kotlin.math.pow

/** Measurements come from CloudSettings, SpectrumSettings and OfflinePlayerLibrary Swift views. */
internal object SourceGeometry {
    const val inset=16
    const val maxPage=620
    const val cloudGap=10
    const val cloudRow=58
    const val cloudAction=48
    const val target=44
    const val onlineGap=8
    const val providerGap=6
    const val providerRow=55
    const val archiveRelease=56
    const val archiveArt=37
    const val archiveTrack=52
    const val archiveTrackInset=14
    const val archiveButtonsGap=5
    const val artworkPress=200
    const val menuPress=140
    const val transfer=280
    const val transferPeriod=1720
}
internal val SourceBase=Color(.067f,.075f,.063f)
internal val SourceSurface=Color(.14f,.15f,.13f)
internal val SourceOfflineText=Color(0xfff4f4f1)
internal val SourceOfflineMuted=Color(0xffa6a8ad)
internal val SourceOfflineSurface=Color(0xff1b1d21)
internal val SourceEaseOut=CubicBezierEasing(0f,0f,.58f,1f)
internal val SourceMotion=CubicBezierEasing(.16f,.76f,.25f,1f)
internal fun stiffness(response:Double)=(2*PI/response).pow(2).toFloat()

internal fun sourceContrast(a:Color,b:Color):Float{
    fun luminance(c:Color):Float {
        fun linear(v:Float)=if(v<=.04045f)v/12.92f else ((v+.055f)/1.055f).pow(2.4f)
        return .2126f*linear(c.red*c.alpha)+.7152f*linear(c.green*c.alpha)+.0722f*linear(c.blue*c.alpha)
    }
    val l=luminance(a);val r=luminance(b)
    return (maxOf(l,r)+.05f)/(minOf(l,r)+.05f)
}
internal fun sourceInk(accent:Color)=if(sourceContrast(accent,Color.Black)>=sourceContrast(accent,Color.White))Color.Black else Color.White
internal fun sourceLighten(value:Color):Color {
    for(i in 0..40){val candidate=sourceMix(value,Color.White,i/40f);if(sourceContrast(candidate,SourceSurface)>=4.5f)return candidate}
    return Color.White
}
internal fun sourceMix(a:Color,b:Color,t:Float)=Color(
    (a.red*a.alpha)*(1-t)+(b.red*b.alpha)*t,(a.green*a.alpha)*(1-t)+(b.green*b.alpha)*t,(a.blue*a.alpha)*(1-t)+(b.blue*b.alpha)*t
)
@Composable internal fun sourceAccent(cloud:Boolean=false):Color {
    val appearance=LocalAppearance.current
    if(appearance!=Appearance.Spectrum)return if(cloud)Color.White else Color(1f,.19f,.33f)
    val context=LocalContext.current
    val prefs=remember(context){context.getSharedPreferences("interface",0)}
    val named=prefs.getString("theme","Classic")?:"Classic"
    val custom=remember(context,named){GameLooks.all(context)}
    return sourceLighten(GameLooks.resolve(named,custom).accent)
}
@Composable internal fun sourceReduced():Boolean {
    val view=LocalView.current
    return !view.isInEditMode && !android.animation.ValueAnimator.areAnimatorsEnabled()
}

internal enum class SourceGlyph{BACK,CHEVRON,DOWN,CLOSE,PLUS,SEARCH,RECORD,PLANE,DOWNLOAD,PLAY,NOTE,CLOUD,FOLDER,DRIVE,BOX,CACHE,BACKUP,RESTORE,PERSON,CHECK,LOCK,CODE,CHANNEL,EYE,ARROW}
internal fun sourceGlyph(glyph:SourceGlyph):Path {
    val p=Path()
    fun line(vararg xy:Float,close:Boolean=false){
        p.moveTo(xy[0],xy[1]);for(i in 2 until xy.size step 2)p.lineTo(xy[i],xy[i+1]);if(close)p.close()
    }
    fun circle(x:Float,y:Float,r:Float){p.addOval(androidx.compose.ui.geometry.Rect(x-r,y-r,x+r,y+r))}
    fun rect(x:Float,y:Float,w:Float,h:Float){p.addRect(androidx.compose.ui.geometry.Rect(x,y,x+w,y+h))}
    when(glyph){
        SourceGlyph.BACK->line(15f,4f,7f,12f,15f,20f)
        SourceGlyph.CHEVRON->line(9f,4f,17f,12f,9f,20f)
        SourceGlyph.DOWN->line(4f,9f,12f,17f,20f,9f)
        SourceGlyph.CLOSE->{line(5f,5f,19f,19f);line(19f,5f,5f,19f)}
        SourceGlyph.PLUS->{line(12f,4f,12f,20f);line(4f,12f,20f,12f)}
        SourceGlyph.SEARCH->{circle(10f,10f,6f);line(15f,15f,21f,21f)}
        SourceGlyph.RECORD->{circle(12f,12f,10f);circle(12f,12f,6f);circle(12f,12f,2f)}
        SourceGlyph.PLANE->{line(3f,10f,21f,3f,17f,21f,11f,14f,7f,18f,8f,12f,21f,3f);line(8f,12f,11f,14f)}
        SourceGlyph.DOWNLOAD->{line(12f,3f,12f,15f);line(7f,10f,12f,15f,17f,10f);line(4f,17f,4f,21f,20f,21f,20f,17f)}
        SourceGlyph.PLAY->line(8f,4f,20f,12f,8f,20f,close=true)
        SourceGlyph.NOTE->{line(8f,18f,8f,5f,21f,2f,21f,15f);circle(5.5f,18f,2.5f);circle(18.5f,15f,2.5f)}
        SourceGlyph.CLOUD->{p.moveTo(6f,19f);p.cubicTo(-1f,19f,0f,9f,7f,10f);p.cubicTo(8f,2f,18f,2f,19f,11f);p.cubicTo(25f,11f,25f,19f,19f,19f);p.close()}
        SourceGlyph.FOLDER->line(2f,19f,2f,5f,9f,5f,11f,8f,22f,8f,22f,19f,close=true)
        SourceGlyph.DRIVE,SourceGlyph.CACHE->{line(3f,14f,6f,5f,18f,5f,21f,14f);rect(3f,14f,18f,5f);circle(17.5f,16.5f,0.6f)}
        SourceGlyph.BOX->{rect(3f,5f,18f,15f);line(3f,9f,21f,9f);line(10f,12f,14f,12f)}
        SourceGlyph.BACKUP->{line(7f,2f,16f,2f,21f,7f,21f,22f,7f,22f,close=true);line(14f,19f,14f,10f);line(11f,13f,14f,10f,17f,13f)}
        SourceGlyph.RESTORE->{p.moveTo(4f,9f);p.cubicTo(7f,1f,21f,3f,21f,12f);p.cubicTo(21f,22f,7f,23f,4f,15f);line(2f,5f,4f,10f,9f,9f)}
        SourceGlyph.PERSON->{rect(3f,3f,18f,18f);circle(12f,9f,3f);p.moveTo(6f,19f);p.quadraticTo(12f,11f,18f,19f)}
        SourceGlyph.CHECK->line(4f,12f,9f,17f,20f,6f)
        SourceGlyph.CODE->{rect(4f,5f,16f,14f);for(x in listOf(8f,12f,16f))line(x,9f,x,15f)}
        SourceGlyph.LOCK->{rect(5f,10f,14f,11f);p.moveTo(8f,10f);p.lineTo(8f,7f);p.quadraticTo(12f,-1f,16f,7f);p.lineTo(16f,10f);line(12f,14f,12f,17f)}
        SourceGlyph.ARROW->{line(3f,12f,20f,12f);line(14f,6f,20f,12f,14f,18f)}
        SourceGlyph.EYE->{p.moveTo(2f,12f);p.quadraticTo(12f,-2f,22f,12f);p.quadraticTo(12f,26f,2f,12f);circle(12f,12f,3f)}
        SourceGlyph.CHANNEL->{line(3f,10f,20f,4f,20f,19f,3f,15f,close=true);line(7f,16f,9f,21f,13f,21f,11f,17f)}
    }
    return p
}
@Composable internal fun SourceIcon(glyph:SourceGlyph,tint:Color,size:Dp=20.dp,modifier:Modifier=Modifier,filled:Boolean=false) {
    val points=remember(glyph){sourceGlyph(glyph)}
    Canvas(modifier.size(size)){
        val factor=this.size.minDimension/24f
        val left=(this.size.width-24f*factor)/2f
        val top=(this.size.height-24f*factor)/2f
        withTransform({translate(left,top);scale(factor,factor,Offset.Zero)}){
            if(filled)drawPath(points,tint)
            else drawPath(points,tint,style=Stroke(if(glyph==SourceGlyph.CHECK)2.28f else 1.752f,cap=StrokeCap.Round,join=StrokeJoin.Round))
        }
    }
}
@Composable internal fun SourcePress(
    modifier:Modifier=Modifier,enabled:Boolean=true,menu:Boolean=false,onClick:()->Unit,
    content:@Composable BoxScope.()->Unit
){
    val interaction=remember{MutableInteractionSource()}
    val pressed by interaction.collectIsPressedAsState()
    val reduced=sourceReduced()
    val scale by animateFloatAsState(
        if(pressed&&!reduced){if(menu).965f else .97f}else 1f,
        if(reduced)snap() else if(!menu)tween(SourceGeometry.artworkPress,easing=SourceEaseOut)
        else if(pressed)tween(SourceGeometry.menuPress,easing=SourceEaseOut)
        else spring(dampingRatio=.76f,stiffness=stiffness(.26)),label="Sources press")
    val alpha by animateFloatAsState(if(menu&&pressed&&!reduced).9f else 1f,if(reduced)snap()else
        if(pressed)tween(SourceGeometry.menuPress,easing=SourceEaseOut)else spring(dampingRatio=.76f,stiffness=stiffness(.26)),label="Sources pressed opacity")
    // Scale only rendered content. The actual hit region stays where layout measured it.
    Box(modifier.clickable(interactionSource=interaction,indication=null,enabled=enabled,role=Role.Button,onClick=onClick)){
        Box(Modifier.graphicsLayer{scaleX=scale;scaleY=scale;this.alpha=alpha;transformOrigin=if(menu)TransformOrigin.Center else TransformOrigin(0f,.5f)},content=content)
    }
}

@Composable internal fun SourceLabel(text:String,sp:Int=13,modifier:Modifier=Modifier,color:Color=Color.White,
    weight:FontWeight=FontWeight.Normal,lines:Int=Int.MAX_VALUE,tracking:Float=0f,italic:Boolean=false){
    Text(text=text,modifier=modifier,color=color,maxLines=lines,overflow=TextOverflow.Ellipsis,
        style=TextStyle(fontSize=sp.sp,fontWeight=weight,fontStyle=if(italic)FontStyle.Italic else FontStyle.Normal,
            letterSpacing=tracking.sp,platformStyle=PlatformTextStyle(includeFontPadding=false)))
}

@Composable internal fun SourceHeader(title:String,onBack:()->Unit,close:Boolean=false) {
    val apple=LocalAppearance.current!=Appearance.Spectrum
    val accent=sourceAccent(cloud=true)
    val label=tr(if(close)"Close" else "Back")
    if(apple){
        Box(Modifier.widthIn(max=SourceGeometry.maxPage.dp).fillMaxWidth().height(44.dp)){
            SourceLabel(tr(title),17,Modifier.align(Alignment.Center).padding(horizontal=52.dp),weight=FontWeight.SemiBold,lines=1)
            SourcePress(Modifier.align(if(close)Alignment.CenterEnd else Alignment.CenterStart).semantics{contentDescription=label},onClick=onBack){
                Box(Modifier.size(44.dp),contentAlignment=Alignment.Center){SourceIcon(if(close)SourceGlyph.CLOSE else SourceGlyph.BACK,accent)}
            }
        }
    } else Row(Modifier.widthIn(max=SourceGeometry.maxPage.dp).fillMaxWidth().padding(vertical=8.dp),
        horizontalArrangement=Arrangement.spacedBy(12.dp),verticalAlignment=Alignment.CenterVertically){
        SourcePress(Modifier.semantics{contentDescription=label},menu=true,onClick=onBack){
            Box(Modifier.size(44.dp).background(SourceSurface),contentAlignment=Alignment.Center){SourceIcon(SourceGlyph.BACK,accent)}
        }
        Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(4.dp)){
            SourceLabel("MAGIC TILES / SPECTRUM",11,color=Color.White.copy(alpha=.6f),weight=FontWeight.Bold,tracking=1f,lines=1)
            SourceLabel(tr(title).uppercase(Locale.getDefault()),26,weight=FontWeight.Black,italic=true,lines=2)
        }
    }
}

@Composable internal fun sourcePanel(modifier:Modifier,radius:Int=18):Modifier {
    return when(LocalAppearance.current){
        Appearance.Spectrum->modifier.background(SourceSurface)
        Appearance.IOS18->modifier.clip(RoundedCornerShape(radius.dp)).background(Color(0xff1c1c1e))
        Appearance.IOS26->modifier.clip(RoundedCornerShape(radius.dp)).background(Color(0xff302e34))
    }
}

@Composable internal fun SourceHeading(label:String){
    SourceLabel(tr(label).uppercase(Locale.getDefault()),12,Modifier.padding(top=10.dp),Color.White.copy(alpha=.6f),FontWeight.Bold,tracking=1.2f)
}

internal fun sourceProviderLogo(kind:String):Int?=when(kind) {
    "Google Drive"->R.drawable.source_cloud_google
    "Yandex Disk"->R.drawable.source_cloud_yandex
    "Dropbox"->R.drawable.source_cloud_dropbox
    "MEGA"->R.drawable.source_cloud_mega
    "Nextcloud"->R.drawable.source_cloud_nextcloud
    else->null
}
internal fun sourceProviderGlyph(kind:String)=when(kind){
    "iCloud Drive"->SourceGlyph.CLOUD;"Files"->SourceGlyph.FOLDER;"WebDAV"->SourceGlyph.DRIVE;"S3 / R2"->SourceGlyph.BOX;else->SourceGlyph.CLOUD
}
@Composable internal fun SourceCloudRow(
    title:String,detail:String="",glyph:SourceGlyph=SourceGlyph.CLOUD,logo:Int?=null,arrow:Boolean=true,
    busy:Boolean=false,modifier:Modifier=Modifier,onClick:(()->Unit)?=null
){
    val accent=sourceAccent(cloud=true)
    val content:@Composable ()->Unit={
        Row(sourcePanel(Modifier.fillMaxWidth()).heightIn(min=SourceGeometry.cloudRow.dp).padding(horizontal=12.dp,vertical=6.dp),
            horizontalArrangement=Arrangement.spacedBy(12.dp),verticalAlignment=Alignment.CenterVertically){
            Box(Modifier.size(34.dp).then(if(logo==null)Modifier else Modifier.background(Color.White)),contentAlignment=Alignment.Center){
                if(logo!=null)Image(painterResource(logo),null,Modifier.size(26.dp),contentScale=ContentScale.Fit)
                else SourceIcon(glyph,accent,20.dp)
            }
            Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(4.dp)){
                SourceLabel(title,15,weight=FontWeight.SemiBold,lines=2)
                if(detail.isNotEmpty())SourceLabel(detail,12,color=Color.White.copy(alpha=.7f),lines=3)
            }
            if(busy){
                if(sourceReduced())SourceIcon(SourceGlyph.RESTORE,accent,16.dp)
                else CircularProgressIndicator(Modifier.size(19.dp),color=accent,strokeWidth=2.dp)
            } else if(arrow) SourceIcon(SourceGlyph.CHEVRON,Color.White.copy(alpha=.7f),14.dp)
        }
    }
    if(onClick==null)Box(modifier.fillMaxWidth()){content()}
    else SourcePress(modifier.fillMaxWidth(),menu=true,onClick=onClick){content()}
}

internal fun sourceSlant(width:Float,height:Float,left:Float,right:Float)=Path().apply {
    moveTo(minOf(width*.25f,left*height),0f);lineTo(width,0f);lineTo(width-minOf(width*.25f,right*height),height);lineTo(0f,height);close()
}
@Composable internal fun SourceAction(label:String,glyph:SourceGlyph=SourceGlyph.PLUS,enabled:Boolean=true,onClick:()->Unit){
    val accent=sourceAccent(cloud=true)
    SourcePress(Modifier.fillMaxWidth(),menu=true,enabled=enabled,onClick=onClick){
        Box(Modifier.fillMaxWidth().heightIn(min=SourceGeometry.cloudAction.dp).graphicsLayer{alpha=if(enabled)1f else .45f},contentAlignment=Alignment.Center){
            Canvas(Modifier.matchParentSize()){drawPath(sourceSlant(size.width,size.height,0f,.22f),accent)}
            Row(Modifier.padding(horizontal=12.dp),horizontalArrangement=Arrangement.spacedBy(7.dp),verticalAlignment=Alignment.CenterVertically){
                SourceIcon(glyph,sourceInk(accent),17.dp);SourceLabel(tr(label),15,color=sourceInk(accent),weight=FontWeight.Bold,lines=2)
            }
        }
    }
}
@Composable internal fun SourceSwitch(label:String,value:Boolean,enabled:Boolean=true,onChecked:(Boolean)->Unit){
    val accent=sourceAccent(cloud=true)
    val reduced=sourceReduced()
    val x by animateDpAsState(if(value)23.dp else 4.dp,if(reduced)snap()else spring(dampingRatio=.70f,stiffness=stiffness(.26)),label="Cloud switch")
    Row(Modifier.fillMaxWidth().heightIn(min=44.dp).toggleable(value=value,enabled=enabled,role=Role.Switch,onValueChange=onChecked)
        .graphicsLayer{alpha=if(enabled)1f else .5f},horizontalArrangement=Arrangement.spacedBy(10.dp),verticalAlignment=Alignment.CenterVertically){
        SourceLabel(tr(label),15,Modifier.weight(1f),weight=FontWeight.Medium)
        Box(Modifier.size(42.dp,23.dp).background(if(value)accent else SourceBase).border(1.dp,if(value)accent else Color.White.copy(alpha=.2f)),
            contentAlignment=Alignment.CenterStart){
            Box(Modifier.offset(x=x).size(15.dp).background(if(value)sourceInk(accent) else Color.White.copy(alpha=.65f)))
        }
    }
}

@Composable internal fun SourceField(value:String,change:(String)->Unit,label:String,
    modifier:Modifier=Modifier,action:(()->Unit)?=null,options:KeyboardOptions=KeyboardOptions.Default){
    BasicTextField(value,change,singleLine=true,modifier=modifier,
        textStyle=TextStyle(fontSize=17.sp,color=SourceOfflineText,platformStyle=PlatformTextStyle(includeFontPadding=false)),
        cursorBrush=SolidColor(sourceAccent()),
        keyboardOptions=options,keyboardActions=if(action==null)KeyboardActions.Default else KeyboardActions(onSearch={action()}),
        decorationBox={field->
            Box(sourcePanel(Modifier.fillMaxWidth()).heightIn(min=44.dp).padding(12.dp),contentAlignment=Alignment.CenterStart){
                if(value.isEmpty())SourceLabel(label,17,color=SourceOfflineMuted,lines=1)
                field()
            }
        })
}
@Composable internal fun SourceTransferRail(accent:Color,fraction:Float?){
    val reduced=sourceReduced()
    val v by animateFloatAsState(fraction?.takeIf{it.isFinite()}?.coerceIn(0f,1f)?:0f,
        if(reduced)snap()else tween(SourceGeometry.transfer,easing=SourceMotion),label="Source transfer")
    val phase:Float=if(fraction==null&&!reduced){
        val motion=rememberInfiniteTransition(label="Source activity rail")
        val n by motion.animateFloat(0f,1f,infiniteRepeatable(tween(SourceGeometry.transferPeriod,easing=LinearEasing)),label="Source band")
        n
    }else .5f
    Canvas(Modifier.fillMaxWidth().height(4.dp).clipToBounds()){
        drawRect(accent.copy(alpha=.13f))
        if(fraction!=null)drawRect(accent,size=Size(size.width*v,size.height))
        else{
            val w=size.width*.4f;val x=(size.width+w)*phase-w
            val brush=Brush.horizontalGradient(0f to accent.copy(alpha=0f),.28f to accent.copy(alpha=.45f),.58f to accent,1f to accent.copy(alpha=0f),startX=0f,endX=w)
            translate(x,0f){drawPath(sourceSlant(w,size.height,.4f,.4f),brush)}
        }
    }
}

@Composable internal fun SourceCacheSegments(labels:List<String>,selected:Int,action:(Int)->Unit){
    val accent=sourceAccent(cloud=true);val reduced=sourceReduced()
    BoxWithConstraints(Modifier.fillMaxWidth().height(52.dp).background(SourceSurface)){
        val width=maxWidth/labels.size
        val inset=minOf(4.dp,width*.10f)
        val spec:AnimationSpec<Float> = if(reduced)snap()else spring(dampingRatio=.70f,stiffness=stiffness(.24))
        val x by animateFloatAsState(selected.toFloat(),spec,label="Cache selection")
        val a by animateFloatAsState(if(selected==0)0f else .18f,spec,label="Cache leading cut")
        val b by animateFloatAsState(if(selected==labels.lastIndex)0f else .18f,spec,label="Cache trailing cut")
        Canvas(Modifier.align(Alignment.CenterStart).offset(x=width*x+inset).width(width-inset*2).height(40.dp)){
            drawPath(sourceSlant(size.width,size.height,a,b),accent)
        }
        Row{
            labels.forEachIndexed{i,label->Box(Modifier.weight(1f).fillMaxHeight().selectable(selected==i,role=Role.RadioButton){action(i)},contentAlignment=Alignment.Center){
                SourceLabel(tr(label),12,color=if(selected==i)sourceInk(accent)else Color.White.copy(alpha=.75f),weight=FontWeight.Bold,lines=2)
            }}
        }
    }
}
