package dev.magictiles.android.settings

import android.graphics.BitmapFactory
import android.util.Base64
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.GenericShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.*
import androidx.compose.ui.text.style.*
import androidx.compose.ui.unit.*
import coil.compose.AsyncImage
import dev.magictiles.android.model.Appearance
import org.json.JSONObject
import kotlin.math.*

private val swiftMarkerMotion=CubicBezierEasing(.20f,.82f,.25f,1f)
private val white=Color.White
private val headerInk=Color(0xff131313)
internal val weeklyShellLine get()=Color.White.copy(alpha=.125f)

internal fun Modifier.weeklyShellSurface(k:Skin,radius:Dp,fill:Color):Modifier {
    val shape=RoundedCornerShape(radius)
    return if(k.glass)clip(shape)
        .background(fill.copy(alpha=fill.alpha*.35f))
        .background(Brush.linearGradient(listOf(white.copy(alpha=.105f),white.copy(alpha=.018f))))
        .border(.85.dp,Brush.linearGradient(listOf(white.copy(alpha=.33f),white.copy(alpha=.10f))),shape)
    else clip(shape).background(fill)
}

internal enum class WeeklyGlyph { Down, Left, Right, Close, Wave, UpRight, Bars, Columns, Clock, Spark, Upload, Download }
@Composable internal fun WeeklyMark(glyph:WeeklyGlyph,color:Color,modifier:Modifier=Modifier) {
    Canvas(modifier){
        val w=size.width;val h=size.height
        fun p(x:Float,y:Float)=Offset(w*x,h*y)
        val thick=(size.minDimension*.088f).coerceAtLeast(.75f)
        fun line(x1:Float,y1:Float,x2:Float,y2:Float)=drawLine(color,p(x1,y1),p(x2,y2),thick,StrokeCap.Round)
        fun poly(vararg coords:Pair<Float,Float>){
            val path=Path()
            coords.forEachIndexed{i,(x,y)->if(i==0)path.moveTo(w*x,h*y)else path.lineTo(w*x,h*y)}
            drawPath(path,color,style=Stroke(thick,cap=StrokeCap.Round,join=StrokeJoin.Round))
        }
        when(glyph){
            WeeklyGlyph.Down->poly(.16f to .36f,.50f to .68f,.84f to .36f)
            WeeklyGlyph.Left->poly(.65f to .14f,.34f to .50f,.65f to .86f)
            WeeklyGlyph.Right->poly(.35f to .14f,.66f to .50f,.35f to .86f)
            WeeklyGlyph.Close->{line(.18f,.18f,.82f,.82f);line(.82f,.18f,.18f,.82f)}
            WeeklyGlyph.UpRight->{line(.17f,.83f,.83f,.17f);poly(.40f to .17f,.83f to .17f,.83f to .60f)}
            WeeklyGlyph.Wave->{
                listOf(.34f,.65f,.91f,.64f,.39f).forEachIndexed{i,height->
                    val x=.13f+.185f*i;line(x,.5f-height/2f,x,.5f+height/2f)
                }
            }
            WeeklyGlyph.Bars->{
                if(size.minDimension>0f)poly(.13f to .70f,.34f to .43f,.58f to .58f,.87f to .17f)
                line(.13f,.87f,.88f,.87f)
            }
            WeeklyGlyph.Columns->{
                for(i in 0..2)drawRect(color,topLeft=p((3f+i*8f)/24f,(9f-i*3f)/24f),
                    size=Size(w*3/24f,h*(10f+i*3f)/24f))
            }
            WeeklyGlyph.Clock->{
                drawCircle(color,size.minDimension*.42f,style=Stroke(thick))
                poly(.50f to .24f,.50f to .50f,.68f to .60f)
            }
            WeeklyGlyph.Spark->{
                val path=Path().apply{
                    moveTo(w*.44f,h*.12f);cubicTo(w*.44f,h*.40f,w*.60f,h*.50f,w*.82f,h*.51f)
                    cubicTo(w*.56f,h*.53f,w*.44f,h*.73f,w*.44f,h*.93f)
                    cubicTo(w*.44f,h*.72f,w*.28f,h*.53f,w*.06f,h*.51f)
                    cubicTo(w*.30f,h*.50f,w*.44f,h*.38f,w*.44f,h*.12f);close()
                }
                drawPath(path,color,style=Stroke(thick,cap=StrokeCap.Round,join=StrokeJoin.Round))
                line(.82f,.04f,.82f,.31f);line(.69f,.175f,.96f,.175f)
            }
            WeeklyGlyph.Upload,WeeklyGlyph.Download->{
                poly(.28f to .43f,.17f to .43f,.17f to .89f,.83f to .89f,.83f to .43f,.72f to .43f)
                line(.50f,.14f,.50f,.67f)
                if(glyph==WeeklyGlyph.Upload)poly(.33f to .32f,.50f to .13f,.67f to .32f)
                else poly(.33f to .49f,.50f to .68f,.67f to .49f)
            }
        }
    }
}

