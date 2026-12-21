package dev.magictiles.android.settings
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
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

@Composable internal fun WeeklyTicket(w:WeekReport,p:WeekReport,compare:Boolean,hours:Boolean,motion:Boolean,art:Map<String,String>,onWeek:(Int)->Unit,onStory:()->Unit){
    val k=skin()
    val content=if(k.apple)k.ink else Color(0xff111310)
    val artist=w.artists.firstOrNull()?.title.orEmpty().trim().lowercase(Locale.ROOT)
    val tone=if(artist.isBlank())Color(0xffdcf8a5)else listOf(Color(0xffffc3d5),Color(0xffdcf8a5),Color(0xffffd58c),Color(0xff9fe8cf))[(MessageDigest.getInstance("SHA-256").digest(("weekly:"+artist).toByteArray())[0].toInt() and 255)%4]
    val front=w.tracks.getOrNull(0)?.let{art[coverKey(it.artworkId)]}
    val back=secondStoryCover(w)?.let{art[coverKey(it.artworkId)]}
    var started by remember(w.first){mutableStateOf(false)};LaunchedEffect(w.first){started=true}
    val displayed by animateIntAsState(if(started)w.minutes else 0,if(motion)tween(630,easing=FastOutSlowInEasing)else snap(),label="Listening minutes")
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(k.radius)).background(if(k.apple)k.panel else Color(0xfff0efe7))){
        Row(Modifier.fillMaxWidth().pointerInput(w.first){var dx=0f;detectHorizontalDragGestures(onDragStart={dx=0f},onDragCancel={dx=0f},onDragEnd={if(abs(dx)>46.dp.toPx())onWeek(if(dx<0)1 else -1)}){_,delta->dx+=delta}}.padding(16.dp),verticalAlignment=Alignment.CenterVertically){
            Column(Modifier.weight(1f)){Text(tr("Time in music"),color=content,fontWeight=FontWeight.Bold,fontSize=13.sp)
                Text(if(hours)"${displayed/60} "+tr("hr")+" %02d ".format(displayed%60)+tr("min")else "$displayed "+tr("min"),fontWeight=FontWeight.Black,fontSize=(if(hours)29 else 39).sp,color=content)
                val diff=w.minutes-p.minutes
                val delta=if(p.minutes>0)(diff*100.0/p.minutes).let{if(it<0)-(-it).roundToInt()else it.roundToInt()}else 0
                val detail=if(compare)(if(diff>0)"↗ " else if(diff<0)"↘ "else "→ ")+(if(p.minutes==0&&diff>0)"—"else (if(delta>0)"+"else "")+delta+"%") else trackCount(w.tracks.size)
                Text(detail+"  "+tr("this week"),Modifier.testTag(if(compare)"weekly.ticket.delta" else "weekly.ticket.trackCount"),color=if(k.apple)k.accent else content,fontSize=12.sp,maxLines=2)
            }
            Box(Modifier.size(92.dp),contentAlignment=Alignment.Center){
                Box(Modifier.offset(x=8.dp,y=2.dp).rotate(12f).size(73.dp).background(Color.DarkGray,RoundedCornerShape(6.dp))){if(back!=null)AsyncImage(back,null,Modifier.fillMaxSize().clip(RoundedCornerShape(6.dp)),contentScale=ContentScale.Crop)}
                if(k.glass||!k.apple)Canvas(Modifier.offset(x=10.dp,y=-6.dp).size(75.dp)){drawCircle(Color(0xff19191b));repeat(7){i->drawCircle(Color.LightGray.copy(alpha=.21f),size.width*(.20f+i*.042f),style=Stroke(1f))};drawCircle(tone,size.width*.16f)}
                Box(Modifier.offset(x=(-7).dp,y=3.dp).rotate(if(k.apple&&!k.glass)0f else -9f).size(65.dp).clip(RoundedCornerShape(if(k.apple)6.dp else 0.dp)).background(Brush.linearGradient(listOf(tone,Color(0xff2e3332)))),contentAlignment=Alignment.Center){
                    if(front!=null)AsyncImage(front,null,Modifier.fillMaxSize(),contentScale=ContentScale.Crop)else Text("♫",color=Color.White,fontWeight=FontWeight.Bold,fontSize=22.sp)
                }
            }
        }
        Canvas(Modifier.fillMaxWidth().height(1.dp)){
            val pad=14.dp.toPx()
            drawLine(content.copy(alpha=.23f),Offset(pad,size.height/2),Offset(size.width-pad,size.height/2),1.dp.toPx(),
                pathEffect=if(k.apple)null else PathEffect.dashPathEffect(floatArrayOf(3.dp.toPx(),3.dp.toPx())))
        }
        Row(Modifier.padding(14.dp),verticalAlignment=Alignment.CenterVertically){listOf(w.plays to "Weekly plays",w.tracks.size to "Weekly tracks").forEach{(n,s)->Column(Modifier.weight(1f)){Text(n.toString(),color=content,fontWeight=FontWeight.Bold,fontSize=21.sp);Text(tr(s),color=content,fontSize=12.sp)}}
            Button(enabled=w.plays>0,onClick=onStory,colors=ButtonDefaults.buttonColors(containerColor=if(k.apple)k.accent else Color(0xff242721),contentColor=if(k.apple)Color.Black else tone)){Text("▶ "+tr("Weekly story"),fontSize=13.sp)}
        }
    }
}

