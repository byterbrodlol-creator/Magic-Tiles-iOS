package dev.magictiles.android.settings

import android.content.SharedPreferences
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import coil.compose.AsyncImage
import dev.magictiles.android.library.LibraryStore
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.StateFlow
import org.json.JSONObject
import java.time.*
import java.time.format.DateTimeFormatter
import java.util.Locale
import java.util.UUID
import kotlin.math.*

internal fun interval(d:LocalDate,locale:Locale=Locale.getDefault()):String {
    val end=d.plusDays(6);val ru=locale.language=="ru"
    val same=d.month==end.month
    fun date(day:LocalDate,pattern:String)=day.format(DateTimeFormatter.ofPattern(pattern,locale))
    val l=date(d,if(ru)if(same)"d" else "d MMM" else "MMMM d")
    val r=date(end,if(ru)if(same)"d MMMM" else "d MMM" else if(same)"d" else "MMMM d")
    return l+(if(same)"–" else " – ")+r
}
private val shortDays=listOf("Mon","Tue","Wed","Thu","Fri","Sat","Sun")
private val longDays=listOf("Monday","Tuesday","Wednesday","Thursday","Friday","Saturday","Sunday")
@Composable internal fun weeklyDay(i:Int,full:Boolean=false):String=tr((if(full)longDays else shortDays)[i])
internal fun dayName(i:Int,full:Boolean=false):String=DayOfWeek.of(i+1).getDisplayName(
    if(full)java.time.format.TextStyle.FULL else java.time.format.TextStyle.SHORT,Locale.getDefault())
@Composable internal fun displayTime(sec:Double,hours:Boolean):String=displayMinutes((sec/60).roundToInt(),hours)
@Composable internal fun displayMinutes(m:Int,hours:Boolean):String {
    val n=abs(m);val hr=n/60;val min=n%60
    return (if(m<0)"−" else "")+if(hours&&hr>0)"$hr "+tr("hr")+(if(min>0)" $min "+tr("min") else "") else "$n "+tr("min")
}
@Composable internal fun weeklyFormat(key:String,vararg value:Any):String {
    val locale=LocalConfiguration.current.locales[0]
    return String.format(locale,tr(key).replace("%lld","%d").replace("%@","%s"),*value)
}
@Composable internal fun weeklyDelta(minutes:Int):String=if(minutes==0)"—" else (if(minutes>0)"+" else "")+displayMinutes(minutes,false)
@Composable internal fun weekLabel(date:LocalDate)=interval(date,LocalConfiguration.current.locales[0])

internal fun coverKey(id:String):String = runCatching { UUID.fromString(id) }
    .getOrElse { UUID.nameUUIDFromBytes(id.toByteArray(Charsets.UTF_8)) }.toString()
@Composable internal fun WeeklyArt(uri:String?, side:Dp, round:Boolean=false) {
    val k=skin()
    val shape=if(round)RoundedCornerShape(50) else RoundedCornerShape(if(k.apple)6.dp else 0.dp)
    Box(Modifier.size(side).clip(shape).background(Brush.linearGradient(listOf(k.panel,k.base))),contentAlignment=Alignment.Center){
        if(uri!=null)AsyncImage(uri,null,Modifier.fillMaxSize(),contentScale=ContentScale.Crop)
        else Text("♫",color=k.muted,fontWeight=FontWeight.Bold)
    }
}
internal interface WeeklyReportReader {
    val version:StateFlow<Int>
    suspend fun page(requested:LocalDate,today:LocalDate):WeekPage
    suspend fun report(date:LocalDate):WeekReport
}
private class StoredWeeklyReportReader(private val store:HistoryStore):WeeklyReportReader {
    override val version=store.version
    override suspend fun page(requested:LocalDate,today:LocalDate)=store.page(requested,today)
    override suspend fun report(date:LocalDate)=store.report(date)
}