internal fun weeklyPath(m:WeeklyTabMetrics,w:Float,h:Float):Path {
    val scale=w/m.width;val yScale=h/m.height
    val top=m.topRadius*scale
    val topY=m.topRadius*yScale
    val bottom=m.bottomRadius*scale
    val bottomY=m.bottomRadius*yScale
    val taper=m.taper*scale
    return Path().apply {
        moveTo(top,0f);lineTo(w-top,0f);quadraticTo(w,0f,w,topY)
        lineTo(w-taper,h-bottomY);quadraticTo(w-taper,h,w-taper-bottom,h)
        lineTo(taper+bottom,h);quadraticTo(taper,h,taper,h-bottomY)
        lineTo(0f,topY);quadraticTo(0f,0f,top,0f);close()
    }
}
@Composable internal fun WeeklyHandleChrome(progress:Float,k:Skin,modifier:Modifier=Modifier) {
    val m=weeklyTabMetrics(progress,k.apple,k.glass)
    val shape=GenericShape{size,_ -> addPath(weeklyPath(m,size.width,size.height))}
    Box(modifier){
        Box(Modifier.align(Alignment.TopCenter).offset(y=m.y.dp).size(m.width.dp,m.height.dp)
            .graphicsLayer{alpha=m.plateAlpha}
            .shadow(8.dp,shape,clip=false,ambientColor=Color.Black.copy(alpha=m.shadowAlpha),spotColor=Color.Black.copy(alpha=m.shadowAlpha))
            .background(Brush.verticalGradient(listOf(white,Color(m.shade,m.shade,m.shade))),shape))
        Row(Modifier.align(Alignment.TopCenter).offset(y=m.titleY.dp).graphicsLayer{alpha=m.titleAlpha},
            horizontalArrangement=Arrangement.spacedBy(7.dp),verticalAlignment=Alignment.CenterVertically){
            WeeklyMark(WeeklyGlyph.Wave,headerInk,Modifier.size(14.dp))
            Text(tr("Recap").let{if(k.apple)it else it.uppercase()},color=headerInk,fontSize=14.sp,lineHeight=17.sp,
                fontWeight=if(k.apple)FontWeight.Bold else FontWeight.Black,maxLines=1)
            WeeklyMark(WeeklyGlyph.Down,headerInk,Modifier.size(10.dp))
        }
        Box(Modifier.align(Alignment.TopCenter).offset(y=m.gripY.dp).size(m.gripWidth.dp,3.dp).background(headerInk.copy(alpha=.65f),CircleShape))
    }
}

@Composable internal fun WeeklySettingsTitle(page:String,k:Skin,back:()->Unit) {
    val root=page=="Settings"
    Row(Modifier.fillMaxWidth().heightIn(min=if(root)64.dp else 44.dp),horizontalArrangement=Arrangement.spacedBy(12.dp),verticalAlignment=Alignment.Bottom){
        if(!root){
            Box(Modifier.size(44.dp).then(if(k.apple)Modifier else Modifier.background(k.panel))
                .clickable(onClick=back).semantics{contentDescription="Back"},contentAlignment=Alignment.Center){
                WeeklyMark(WeeklyGlyph.Left,if(k.apple)white else k.accent,Modifier.size(18.dp))
            }
        }
        Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(5.dp)) {
            if(!k.apple)Text("MAGIC TILES / SPECTRUM",color=k.muted,fontSize=11.sp,lineHeight=13.sp,letterSpacing=1.5.sp,fontWeight=FontWeight.Bold,maxLines=1)
            Text(tr(page).let{if(k.apple)it else it.uppercase()},color=k.ink,
                fontSize=(if(k.apple)if(root)34 else 28 else if(root)32 else 26).sp,
                letterSpacing=(if(k.apple)-.5f else -.6f).sp,
                fontWeight=if(k.apple)FontWeight.Bold else FontWeight.Black,fontStyle=if(k.apple)FontStyle.Normal else FontStyle.Italic,
                maxLines=1,overflow=TextOverflow.Ellipsis)
        }
    }
}

