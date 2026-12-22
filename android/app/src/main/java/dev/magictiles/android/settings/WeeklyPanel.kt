package dev.magictiles.android.settings

import android.content.SharedPreferences
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.text.font.FontStyle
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
    val referenceMonday:LocalDate? get()=null
    val artwork:Map<String,String> get()=emptyMap()
    suspend fun page(requested:LocalDate,today:LocalDate):WeekPage
    suspend fun report(date:LocalDate):WeekReport
}
private class StoredWeeklyReportReader(private val store:HistoryStore):WeeklyReportReader {
    override val version=store.version
    override suspend fun page(requested:LocalDate,today:LocalDate)=store.page(requested,today)
    override suspend fun report(date:LocalDate)=store.report(date)
}

@Composable internal fun WeeklyPanel(prefs:SharedPreferences,systemMotionAllowed:Boolean=true,reader:WeeklyReportReader?=null,
    padding:Dp=14.dp,landscape:Boolean=false,onBackdrop:(String?)->Unit={}) {
    val k=skin();val ctx=LocalContext.current
    val store=remember(ctx,reader){reader?:StoredWeeklyReportReader(HistoryStore.get(ctx))}
    var now by remember(store){mutableStateOf(store.referenceMonday?:monday())}
    LaunchedEffect(store){if(store.referenceMonday==null)while(true){delay(30_000);now=monday()}}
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
    }else reader.artwork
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
    val cover=if(k.glass)page?.week?.tracks?.let{it.getOrNull(1)?:it.firstOrNull()}?.let{art[coverKey(it.artworkId)]} else null
    SideEffect{onBackdrop(cover)}
    val scroll=rememberScrollState()
    LaunchedEffect(selected){scroll.scrollTo(0)}
    Box(Modifier.fillMaxSize()) {
      Column(Modifier.fillMaxSize().verticalScroll(scroll).padding(horizontal=padding),verticalArrangement=Arrangement.spacedBy(12.dp)) {
        WeeklyDateStrip(selected,enabledBack=selected>first,enabledNext=selected<now,landscape=landscape,
            previous={select(selected.minusWeeks(1))},next={select(selected.plusWeeks(1))},choose={picker=true})
        if(err)Choice("Retry loading listening history"){retry++}
        page?.let { value ->
            val shift=remember{Animatable(0f)}
            LaunchedEffect(selected,motion) {
                if(motion && direction!=0){shift.snapTo(direction*32f);shift.animateTo(0f,tween(340,easing=CubicBezierEasing(.22f,.85f,.23f,1f)))}
                else shift.snapTo(0f)
            }
            Column(Modifier.graphicsLayer{translationX=shift.value.dp.toPx();alpha=1f-abs(shift.value)/80f}) {
                WeeklyReportContent(value.week,value.previous,comparison,hours,motion,art,{
                    val target=selected.plusWeeks(it.toLong())
                    if(target in first..now)select(target)
                },{story=value.week})
            }
        }
        Spacer(Modifier.height(76.dp))
      }
      Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(46.dp)
          .background(Brush.verticalGradient(listOf(Color.Transparent,k.base.copy(alpha=if(k.glass).84f else 1f)))))
    }
    if(picker)CompositionLocalProvider(LocalWeeklyAccent provides page?.week?.let(::weeklyTone)){
        WeeklyPicker(store,first,now,selected,art,{picker=false},{select(it);picker=false})
    }
    story?.let{WeeklyStories(it,art,motion){story=null}}
}