@Composable internal fun WeeklyPanel(profile:JSONObject?,prefs:SharedPreferences,close:()->Unit,systemMotionAllowed:Boolean=true,headerDrag:Modifier=Modifier,reader:WeeklyReportReader?=null) {
    val k=skin();val ctx=LocalContext.current
    val store=remember(ctx,reader){reader?:StoredWeeklyReportReader(HistoryStore.get(ctx))}
    var now by remember{mutableStateOf(monday())}
    LaunchedEffect(Unit){while(true){delay(30_000);now=monday()}}
    var requested by rememberSaveable{mutableStateOf<Long?>(null)}
    val desired=requested?.let(LocalDate::ofEpochDay)?:now
    var page by remember{mutableStateOf<WeekPage?>(null)}
    var direction by remember{mutableIntStateOf(0)}
    var picker by remember{mutableStateOf(false)}
    var story by remember{mutableStateOf<WeekReport?>(null)}
    val revision by store.version.collectAsState()
    var err by remember{mutableStateOf(false)}
    var retry by remember{mutableIntStateOf(0)}
    val comparison by prefBool(prefs,"weeklyCompare",true)
    val hours by prefBool(prefs,"weeklyHours",false)
    val animate by prefBool(prefs,"weeklyMotion",true)
    val motion=animate&&systemMotionAllowed
    val art=if(reader==null){
        val library by LibraryStore.get(ctx).observeTracks().collectAsState(initial=emptyList())
        rememberWeeklyArtwork(library)
    }else emptyMap()
    LaunchedEffect(desired,now,revision,retry){
        try {
            val result=store.page(desired,now)
            direction=page?.week?.first?.let{result.week.first.compareTo(it).sign}?:0
            page=result
            if(requested!=null && result.week.first!=desired)requested=if(result.week.first==now)null else result.week.first.toEpochDay()
            err=false
        } catch(e:Exception) {
            if(e is CancellationException)throw e
            err=true
        }
    }
    fun select(date:LocalDate){requested=if(date==now)null else date.toEpochDay()}
    val selected=page?.week?.first?:now
    val first=page?.first?:now
    Row(Modifier.fillMaxWidth().height(62.dp).padding(horizontal=14.dp),verticalAlignment=Alignment.CenterVertically){
        Spacer(Modifier.width(45.dp))
        Column(Modifier.weight(1f).fillMaxHeight().then(headerDrag),verticalArrangement=Arrangement.Center){Text(profile?.optString("nickname")?:tr("Profile"),color=k.ink,fontWeight=FontWeight.Bold,maxLines=1);Hint("Recap")}
        IconButton(onClick=close,modifier=Modifier.semantics{contentDescription="Close recap"}){Text("×",color=k.ink,fontSize=30.sp)}
    }
    val scroll=rememberScrollState()
    LaunchedEffect(selected){scroll.scrollTo(0)}
    Column(Modifier.fillMaxSize().verticalScroll(scroll).padding(horizontal=14.dp),verticalArrangement=Arrangement.spacedBy(12.dp)) {
        val prev=tr("Previous week");val next=tr("Next week");val choose=tr("Choose week")
        Row(verticalAlignment=Alignment.CenterVertically) {
            TextButton(onClick={select(selected.minusWeeks(1))},enabled=selected>first,modifier=Modifier.semantics{contentDescription=prev}){Text("‹")}
            TextButton(onClick={picker=true},modifier=Modifier.weight(1f).semantics{contentDescription=choose}) {
                Text(weekLabel(selected)+"  ⌄",color=k.ink,fontWeight=FontWeight.Bold)
            }
            TextButton(onClick={select(selected.plusWeeks(1))},enabled=selected<now,modifier=Modifier.semantics{contentDescription=next}){Text("›")}
        }
        if(err)Choice("Retry loading listening history"){retry++}
        page?.let { value ->
            val shift=remember{Animatable(0f)}
            LaunchedEffect(selected,motion) {
                if(motion && direction!=0){shift.snapTo(direction*32f);shift.animateTo(0f,tween(340,easing=FastOutSlowInEasing))}
                else shift.snapTo(0f)
            }
            Column(Modifier.graphicsLayer{translationX=shift.value.dp.toPx();alpha=1f-abs(shift.value)/80f}) {
                WeeklyReportContent(value.week,value.previous,comparison,hours,motion,art,{
                    val target=selected.plusWeeks(it.toLong())
                    if(target in first..now)select(target)
                },{story=value.week})
            }
        }
        Spacer(Modifier.height(32.dp))
    }
    if(picker)WeeklyPicker(store,first,now,selected,art,{picker=false},{select(it);picker=false})
    story?.let{WeeklyStories(it,art,motion){story=null}}
}