@Composable internal fun WeeklyAppearanceChoices(selected:Int,compact:Boolean,motion:Boolean,choose:(Int)->Unit) {
    val k=skin()
    val labels=Appearance.entries.map{it.label}
    val radius=if(k.glass)100.dp else if(k.apple)11.dp else 0.dp
    BoxWithConstraints(Modifier.fillMaxWidth().weeklyShellSurface(k,radius,if(k.apple)Color(0xff242426)else k.panel).padding(4.dp)) {
        val slot=maxWidth/3
        val x by animateDpAsState(slot*selected,if(motion)tween(310,easing=swiftMarkerMotion)else snap(),label="Appearance marker")
        val m=Modifier.offset(x=x).size(slot,44.dp)
        if(k.glass){
            Box(m.shadow(4.dp,CircleShape,ambientColor=Color.Black.copy(alpha=.07f),spotColor=Color.Black.copy(alpha=.07f))
                .background(Brush.linearGradient(listOf(white.copy(alpha=.27f),white.copy(alpha=.14f))),CircleShape)
                .border(.7.dp,white.copy(alpha=.27f),CircleShape))
        }else if(k.apple){
            val corner=RoundedCornerShape(9.dp)
            Box(m.shadow(2.5.dp,corner).background(Color(0xff56565b),corner))
        }else Canvas(m){
            val slant=.08f*size.width
            val l=if(selected==0)0f else slant
            val r=if(selected==2)0f else slant
            val path=Path().apply{moveTo(l,0f);lineTo(size.width,0f);lineTo(size.width-r,size.height);lineTo(0f,size.height);close()}
            drawPath(path,white)
        }
        Row(Modifier.height(44.dp)){
            labels.forEachIndexed{i,label->
                Box(Modifier.weight(1f).fillMaxHeight().selectable(selected==i,role=Role.RadioButton){choose(i)}
                    .testTag("music.appearance.$i"),contentAlignment=Alignment.Center){
                    Text(label,fontSize=(if(compact)12 else 13).sp,lineHeight=16.sp,letterSpacing=(-.15).sp,fontWeight=FontWeight.SemiBold,maxLines=1,
                        overflow=TextOverflow.Ellipsis,color=if(k.apple)if(selected==i)white else Color(0xffeeeef0) else if(selected==i)headerInk else k.muted)
                }
            }
        }
    }
}

@Composable internal fun WeeklyAppearanceLink(onClick:()->Unit) {
    val k=skin()
    Row(Modifier.fillMaxWidth().height(44.dp).clickable(onClick=onClick),
        horizontalArrangement=Arrangement.spacedBy(8.dp),verticalAlignment=Alignment.CenterVertically){
        Text(tr("Appearance").let{if(k.glass)it else it.uppercase()},color=k.muted,fontSize=(if(k.glass)17 else 12).sp,
            letterSpacing=(if(k.apple).2f else 1.4f).sp,fontWeight=FontWeight.SemiBold,maxLines=1)
        WeeklyMark(WeeklyGlyph.Right,k.muted,Modifier.size(if(k.glass)16.dp else 11.dp))
    }
}