@Composable private fun WeeklyDateStrip(selected:LocalDate,enabledBack:Boolean,enabledNext:Boolean,landscape:Boolean,
    previous:()->Unit,next:()->Unit,choose:()->Unit) {
    val k=skin()
    val classic=k.apple&&!k.glass
    val radius=if(k.apple)22.dp else 0.dp
    @Composable fun arrow(left:Boolean,enabled:Boolean,onClick:()->Unit) {
        val lbl=tr(if(left)"Previous week" else "Next week")
        Box(Modifier.size(44.dp).alpha(if(enabled)1f else .26f)
            .weeklyShellSurface(k,radius,if(k.apple)Color.Transparent else k.panel)
            .clickable(enabled=enabled,onClick=onClick).semantics{contentDescription=lbl},contentAlignment=Alignment.Center){
            WeeklyMark(if(left)WeeklyGlyph.Left else WeeklyGlyph.Right,if(classic)k.accent else k.ink,Modifier.size(16.dp))
        }
    }
    Box(Modifier.fillMaxWidth().padding(top=if(landscape)0.dp else if(k.glass)5.dp else 2.dp),contentAlignment=Alignment.Center){
        Row(Modifier.widthIn(max=if(landscape)390.dp else Dp.Infinity).fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(if(k.glass)8.dp else 4.dp),
            verticalAlignment=Alignment.CenterVertically){
            arrow(true,enabledBack,previous)
            val label=tr("Choose week")
            Box(Modifier.weight(1f),contentAlignment=Alignment.Center){
                Row(Modifier.widthIn(max=if(k.glass)245.dp else Dp.Infinity).fillMaxWidth().height(44.dp)
                    .weeklyShellSurface(k,24.dp,Color.Transparent).clickable(onClick=choose).semantics{contentDescription=label},
                    horizontalArrangement=Arrangement.spacedBy(6.dp,Alignment.CenterHorizontally),verticalAlignment=Alignment.CenterVertically){
                    Text(weekLabel(selected),color=k.ink,fontSize=(if(k.glass)14 else 15).sp,fontWeight=FontWeight.Bold,maxLines=1,overflow=TextOverflow.Ellipsis)
                    WeeklyMark(WeeklyGlyph.Down,k.muted,Modifier.size(10.dp))
                }
            }
            arrow(false,enabledNext,next)
        }
    }
}

@Composable internal fun WeeklyReportContent(
    week:WeekReport,previous:WeekReport,compare:Boolean,hours:Boolean,motion:Boolean,
    art:Map<String,String>,onWeek:(Int)->Unit,onStory:()->Unit,
) {
    val tone=remember(week.artists.firstOrNull()?.title){weeklyTone(week)}
    CompositionLocalProvider(LocalWeeklyAccent provides tone){
    BoxWithConstraints(Modifier.fillMaxWidth()){
        val view=LocalConfiguration.current
        val landscape=view.screenHeightDp<=510 && view.screenWidthDp>=540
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
            if(week.tracks.isEmpty())Hint("No listening time this week")
            SkipPanel(week,art,motion)
        }
    }
    }
}

