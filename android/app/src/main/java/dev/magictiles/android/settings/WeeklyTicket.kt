package dev.magictiles.android.settings
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import coil.compose.AsyncImage
import java.security.MessageDigest
import java.util.Locale
import kotlin.math.*

internal fun weeklyTone(w:WeekReport):Color {
    val artist=w.artists.firstOrNull()?.title.orEmpty().trim().lowercase(Locale.ROOT)
    return if(artist.isBlank())Color(0xffdcf8a5)else listOf(Color(0xffffc3d5),Color(0xffdcf8a5),Color(0xffffd58c),Color(0xff9fe8cf))[(MessageDigest.getInstance("SHA-256").digest(("weekly:"+artist).toByteArray())[0].toInt() and 255)%4]
}

internal val LocalWeeklyRevealProgress=compositionLocalOf{1f}

@Composable internal fun WeeklyTicket(w:WeekReport,p:WeekReport,compare:Boolean,hours:Boolean,motion:Boolean,art:Map<String,String>,onWeek:(Int)->Unit,onStory:()->Unit){
    val k=skin()
    val content=if(k.apple)k.ink else Color(0xff111310)
    val tone=remember(w.artists.firstOrNull()?.title){weeklyTone(w)}
    val front=w.tracks.getOrNull(0)?.let{art[coverKey(it.artworkId)]}
    val back=secondStoryCover(w)?.let{art[coverKey(it.artworkId)]}
    val view=LocalConfiguration.current
    val landscape=view.screenHeightDp<=510 && view.screenWidthDp>=540
    val compact=landscape||view.screenWidthDp<=370
    val edge=if(compact)12.dp else if(k.glass)18.dp else 16.dp
    val numberSize=weeklyNumberSize(view.screenWidthDp,landscape,hours)
    val headerHeight=(if(k.apple)19f else 13.5f).dp
    val mainHeight=headerHeight+(if(compact&&landscape)24 else if(!compact&&k.glass)37 else 32).dp+(if(hours)25 else 14).dp+(numberSize*1.12f+19f).dp
    val move by rememberUpdatedState(onWeek)
    val reveal=LocalWeeklyRevealProgress.current
    val wasOpening=remember(w.first){reveal < 1f}
    var started by remember(w.first){mutableStateOf(false)}
    LaunchedEffect(w.first){started=true}
    val clockValue by animateIntAsState(if(started)w.minutes else 0,if(motion)tween(630,easing=Easing{val v=1f-it;1f-v*v*v*v})else snap(),label="Listening minutes")
    val displayed=weeklyVisibleMinutes(w.minutes,reveal,clockValue,wasOpening,motion)
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(k.radius)).background(if(k.apple)k.panel else Color(0xfff0efe7))){
        BoxWithConstraints(Modifier.fillMaxWidth().height(mainHeight).clipToBounds().pointerInput(w.first){
            awaitEachGesture {
                val down=awaitFirstDown(requireUnconsumed=false)
                var end=down.position;var invalid=false
                do { val event=awaitPointerEvent(PointerEventPass.Final)
                    if(event.changes.size!=1){invalid=true;break}
                    val p=event.changes.first()
                    if(p.id!=down.id){invalid=true;break}
                    end=p.position
                }while(p.pressed)
                if(!invalid) {
                    val delta=end-down.position
                    val direction=weeklySwipe(delta.x/density,delta.y/density)
                    if(direction!=0)move(direction)
                }
            }
        }){
            val side=maxWidth*.26f
            Column(Modifier.width(maxWidth*.61f).padding(start=edge,top=if(compact&&landscape)12.dp else if(!compact&&k.glass)22.dp else if(compact)16.dp else 17.dp)){
                val title=tr("Time in music")
                Text(if(k.apple)title else title.uppercase(view.locales[0]),Modifier.heightIn(min=headerHeight),
                    color=if(k.apple)content.copy(alpha=.76f)else content,fontWeight=if(k.apple)FontWeight.Medium else FontWeight.ExtraBold,
                    fontSize=if(k.apple)14.sp else 10.sp,letterSpacing=if(k.apple)(-.1).sp else 1.32.sp,maxLines=1)
                Spacer(Modifier.height(if(hours)14.dp else 9.dp))
                Row(Modifier.fillMaxWidth().height((numberSize*1.12f).dp).semantics(mergeDescendants=true){},
                    horizontalArrangement=Arrangement.spacedBy(if(hours)4.dp else 7.dp)){
                    val parts=if(hours) listOf((displayed/60).toString() to tr("hr"), "%02d".format(view.locales[0],displayed%60) to tr("min"))
                        else listOf(java.text.NumberFormat.getIntegerInstance(view.locales[0]).format(displayed) to tr("min"))
                    parts.forEach{(n,u)->
                        Text(n,Modifier.alignByBaseline(),fontSize=numberSize.sp,lineHeight=(numberSize*1.06f).sp,letterSpacing=(-numberSize*(if(k.apple).052f else .045f)).sp,
                            fontWeight=FontWeight.ExtraBold,fontStyle=if(k.apple)FontStyle.Normal else FontStyle.Italic,color=content,maxLines=1,softWrap=false)
                        Text(u,Modifier.alignByBaseline(),fontSize=(numberSize*.35f).sp,letterSpacing=(-.6).sp,fontWeight=FontWeight.Bold,
                            fontStyle=if(k.apple)FontStyle.Normal else FontStyle.Italic,color=content,maxLines=1,softWrap=false)
                    }
                }
                Spacer(Modifier.height(if(hours)11.dp else 5.dp))
                val diff=w.minutes-p.minutes
                val delta=if(p.minutes>0)(diff*100.0/p.minutes).let{if(it<0)-(-it).roundToInt()else it.roundToInt()}else 0
                val detail=if(compare)(if(diff>0)"↗ " else if(diff<0)"↘ "else "→ ")+(if(p.minutes==0&&diff>0)"—"else (if(delta>0)"+"else "")+delta+"%") else trackCount(w.tracks.size)
                Text(detail+"  "+tr("this week"),Modifier.testTag(if(compare)"weekly.ticket.delta" else "weekly.ticket.trackCount"),color=if(k.apple)k.accent else content,fontSize=if(compact)10.sp else 12.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
            }
            Box(Modifier.offset(x=maxWidth*.786f-side/2,y=mainHeight/2-side*.46f).size(side),contentAlignment=Alignment.Center){
                Box(Modifier.offset(x=side*.087f,y=side*.022f).rotate(12f).size(side*.79f).background(Color.DarkGray,RoundedCornerShape(6.dp))){if(back!=null)AsyncImage(back,null,Modifier.fillMaxSize().clip(RoundedCornerShape(6.dp)),contentScale=ContentScale.Crop)}
                if(k.glass||!k.apple)Canvas(Modifier.offset(x=side*.109f,y=-side*.065f).size(side*.815f)){drawCircle(Color(0xff19191b));repeat(7){i->drawCircle(Color.LightGray.copy(alpha=.21f),size.width*(.20f+i*.042f),style=Stroke(1f))};drawCircle(tone,size.width*.16f)}
                Box(Modifier.offset(x=-side*.076f,y=side*.033f).rotate(if(k.apple&&!k.glass)0f else -9f).size(side*.71f).clip(RoundedCornerShape(if(k.apple)6.dp else 0.dp)).background(Brush.linearGradient(listOf(tone,Color(0xff2e3332)))),contentAlignment=Alignment.Center){
                    if(front!=null)AsyncImage(front,null,Modifier.fillMaxSize(),contentScale=ContentScale.Crop)else Text("♫",color=Color.White,fontWeight=FontWeight.Bold,fontSize=22.sp)
                }
            }
        }
        Canvas(Modifier.fillMaxWidth().height(1.dp)){
            val pad=edge.toPx()
            drawLine(content.copy(alpha=if(k.apple).18f else .35f),Offset(pad,size.height/2),Offset(size.width-pad,size.height/2),1.dp.toPx(),
                pathEffect=if(k.apple)null else PathEffect.dashPathEffect(floatArrayOf(3.dp.toPx(),3.dp.toPx())))
            if(!k.apple){
                drawCircle(k.base,7.5.dp.toPx(),Offset(0f,0f))
                drawCircle(k.base,7.5.dp.toPx(),Offset(size.width,0f))
            }
        }
        Row(Modifier.fillMaxWidth().padding(horizontal=if(landscape)10.dp else if(compact)12.dp else 16.dp,vertical=if(landscape)8.dp else if(k.apple)13.dp else 10.dp),
            horizontalArrangement=Arrangement.spacedBy(if(compact)5.dp else 12.dp),verticalAlignment=Alignment.CenterVertically){
            listOf(w.plays to "Weekly plays",w.tracks.size to "Weekly tracks").forEach{(n,s)->
                Column(Modifier.weight(1f).semantics(mergeDescendants=true){},verticalArrangement=Arrangement.spacedBy(2.dp)){
                    Text(n.toString(),color=content,fontWeight=FontWeight.Bold,fontSize=if(compact)18.sp else 20.sp,maxLines=1)
                    Text(tr(s),color=if(k.apple)content.copy(alpha=.78f)else content,fontWeight=FontWeight.Medium,fontSize=if(compact)10.sp else 11.sp,
                        maxLines=1,overflow=TextOverflow.Ellipsis)
                }
            }
            val enabled=w.tracks.isNotEmpty()
            val cut=with(androidx.compose.ui.platform.LocalDensity.current){11.dp.toPx()}
            val shape=if(k.apple)CircleShape else remember(cut){ GenericShape { s,_ ->
                moveTo(0f,0f);lineTo(s.width,0f);lineTo(s.width,s.height-cut)
                lineTo(s.width-cut,s.height);lineTo(0f,s.height);close()
            }}
            val storyInk=if(k.apple&&!k.glass)k.accent else Color.White
            Row(Modifier.alpha(if(enabled)1f else .55f).clip(shape).background(if(k.apple)k.accent.copy(alpha=.16f)else content)
                .clickable(enabled=enabled,role=Role.Button,onClick=onStory).testTag("weekly.story")
                .heightIn(min=44.dp).padding(horizontal=if(compact)10.dp else 15.dp),
                horizontalArrangement=Arrangement.spacedBy(6.dp),verticalAlignment=Alignment.CenterVertically){
                Canvas(Modifier.size(10.dp)){drawPath(Path().apply{moveTo(0f,0f);lineTo(size.width,size.height/2);lineTo(0f,size.height);close()},storyInk)}
                Text(tr("Weekly story"),color=storyInk,fontSize=if(compact)12.sp else 13.sp,fontWeight=FontWeight.Bold,maxLines=1)
            }
        }
    }
}