private data class Star(val x:Double,val y:Double,val size:Double,val period:Double,val phase:Double)
private val weeklyStars=run {
    var seed=305L
    fun sample():Double {seed=(seed*1664525L+1013904223L) and 0xffffffffL;return seed/4294967296.0}
    List(36){Star(sample(),sample(),sample(),sample(),sample())}
}
@Composable private fun WeeklyStars(moving:Boolean,modifier:Modifier) {
    var time by remember { mutableDoubleStateOf(0.0) }
    LaunchedEffect(moving){
        if(!moving){time=0.0;return@LaunchedEffect}
        val start=withInfiniteAnimationFrameNanos{it}
        var last=0L
        while(true){
            val now=withInfiniteAnimationFrameNanos{it}
            if(now-last>=33_333_333){time=(now-start)/1_000_000_000.0;last=now}
        }
    }
    Canvas(modifier){
        val s=time
        val b=(.5-.5*cos(s*PI/13)).toFloat()
        withTransform({
            translate(size.width*(.72f+.01f*b),size.height*(.61f+.07f*b))
            rotate(-7f*b,Offset.Zero);scale(1+.09f*b,1+.09f*b,Offset.Zero)
        }){
            fun node(x:Float,y:Float)=Offset((x/370f-.72f)*size.width,(y/200f-.61f)*size.height)
            repeat(13){i->
                val a=node(75f,219f+i*2);val b1=node(178f,100f-i*3);val b2=node(244f,247f-i*6);val c=node(396f,9f+i*3)
                val path=Path().apply{moveTo(a.x,a.y);cubicTo(b1.x,b1.y,b2.x,b2.y,c.x,c.y)}
                drawPath(path,white.copy(alpha=.72f*(.06f+i*.011f)),style=Stroke(.7.dp.toPx()))
            }
        }
        weeklyStars.forEachIndexed{i,star->
            val phase=(1-cos(PI*(s+6*star.phase)/(3+5*star.period)))*.5
            val ray=i%8==0
            val d=((if(ray)star.size*7+5 else star.size*1.8+.65)*(.8+.43*phase)).dp.toPx()
            val x=(star.x*.74+.24).toFloat()*size.width+(10*phase-4).dp.toPx()
            val y=(star.y*.97).toFloat()*size.height+(6-14*phase).dp.toPx()
            val color=white.copy(alpha=(.14+.76*sin(phase*2.5)).toFloat())
            if(ray){
                val p=Path().apply{
                    repeat(8){n->
                        val angle=n*PI/4;val r=if(n%2==0)d/2 else d/9
                        val px=x+d/2+cos(angle).toFloat()*r;val py=y+d/2+sin(angle).toFloat()*r
                        if(n==0)moveTo(px,py)else lineTo(px,py)
                    };close()
                };drawPath(p,color)
            }else drawCircle(color,d/2,Offset(x+d/2,y+d/2))
        }
    }
}

private fun weeklyAvatarHue(value:String):Float {
    var hash=2166136261L
    value.toByteArray(Charsets.UTF_8).forEach{b->hash=((hash xor (b.toLong() and 255L))*16777619L) and 0xffffffffL}
    return ((hash%100003L)%360L).toFloat()
}
@Composable internal fun WeeklyProfileAvatar(profile:JSONObject?,size:Dp,border:Dp,pad:Dp=0.dp,modifier:Modifier=Modifier) {
    val name=profile?.optString("nickname").orEmpty().trim()
    val id=profile?.optString("id").orEmpty()
    val jpeg=profile?.optString("avatarJpeg").orEmpty()
    val symbol=profile?.optString("avatar").orEmpty().ifBlank{"music.note"}
    val tint=remember(id,name,symbol){Color.hsv(weeklyAvatarHue(id.ifBlank{name.ifBlank{symbol}}),.62f,.82f)}
    val picture=remember(jpeg){
        if(jpeg.length !in 60..32768)null else runCatching{
            val data=Base64.decode(jpeg,Base64.DEFAULT)
            val bounds=BitmapFactory.Options().apply{inJustDecodeBounds=true}
            BitmapFactory.decodeByteArray(data,0,data.size,bounds)
            if(bounds.outWidth !in 1..256||bounds.outHeight !in 1..256)null else BitmapFactory.decodeByteArray(data,0,data.size)?.asImageBitmap()
        }.getOrNull()
    }
    val inside=(size-pad*2).coerceAtLeast(1.dp)
    Box(modifier.size(size).then(if(border>0.dp)Modifier.border(border,white,CircleShape)else Modifier),contentAlignment=Alignment.Center){
        Box(Modifier.size(inside).clip(CircleShape).background(Brush.linearGradient(listOf(tint,tint.copy(alpha=.35f)))),contentAlignment=Alignment.Center){
            if(picture!=null)Image(picture,null,Modifier.fillMaxSize(),contentScale=ContentScale.Crop)
            else if(name.isNotEmpty()){
                val text=name.codePoints().findFirst().orElse(0)
                Text(String(Character.toChars(text)).uppercase(),color=white,fontSize=(inside.value*.49f).sp,fontWeight=FontWeight.Black,maxLines=1)
            }else Canvas(Modifier.size(inside*.42f)){
                val unit=this.size.minDimension
                drawCircle(white,unit*.45f,style=Stroke(unit*.075f))
                drawCircle(white,unit*.13f,Offset(unit*.5f,unit*.41f))
                drawOval(white,topLeft=Offset(unit*.25f,unit*.57f),size=Size(unit*.5f,unit*.26f))
            }
        }
    }
}