@Composable internal fun WeeklyReportContent(
    week:WeekReport,previous:WeekReport,compare:Boolean,hours:Boolean,motion:Boolean,
    art:Map<String,String>,onWeek:(Int)->Unit,onStory:()->Unit,
) {
    BoxWithConstraints(Modifier.fillMaxWidth()){
        val landscape=maxWidth>=600.dp
        Column(verticalArrangement=Arrangement.spacedBy(16.dp)) {
            if(landscape) Row(horizontalArrangement=Arrangement.spacedBy(20.dp)){
                Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(16.dp)){
                    WeeklyTicket(week,previous,compare,hours,motion,art,onWeek,onStory)
                    DailyPanel(week,previous,compare,hours,motion)
                    HourlyPanel(week)
                }
                Column(Modifier.weight(1f)){RankingPanel(week,previous,compare,hours,motion,art)}
            } else {
                WeeklyTicket(week,previous,compare,hours,motion,art,onWeek,onStory)
                DailyPanel(week,previous,compare,hours,motion)
                RankingPanel(week,previous,compare,hours,motion,art)
                HourlyPanel(week)
            }
            if(week.plays==0)Hint("No listening time this week")
            SkipPanel(week,art,motion)
        }
    }
}

@Composable private fun WeeklyPicker(store:WeeklyReportReader,first:LocalDate,now:LocalDate,selected:LocalDate,art:Map<String,String>,close:()->Unit,select:(LocalDate)->Unit){
    val k=skin()
    AlertDialog(
        onDismissRequest=close,title={Text(tr("Choose week"))},text={
            val count=((now.toEpochDay()-first.toEpochDay()).coerceAtLeast(0)/7+1).coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
            LazyColumn(Modifier.heightIn(max=405.dp)){
                items(count){i->
                    val date=now.minusWeeks(i.toLong())
                    var report by remember(date, store) { mutableStateOf<WeekReport?>(null) }
                    LaunchedEffect(date, store) {
                        report = try {
                            store.report(date)
                        } catch (e: CancellationException) {
                            throw e
                        } catch (_: Exception) {
                            null
                        }
                    }
                    val chosen=date==selected
                    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).clickable{select(date)}.semantics{this.selected=chosen}.padding(vertical=7.dp),horizontalArrangement=Arrangement.spacedBy(9.dp),verticalAlignment=Alignment.CenterVertically){
                        WeeklyArt(report?.tracks?.firstOrNull()?.let{art[coverKey(it.artworkId)]},42.dp)
                        Column(Modifier.weight(1f)){
                            Text(weekLabel(date),fontWeight=FontWeight.Bold,maxLines=1,overflow=TextOverflow.Ellipsis)
                            Text(report?.let{r->displayTime(r.totalSeconds,true)+(r.artists.firstOrNull()?.title?.takeIf{it.isNotBlank()}?.let{" · "+it}?:"")}?: " ",color=k.muted,fontSize=12.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                        }
                        if(chosen)Text("✓",color=k.accent)
                    }
                }
            }
        },confirmButton={TextButton(onClick=close){Text(tr("Close"))}},
    )
}

@Composable internal fun StatRow(label:String,value:String,tag:String?=null) {
    val k=skin()
    Row(Modifier.fillMaxWidth().then(if(tag==null)Modifier else Modifier.testTag(tag)).semantics(mergeDescendants=true) {},verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)){
        Text(tr(label),Modifier.weight(1f),color=k.muted,fontSize=13.sp)
        Text(value,color=k.ink,fontWeight=FontWeight.Bold,fontSize=13.sp)
    }
}
