package dev.magictiles.android.settings
import android.content.SharedPreferences
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import org.json.JSONObject
import java.time.*
import java.time.format.*
import java.util.Locale
import kotlin.math.*

internal fun interval(d:LocalDate):String {val f=DateTimeFormatter.ofPattern("d MMM",Locale.getDefault());return d.format(f)+" – "+d.plusDays(6).format(f)}
internal fun dayName(i:Int,full:Boolean=false):String=DayOfWeek.of(i+1).getDisplayName(if(full)TextStyle.FULL else TextStyle.SHORT,Locale.getDefault())
@Composable private fun displayTime(sec:Double,hours:Boolean):String{val m=(sec/60).roundToInt();return if(hours && m>=60)"${m/60} "+tr("hr")+" ${m%60} "+tr("min") else "$m "+tr("min")}
@Composable internal fun WeeklyPanel(profile:JSONObject?,prefs:SharedPreferences,close:()->Unit){
    val k=skin();val ctx=LocalContext.current;val store=remember{HistoryStore.get(ctx)}
    val now=monday()
    var startDay by rememberSaveable{mutableLongStateOf(now.toEpochDay())};val start=LocalDate.ofEpochDay(startDay)
    var first by remember{mutableStateOf(now)}
    var week by remember{mutableStateOf(WeekBuilder(start).build())};var previous by remember{mutableStateOf(WeekBuilder(start.minusWeeks(1)).build())}
    var picker by remember{mutableStateOf(false)};var story by remember{mutableStateOf<WeekReport?>(null)}
    val revision by store.version.collectAsState();var err by remember{mutableStateOf(false)};var retry by remember{mutableIntStateOf(0)}
    val comparison=prefs.getBoolean("weeklyCompare",true);val h=prefs.getBoolean("weeklyHours",false)
    LaunchedEffect(start,revision,retry){try{week=store.report(start);previous=store.report(start.minusWeeks(1));first=store.first()?:now;err=false}catch(e:Exception){if(e is kotlinx.coroutines.CancellationException)throw e;err=true}}
    Row(Modifier.fillMaxWidth().height(62.dp).padding(horizontal=14.dp),verticalAlignment=Alignment.CenterVertically){Spacer(Modifier.size(35.dp));Spacer(Modifier.width(10.dp));Column(Modifier.weight(1f)){Text(profile?.optString("nickname")?:tr("Profile"),color=k.ink,fontWeight=FontWeight.Bold,maxLines=1);Hint("Recap")};IconButton(onClick=close,modifier=Modifier.semantics{contentDescription="Close recap"}){Text("×",color=k.ink,fontSize=30.sp)}}
    key(start){Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal=14.dp),verticalArrangement=Arrangement.spacedBy(12.dp)){
        Row(verticalAlignment=Alignment.CenterVertically){TextButton(onClick={startDay-=7},enabled=start>first){Text("‹")};TextButton(onClick={picker=true},modifier=Modifier.weight(1f)){Text(interval(start),color=k.ink,fontWeight=FontWeight.Bold)};TextButton(onClick={startDay+=7},enabled=start<now){Text("›")}}
        if(err)Choice("Retry loading listening history"){retry++}
        WeeklyTicket(week,previous,comparison,h,prefs.getBoolean("weeklyMotion",true),{offset->val next=start.plusWeeks(offset.toLong());if(next in first..now)startDay=next.toEpochDay()},{story=week})
        if(week.plays==0)Hint("No listening time this week")
        DailyPanel(week,previous,comparison,h);HourlyPanel(week,h);RankingPanel(week,previous,comparison,h);SkipPanel(week)
        Spacer(Modifier.height(20.dp))
    }}
    if(picker)AlertDialog(onDismissRequest={picker=false},title={Text(tr("Choose week"))},text={
        val count=((now.toEpochDay()-first.toEpochDay()).coerceAtLeast(0)/7+1).toInt()
        LazyColumn(Modifier.heightIn(max=400.dp)){items(count){i->val date=now.minusWeeks(i.toLong());TextButton(onClick={startDay=date.toEpochDay();picker=false}){Text(interval(date)+(if(date==start)"   ✓"else ""))}}}
    },confirmButton={TextButton(onClick={picker=false}){Text(tr("Close"))}})
    story?.let{WeeklyStories(it){story=null}}
}
@Composable private fun DailyPanel(w:WeekReport,p:WeekReport,compare:Boolean,h:Boolean){
    var style by rememberSaveable{mutableIntStateOf(1)};var d by rememberSaveable{mutableIntStateOf(0)};val k=skin()
    Title("Weekly by day");Segments(listOf("Weekly graph","Weekly ring","Weekly table"),style,{style=it})
    if(style==0){
        Row(Modifier.fillMaxWidth().height(130.dp),verticalAlignment=Alignment.Bottom, horizontalArrangement=Arrangement.spacedBy(4.dp)){repeat(7){i->
            val max=max(1.0,max(w.days.maxOrNull()?:1.0,if(compare)p.days.maxOrNull()?:1.0 else 0.0))
            Column(Modifier.fillMaxHeight().weight(1f).clickable{d=i},verticalArrangement=Arrangement.Bottom,horizontalAlignment=Alignment.CenterHorizontally){
                Row(Modifier.weight(1f),verticalAlignment=Alignment.Bottom){if(compare)Box(Modifier.width(6.dp).fillMaxHeight((p.days[i]/max).toFloat().coerceIn(.005f,1f)).background(k.muted.copy(alpha=.55f)));Box(Modifier.width(16.dp).fillMaxHeight((w.days[i]/max).toFloat().coerceIn(.005f,1f)).background(if(i==d)k.ink else k.accent))}
                Text(dayName(i),color=k.muted,fontSize=10.sp)
            }
        }}
    }else if(style==1){
        val sum=w.days.sum()
        Row(verticalAlignment=Alignment.CenterVertically, horizontalArrangement=Arrangement.spacedBy(14.dp)){
            Canvas(Modifier.size(138.dp).pointerInput(w){detectTapGestures{pt->if(sum>0){val angle=(Math.toDegrees(atan2((pt.y-size.height/2).toDouble(),(pt.x-size.width/2).toDouble()))+450)%360;var acc=0.0;w.days.forEachIndexed{i,v->if(angle>=acc&&angle<acc+v/sum*360)d=i;acc+=v/sum*360}}}}){val inx=12.dp.toPx();val ring=Size(size.width-2*inx,size.height-2*inx);var angle=-90f;drawArc(k.panel,0f,360f,false,Offset(inx,inx),ring,style=Stroke(16.dp.toPx()));w.days.forEachIndexed{i,v->if(sum>0&&v>0){val a=(v/sum*360).toFloat();drawArc(if(i==d)k.ink else k.accent.copy(alpha=.35f+.09f*i),angle,max(0f,a-2f),false,Offset(inx,inx),ring,style=Stroke(16.dp.toPx()));angle+=a}}}
            Column{repeat(7){i->Text(dayName(i)+"  "+displayTime(w.days[i],h),Modifier.clickable{d=i},color=if(d==i)k.accent else k.muted,fontSize=12.sp)}}
        }
    }else{repeat(7){i->Row(Modifier.fillMaxWidth().clickable{d=i}){Text(dayName(i),Modifier.weight(1f),color=k.ink);Text(displayTime(w.days[i],h),color=k.ink);Text("  ·  ${w.dailyPlays[i]}",color=k.muted);if(compare)Text("  Δ ${((w.days[i]-p.days[i])/60).roundToInt()}",color=k.muted)}}}
    Hint(dayName(d,true)+" · "+displayTime(w.days[d],h)+" · ${w.dailyPlays[d]} "+tr("Weekly starts"))
}
@Composable private fun HourlyPanel(w:WeekReport,h:Boolean){
    val k=skin();var cell by rememberSaveable{mutableIntStateOf(0)};val peak=w.grid.maxOf{it.maxOrNull()?:0.0}.coerceAtLeast(1.0)
    Title("Weekly by hour")
    Canvas(Modifier.fillMaxWidth().height(112.dp).semantics{contentDescription="7 day, 24 hour listening heatmap"}.pointerInput(w){detectTapGestures{p->cell=((p.y*7/size.height).toInt().coerceIn(0,6)*24+(p.x*24/size.width).toInt().coerceIn(0,23))}}){val wd=size.width/24;val ht=size.height/7;for(d in 0..6)for(hr in 0..23){val v=w.grid[d][hr]/peak;drawRoundRect(if(d*24+hr==cell)k.ink else if(v>0)k.accent.copy(alpha=(.22+.78*v).toFloat())else k.panel,Offset(wd*hr+1,ht*d+1),Size(max(1f,wd-2),max(1f,ht-2)),CornerRadius(2f,2f))}}
    Row(verticalAlignment=Alignment.CenterVertically){TextButtonCompat("‹"){cell=(cell+167)%168};Column(Modifier.weight(1f)){Hint(dayName(cell/24)+" · %02d:00".format(cell%24)+" · "+displayTime(w.grid[cell/24][cell%24],h))};TextButtonCompat("›"){cell=(cell+1)%168}}
    Hint(tr("Weekly peak hour")+" · %02d:00".format(w.peakHour))
}
@Composable private fun RankingPanel(w:WeekReport,prev:WeekReport,compare:Boolean,h:Boolean){
    val k=skin();var tab by rememberSaveable{mutableIntStateOf(0)};var metric by rememberSaveable{mutableIntStateOf(0)};var desc by rememberSaveable{mutableStateOf(true)};var all by rememberSaveable{mutableStateOf(false)};var detail by rememberSaveable{mutableStateOf("")}
    Title("Weekly top");Segments(listOf("Tracks","Weekly artists","Albums"),tab,{tab=it;all=false;detail=""})
    Row{listOf("Weekly sort time","Weekly sort plays").forEachIndexed{i,s->TextButtonCompat(tr(s)+(if(i==metric)if(desc)" ↓"else " ↑"else "")){if(metric==i)desc=!desc else{metric=i;desc=true}}}}
    fun ranked(v:WeekReport):List<TopEntry>{val l=when(tab){0->v.tracks;1->v.artists;else->v.albums};return l.sortedWith(compareBy<TopEntry>{(if(metric==0)it.seconds else it.plays.toDouble())*(if(desc)-1 else 1)}.thenByDescending{if(metric==0)it.plays.toDouble()else it.seconds}.thenBy{it.id})}
    val rows=ranked(w);val positions=if(compare&&desc)ranked(prev).mapIndexed{i,r->r.id to i}.toMap()else emptyMap()
    rows.take(if(all)rows.size else 5).forEachIndexed{i,r->Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(k.radius)).background(k.panel).clickable{detail=if(detail==r.id)""else r.id}.padding(12.dp)){
        Row{Text("${i+1}   ",color=k.accent,fontWeight=FontWeight.Bold);Column(Modifier.weight(1f)){Text(r.title.ifBlank{"—"},color=k.ink,maxLines=2);Hint(r.subtitle)};Text(if(metric==0)displayTime(r.seconds,h)else r.plays.toString(),color=k.muted)}
        if(detail==r.id){Hint("${r.plays} "+tr("Weekly starts")+" · "+dayName(r.days.indices.maxByOrNull{r.days[it]}?:0));if(compare&&desc)Hint(positions[r.id]?.let{"Δ ${it-i}"}?:tr("Weekly new"))}
    }}
    if(rows.size>5)TextButtonCompat(if(all)tr("Weekly collapse")else tr("Weekly show all").replace("%lld",rows.size.toString())){all=!all}
}
@Composable private fun SkipPanel(w:WeekReport){
    var expanded by rememberSaveable{mutableStateOf(false)};var tab by rememberSaveable{mutableIntStateOf(0)}
    Choice("Weekly skip summary"," ${w.skips.sumOf{it.count}}"){expanded=!expanded}
    if(expanded){if(w.skips.isEmpty())Hint("Weekly no skips")else{Segments(listOf("Weekly fastest","Weekly frequent","Weekly average"),tab,{tab=it});val rows=when(tab){1->w.skips.sortedByDescending{it.count};2->w.skips.sortedBy{it.average};else->w.skips};rows.forEach{Hint(it.title+" · "+when(tab){1->it.count.toString();2->"%.1f s".format(it.average);else->"%.1f s".format(it.fastest)})}}}
}