@Composable internal fun WeeklyProfileBanner(
    profile:JSONObject?,k:Skin,compact:Boolean,motion:Boolean,avatarHidden:Boolean,
    modifier:Modifier=Modifier,onClick:()->Unit,avatarBounds:(Offset,Float)->Unit,
) {
    val classic=k.apple&&!k.glass
    val shape=RoundedCornerShape(if(k.glass)32.dp else k.radius)
    BoxWithConstraints(modifier.fillMaxWidth().height(if(compact)136.dp else 168.dp)
        .clip(shape).background(if(classic)Brush.verticalGradient(listOf(Color(0xff161616),Color(0xff161616)))else
            Brush.linearGradient(listOf(Color(0xff3c3c3c),Color(0xff1a1a1a),Color(0xff040404),Color(0xff090909))))
        .then(if(classic)Modifier else Modifier.border(1.dp,white.copy(alpha=.22f),shape)).clickable(onClick=onClick)){
        val avatarSize=(maxWidth*(if(classic).21f else .26f)).coerceIn(if(classic)66.dp else 80.dp,if(classic)89.dp else 103.dp)
        if(!classic)WeeklyStars(motion,Modifier.matchParentSize())
        val face=Modifier.onGloballyPositioned{avatarBounds(it.positionInRoot(),it.size.width.toFloat())}
            .alpha(if(avatarHidden)0f else 1f).testTag("weekly.reveal.avatar.banner")
        Row(Modifier.matchParentSize().padding(horizontal=if(k.glass)22.dp else 18.dp),horizontalArrangement=Arrangement.spacedBy(if(classic)15.dp else 10.dp),verticalAlignment=Alignment.CenterVertically){
            if(classic)WeeklyProfileAvatar(profile,avatarSize,0.dp,4.dp,face)
            Column(Modifier.weight(1f)){
                if(!k.apple)Text(tr("Player profile").uppercase(),color=white,fontWeight=FontWeight.Bold,fontSize=10.sp,lineHeight=12.sp,
                    letterSpacing=1.65.sp,maxLines=1,modifier=Modifier.padding(bottom=13.dp))
                Text(profile?.optString("nickname")?.ifBlank{null}?:tr("Profile"),color=white,fontSize=(if(classic)26 else if(k.glass)31 else 32).sp,
                    letterSpacing=(-1.1).sp,fontWeight=if(k.apple)FontWeight.Bold else FontWeight.Black,maxLines=1,overflow=TextOverflow.Ellipsis)
                profile?.optString("username")?.takeIf{it.isNotBlank()}?.let{
                    Text("@"+it,color=k.muted,fontSize=13.sp,lineHeight=15.sp,maxLines=1,overflow=TextOverflow.Ellipsis,modifier=Modifier.padding(top=8.dp))
                }
                Row(Modifier.padding(top=14.dp),horizontalArrangement=Arrangement.spacedBy(6.dp),verticalAlignment=Alignment.CenterVertically){
                    Text(tr("My profile"),color=if(classic)k.accent else white,fontSize=13.sp,lineHeight=15.sp,fontWeight=FontWeight.SemiBold,maxLines=1)
                    if(!classic)WeeklyMark(WeeklyGlyph.UpRight,white,Modifier.size(13.dp))
                }
            }
            if(classic)WeeklyMark(WeeklyGlyph.Right,k.muted,Modifier.size(14.dp))
            else WeeklyProfileAvatar(profile,avatarSize,2.dp,4.dp,face)
        }
    }
}

