package dev.magictiles.android.game

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import dev.magictiles.android.settings.AccountClient
import dev.magictiles.android.settings.tr
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import kotlin.math.*

@Composable private fun rows():List<AttemptRow> {
    val context=LocalContext.current;val account=remember{AccountClient.get(context)};val profile by account.profile.collectAsState()
    val owner=profile?.optString("id")?.takeIf{it.isNotBlank()}
    val result by remember(context,owner){GameProgress.get(context).history(owner)}.collectAsState(emptyList())
    return result
}
@Composable fun LocalGameSummary(){Summary(rows())}
@Composable private fun Summary(rows:List<AttemptRow>){
    val ranked=remember(rows){rows.filterNot{it.custom}}
    val xp=remember(rows){ProgressRules.xp(rows,System.currentTimeMillis()/86400000)}
    val level=ProgressRules.level(xp.first)
    Card(Modifier.fillMaxWidth()){Column(Modifier.padding(14.dp),verticalArrangement=Arrangement.spacedBy(6.dp)){
        Text(tr("On this device"),style=MaterialTheme.typography.labelLarge)
        Text("${tr("Level")} $level · ${xp.first} XP",fontWeight=FontWeight.Bold)
        if(level<100){val next=ProgressRules.threshold(level+1);val base=ProgressRules.threshold(level)
            LinearProgressIndicator(progress={(xp.first-base).toFloat()/(next-base)},modifier=Modifier.fillMaxWidth())
            Text("+${xp.second} XP · ${tr("Today")}   •   $next XP → ${level+1}",style=MaterialTheme.typography.labelSmall)}
        Text("${tr("Sessions")}: ${rows.size}   •   ${tr("Play time")}: ${(rows.sumOf{it.seconds}/60).toInt()} ${tr("min")}")
        Text("${tr("Songs cleared")}: ${ranked.filter{it.completed}.distinctBy{it.fingerprint}.size}   •   ${tr("Best combo")}: ${ranked.maxOfOrNull{it.combo}?:0}")
    }}
}
@Composable internal fun GameProgressScreen(initialTrack:String?=null,close:()->Unit){
    val all=rows();var selected by remember{mutableStateOf<AttemptRow?>(null)};var filter by remember{mutableStateOf(initialTrack)}
    fun back(){if(selected!=null)selected=null else if(filter!=initialTrack)filter=initialTrack else close()}
    BackHandler(onBack=::back)
    val rows=remember(all,filter){if(filter==null)all else all.filter{it.fingerprint==filter}}
    val date=remember{DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm").withZone(ZoneId.systemDefault())}
    val details=selected
    LazyColumn(Modifier.fillMaxSize().padding(horizontal=16.dp),contentPadding=PaddingValues(bottom=32.dp),verticalArrangement=Arrangement.spacedBy(8.dp)){
        item{Row(Modifier.fillMaxWidth().padding(top=8.dp),horizontalArrangement=Arrangement.SpaceBetween){
            Text(tr(if(details!=null)"SESSION RESULTS" else if(filter!=null)"TRACK STATISTICS" else "STATISTICS"),style=MaterialTheme.typography.headlineSmall,fontWeight=FontWeight.Bold)
            TextButton(onClick=::back){Text(tr("Back"))}
        }}
        if(details!=null){
            item{Card(Modifier.fillMaxWidth()){Column(Modifier.padding(16.dp),verticalArrangement=Arrangement.spacedBy(7.dp)){
                Text(details.title,style=MaterialTheme.typography.titleLarge,fontWeight=FontWeight.Bold);Text(date.format(Instant.ofEpochMilli(details.at)))
                Text("${details.engine} · ${details.difficulty}"+if(details.custom)" · "+tr("Custom map")else "")
                Text("${details.score} · ${"%.1f".format(details.accuracy)}%")
                Text("★".repeat(details.stars)+"☆".repeat(3-details.stars)+"   ♛".repeat(details.crowns))
                Text("PERFECT ${details.perfect}  GREAT ${details.great}  COOL ${details.cool}")
                Text("${tr("Misses")}: ${details.misses}   •   ${tr("Skipped")}: ${details.skipped}");Text("${tr("Max combo")}: ${details.combo}")
                Text("${"%.2f".format(details.maxRate)}×   •   ${details.seconds.toInt()} s")
                if(details.timings>0)Text("${tr("Mean timing")}: ${"%+.0f".format(details.timing/details.timings)} ms")
                TextButton(onClick={filter=details.fingerprint;selected=null}){Text(tr("Track statistics"))}
            }}}
        }else{
            item{Summary(rows)}
            if(rows.isNotEmpty()){
                val recent=rows.take(30).asReversed()
                if(recent.size>1)item{val tint=MaterialTheme.colorScheme.primary
                    Text(tr("RECENT ACCURACY"));Canvas(Modifier.fillMaxWidth().height(100.dp).padding(5.dp)){
                        val step=size.width/(recent.size-1)
                        for(i in 1 until recent.size) drawLine(tint,Offset((i-1)*step,size.height*(1-recent[i-1].accuracy.toFloat()/100)),Offset(i*step,size.height*(1-recent[i].accuracy.toFloat()/100)),3.dp.toPx())
                    }}
                item{val counts=listOf("PERFECT" to rows.sumOf{it.perfect},"GREAT" to rows.sumOf{it.great},"COOL" to rows.sumOf{it.cool},"MISS" to rows.sumOf{it.misses})
                    val peak=max(1,counts.maxOf{it.second});Column{counts.forEach{(s,n)->Text("$s   $n",style=MaterialTheme.typography.labelSmall);LinearProgressIndicator(progress={n.toFloat()/peak},modifier=Modifier.fillMaxWidth().padding(bottom=6.dp))}}}
                item{Text(tr("SESSION HISTORY"),fontWeight=FontWeight.Bold)}
                items(rows,key={it.id}){r->ListItem(headlineContent={Text(r.title)},supportingContent={Text("${date.format(Instant.ofEpochMilli(r.at))} · ${r.difficulty} · ${r.score} · ${"%.1f".format(r.accuracy)}%")},modifier=Modifier.clickable{selected=r})}
            }else item{Text(tr("Play a song to collect statistics."))}
        }
    }
}