@Composable private fun WeeklyPicker(store:WeeklyReportReader,first:LocalDate,now:LocalDate,selected:LocalDate,art:Map<String,String>,close:()->Unit,select:(LocalDate)->Unit){
    val k=skin();val accent=weeklyAccent(k)
    val count=((now.toEpochDay()-first.toEpochDay()).coerceAtLeast(0)/7+1).coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
    val title=tr("Choose week");val closeLabel=tr("Close")
    val locale=LocalConfiguration.current.locales[0]
    Dialog(onDismissRequest=close,properties=DialogProperties(usePlatformDefaultWidth=false)){
        // The Dialog window already has a native scrim. Clear it to draw the exact backdrop once.
        val view=androidx.compose.ui.platform.LocalView.current
        DisposableEffect(view){
            val window=(view.parent as? androidx.compose.ui.window.DialogWindowProvider)?.window
            val previous=window?.attributes?.dimAmount
            window?.setDimAmount(0f)
            onDispose { if(previous!=null)window.setDimAmount(previous) }
        }
        BoxWithConstraints(Modifier.fillMaxSize(),contentAlignment=Alignment.BottomCenter){
            Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha=.58f)).clickable(
                interactionSource=remember { MutableInteractionSource() },indication=null,onClick=close).clearAndSetSemantics{})
            val listHeight=minOf(475.dp,63.dp*count.coerceAtMost(8),(maxHeight-110.dp).coerceAtLeast(0.dp))
            Box(Modifier.fillMaxWidth().weeklyShellSurface(k,if(k.apple)26.dp else 0.dp,if(k.apple)k.panel else Color(0xff1b1e19)).semantics{paneTitle=title}){
                if(!k.apple)Spacer(Modifier.align(Alignment.TopCenter).fillMaxWidth().height(2.dp).background(accent))
                Column(Modifier.fillMaxWidth().padding(horizontal=if(k.apple)18.dp else 16.dp).padding(top=16.dp,bottom=22.dp),
                    verticalArrangement=Arrangement.spacedBy(12.dp)){
                    Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
                        Text(if(k.apple)title else title.uppercase(locale),Modifier.weight(1f).semantics{heading()}.testTag("weekly.picker.title"),
                            fontSize=22.sp,fontWeight=FontWeight.ExtraBold,color=k.ink,fontStyle=if(k.apple)FontStyle.Normal else FontStyle.Italic)
                        Box(Modifier.size(44.dp).clip(RoundedCornerShape(22.dp)).clickable(role=Role.Button,onClick=close)
                            .semantics{contentDescription=closeLabel},contentAlignment=Alignment.Center){
                            WeeklyMark(WeeklyGlyph.Close,k.ink,Modifier.size(16.dp))
                        }
                    }
                    LazyColumn(Modifier.fillMaxWidth().heightIn(max=listHeight)){
                        items(count,key={it}){i->
                            val date=now.minusWeeks(i.toLong())
                            var report by remember(date,store){mutableStateOf<WeekReport?>(null)}
                            LaunchedEffect(date,store) {
                                report=try{store.report(date)}catch(e:CancellationException){throw e}catch(_:Exception){null}
                            }
                            val chosen=date==selected
                            Row(Modifier.fillMaxWidth().height(62.dp).clickable(role=Role.Button){select(date)}.semantics{this.selected=chosen},
                                horizontalArrangement=Arrangement.spacedBy(12.dp),verticalAlignment=Alignment.CenterVertically){
                                WeeklyArt(report?.tracks?.firstOrNull()?.let{art[coverKey(it.artworkId)]},42.dp)
                                Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(4.dp)){
                                    Text(weekLabel(date)+(if(date.year==now.year)"" else " · "+date.year),fontSize=15.sp,color=if(chosen)accent else k.ink,
                                        fontWeight=FontWeight.Bold,maxLines=1,overflow=TextOverflow.Ellipsis)
                                    Text(report?.let{r->displayTime(r.totalSeconds,true)+(r.artists.firstOrNull()?.title?.takeIf{it.isNotBlank()}?.let{" · "+it}?:"")}?: " ",
                                        color=k.muted,fontSize=12.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                                }
                                if(chosen)Canvas(Modifier.size(16.dp)){
                                    val a=androidx.compose.ui.geometry.Offset(size.width*.12f,size.height*.52f)
                                    val b=androidx.compose.ui.geometry.Offset(size.width*.40f,size.height*.78f)
                                    val c=androidx.compose.ui.geometry.Offset(size.width*.9f,size.height*.18f)
                                    drawLine(accent,a,b,2.dp.toPx(),StrokeCap.Round);drawLine(accent,b,c,2.dp.toPx(),StrokeCap.Round)
                                }
                            }
                            Spacer(Modifier.fillMaxWidth().height(1.dp).background(k.muted.copy(alpha=.2f)))
                        }
                    }
                }
            }
        }
    }

}

@Composable internal fun StatRow(label:String,value:String,tag:String?=null) {
    val k=skin()
    Row(Modifier.fillMaxWidth().then(if(tag==null)Modifier else Modifier.testTag(tag)).semantics(mergeDescendants=true) {},verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)){
        Text(tr(label),Modifier.weight(1f),color=k.muted,fontSize=13.sp)
        Text(value,color=k.ink,fontWeight=FontWeight.Bold,fontSize=13.sp)
    }
}