@Composable internal fun WeeklyRecapHeader(k:Skin,width:Dp,padding:Dp,alpha:Float,ready:Boolean,drag:Modifier,close:()->Unit,modifier:Modifier=Modifier) {
    val classic=k.apple&&!k.glass
    Row(modifier.fillMaxWidth().height(64.dp).testTag("weekly.reveal.header").alpha(alpha)
        .then(if(ready)Modifier else Modifier.clearAndSetSemantics{}).padding(horizontal=padding),verticalAlignment=Alignment.CenterVertically){
        Row(Modifier.weight(1f).fillMaxHeight().then(if(ready)drag else Modifier),
            horizontalArrangement=Arrangement.spacedBy(if(width<=370.dp)8.dp else 12.dp),verticalAlignment=Alignment.CenterVertically){
            Spacer(Modifier.width(36.dp))
            Text(tr("Weekly recap").let{if(k.apple)it else it.uppercase()},Modifier.weight(1f).semantics{heading()},
                color=white,fontSize=(if(classic)18f else (width.value*.056f).coerceIn(19f,24f)).sp,letterSpacing=(-.45).sp,
                fontWeight=if(k.apple)FontWeight.Bold else FontWeight.Black,fontStyle=if(k.apple)FontStyle.Normal else FontStyle.Italic,
                textAlign=if(classic)TextAlign.Center else TextAlign.Start,maxLines=1,overflow=TextOverflow.Ellipsis)
        }
        Box(Modifier.size(44.dp).weeklyShellSurface(k,if(k.apple)22.dp else 0.dp,k.panel)
            .semantics{contentDescription="Close recap"}.clickable(enabled=ready,onClick=close),contentAlignment=Alignment.Center){
            WeeklyMark(WeeklyGlyph.Close,white,Modifier.size(17.dp))
        }
    }
}
@Composable internal fun WeeklyGlassBackdrop(uri:String?,alpha:Float,modifier:Modifier=Modifier){
    if(uri==null||alpha<=0f)return
    val color=remember{ColorFilter.colorMatrix(ColorMatrix().apply{setToSaturation(1.7f)})}
    Box(modifier.graphicsLayer{this.alpha=alpha}){
        AsyncImage(uri,null,Modifier.matchParentSize().blur(56.dp).alpha(.37f),contentScale=ContentScale.Crop,colorFilter=color)
        Box(Modifier.matchParentSize().background(Brush.verticalGradient(listOf(Color.Transparent,Color.Black.copy(alpha=.83f)))))
    }
}

@Composable internal fun WeeklySectionLabel(key:String,k:Skin,compact:Boolean) {
    Text(tr(key).let{if(k.glass)it else it.uppercase()},color=if(k.glass)k.ink else k.muted,
        fontSize=(if(k.glass)17 else if(k.apple)12 else 11).sp,
        lineHeight=(if(k.glass)20 else 14).sp,
        letterSpacing=(if(k.glass)-.25f else if(k.apple).28f else 1.6f).sp,
        fontWeight=if(k.apple&&!k.glass)FontWeight.Medium else if(k.glass)FontWeight.SemiBold else FontWeight.Bold,
        modifier=Modifier.padding(start=if(k.apple)14.dp else 0.dp,
            top=(if(compact)12 else if(k.glass)24 else if(k.apple)30 else 26).dp,bottom=if(compact)7.dp else 10.dp)
            .semantics{heading()})
}

@Composable internal fun WeeklyPreferenceGroup(
    compare:Boolean,hours:Boolean,animate:Boolean,reduced:Boolean,compact:Boolean,k:Skin,update:(String,Boolean)->Unit,
){
    WeeklySectionLabel("Weekly music statistics",k,compact)
    Column(Modifier.fillMaxWidth().then(if(k.apple)Modifier.weeklyShellSurface(k,k.radius,k.panel)else Modifier),
        verticalArrangement=Arrangement.spacedBy(if(k.apple)0.dp else if(compact)5.dp else 10.dp)){
        WeeklyPreferenceRow("Weekly compare weeks",if(k.glass)WeeklyGlyph.Bars else WeeklyGlyph.Columns,Color(0xfff13c5b),compare,true,animate&&!reduced,k,compact){update("weeklyCompare",it)}
        WeeklyGroupDivider(k)
        WeeklyPreferenceRow("Weekly time in hours",WeeklyGlyph.Clock,Color(0xff626169),hours,true,animate&&!reduced,k,compact){update("weeklyHours",it)}
        WeeklyGroupDivider(k)
        WeeklyPreferenceRow(if(reduced)"Weekly system animations off" else "Weekly animations",WeeklyGlyph.Spark,Color(0xff9751db),
            animate&&!reduced,!reduced,animate&&!reduced,k,compact){update("weeklyMotion",it)}
    }
}

@Composable internal fun WeeklyGroupDivider(k:Skin){
    if(k.apple)Box(Modifier.fillMaxWidth().padding(start=56.dp).height(1.dp).background(weeklyShellLine))
}
@Composable private fun WeeklyPreferenceRow(
    title:String,glyph:WeeklyGlyph,color:Color,value:Boolean,enabled:Boolean,motion:Boolean,k:Skin,compact:Boolean,change:(Boolean)->Unit,
) {
    Row(Modifier.fillMaxWidth().heightIn(min=(if(compact)44 else if(k.glass)60 else if(k.apple)57 else 56).dp)
        .then(if(k.apple)Modifier else Modifier.background(k.panel))
        .alpha(if(enabled)1f else .6f)
        .toggleable(value=value, enabled=enabled,role=Role.Switch,onValueChange=change)
        .padding(horizontal=(if(compact)10 else if(k.glass)16 else if(k.apple)14 else 13).dp),
        horizontalArrangement=Arrangement.spacedBy(if(compact)8.dp else 13.dp),verticalAlignment=Alignment.CenterVertically){
        if(!k.apple)Box(Modifier.size(2.dp,31.dp).background(white))
        Box(Modifier.size(if(k.apple)29.dp else 22.dp).then(if(k.apple)Modifier.background(color,RoundedCornerShape(if(k.glass)10.dp else 7.dp))else Modifier),
            contentAlignment=Alignment.Center){
            WeeklyMark(glyph,white,Modifier.size(if(k.apple)19.dp else 22.dp))
        }
        Text(tr(title),Modifier.weight(1f),color=k.ink,
            fontSize=(if(compact)14 else if(k.apple)16 else 15).sp,letterSpacing=(-.24).sp,
            fontWeight=if(k.apple)FontWeight.Medium else FontWeight.SemiBold)
        val track=if(k.apple)if(value)Color(0xff34c759) else Color(0xff3a3a3c) else if(value)white else Color(0xff4b4d48)
        val step=(if(k.glass)16 else if(k.apple)20 else 19).dp
        val x by animateDpAsState(if(value)step else 0.dp,if(motion)spring(dampingRatio=.82f,stiffness=410f)else snap(),label="Statistics switch")
        val trackCorner=RoundedCornerShape(if(k.apple)24.dp else 2.dp)
        val thumbCorner=RoundedCornerShape(if(k.apple)20.dp else 1.dp)
        Box(Modifier.size((if(k.glass)54 else if(k.apple)50 else 44).dp,(if(k.glass)29 else if(k.apple)30 else 25).dp)
            .background(track,trackCorner),contentAlignment=Alignment.CenterStart){
            Box(Modifier.offset(x=x+(if(k.apple&&!k.glass)2 else 3).dp)
                .size((if(k.glass)32 else if(k.apple)26 else 19).dp,(if(k.glass)23 else if(k.apple)26 else 19).dp)
                .shadow(if(k.apple)3.dp else 0.dp,thumbCorner,clip=false)
                .background(if(value&&!k.apple)Color(0xff161916)else white,thumbCorner))
        }
    }
}

@Composable internal fun WeeklyBackupRow(title:String,mark:WeeklyGlyph,k:Skin,compact:Boolean,enabled:Boolean,onClick:()->Unit){
    Row(Modifier.fillMaxWidth().heightIn(min=if(compact)44.dp else 56.dp)
        .then(if(k.apple)Modifier else Modifier.background(k.panel)).clickable(enabled=enabled,onClick=onClick)
        .padding(horizontal=14.dp),horizontalArrangement=Arrangement.spacedBy(13.dp),verticalAlignment=Alignment.CenterVertically){
        Box(Modifier.width(29.dp),contentAlignment=Alignment.Center){WeeklyMark(mark,k.accent,Modifier.size(20.dp))}
        Text(tr(title),Modifier.weight(1f),color=k.accent,fontSize=15.sp,fontWeight=FontWeight.SemiBold)
    }
}
