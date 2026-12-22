package dev.magictiles.android.settings

import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import kotlin.math.*

@Composable internal fun trackCount(n:Int):String {
    val key=when {
        androidx.compose.ui.platform.LocalConfiguration.current.locales[0].language!="ru" -> if(n==1)"one" else "many"
        n%10==1 && n%100!=11 -> "one"
        n%10 in 2..4 && n%100 !in 12..14 -> "few"
        else -> "many"
    }
    return "$n "+tr("story.tracks.$key")
}
@Composable internal fun RankingPanel(w:WeekReport,p:WeekReport,compare:Boolean,hours:Boolean,motion:Boolean,art:Map<String,String>) {
    val k=skin();val accent=weeklyAccent(k)
    var category by rememberSaveable{mutableIntStateOf(0)}
    var orderName by rememberSaveable{mutableStateOf(RankOrder.Time.name)}
    var descending by rememberSaveable{mutableStateOf(true)}
    var expanded by rememberSaveable(w.first.toEpochDay()){mutableStateOf(false)}
    var detail by rememberSaveable(w.first.toEpochDay()){mutableStateOf("")}
    val order=RankOrder.valueOf(orderName)
    val rows=remember(w,category,order,descending){w.rankRows(category,order,descending)}
    val marker=compare&&descending
    val previous=remember(p,category,order,marker){
        if(!marker)emptyMap() else p.rankRows(category,order,true).mapIndexed{i,r->r.id to i}.toMap()
    }
    fun weight(r:TopEntry)=if(order==RankOrder.Time)r.seconds else r.plays.toDouble()
    val max=rows.maxOfOrNull(::weight)?.coerceAtLeast(.001)?:1.0
    val view=LocalConfiguration.current
    val land=view.screenHeightDp<=510 && view.screenWidthDp>=540
    val compact=view.screenWidthDp<=370
    val rankWidth=if(compact||land)23.dp else 27.dp
    val playsWidth=if(land)44.dp else if(compact)45.dp else 49.dp
    val timeWidth=if(land)47.dp else if(compact)52.dp else 61.dp
    val artSide=if(land)37.dp else if(compact)38.dp else 45.dp
    Column {
        val heading=tr("Weekly top");val titleSize=if(compact)19 else 22
        Text(if(k.apple)heading else heading.uppercase(view.locales[0]),Modifier.semantics{heading()},color=k.ink,
            fontWeight=if(k.apple)FontWeight.Bold else FontWeight.Black,fontStyle=if(k.apple)FontStyle.Normal else FontStyle.Italic,
            fontSize=titleSize.sp,letterSpacing=(-titleSize*(if(k.apple).034f else .036f)).sp)
        Spacer(Modifier.height(if(land)8.dp else 16.dp))
        WeeklyRankSwitch(listOf("Tracks","Weekly artists","Albums"),category,land,motion){
            category=it;expanded=false;detail="";orderName=RankOrder.Time.name;descending=true
        }
        Spacer(Modifier.height(4.dp))
        Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
            Text("№",Modifier.width(rankWidth),color=k.muted,fontSize=11.sp,fontWeight=FontWeight.Bold)
            Text(tr(listOf("Weekly track","Weekly artist","Album")[category]),Modifier.weight(1f),color=k.muted,fontSize=11.sp,fontWeight=FontWeight.Bold,maxLines=1)
            for(m in listOf(RankOrder.Plays,RankOrder.Time)) {
                val isTime=m==RankOrder.Time
                val label=tr(if(isTime)"Weekly sort time" else "Weekly sort plays")
                val active=order==m
                val state=if(active)tr(if(descending)"Weekly descending" else "Weekly ascending") else ""
                Box(Modifier.width(if(isTime)timeWidth else playsWidth).height(44.dp).testTag("weekly.rank.sort.${m.name}").selectable(active){
                    descending=if(active)!descending else true
                    orderName=m.name
                    detail=""
                }.semantics{contentDescription=label;if(active)stateDescription=state},contentAlignment=Alignment.CenterEnd){
                    Text(tr(if(isTime)"Weekly min" else "Weekly times")+(if(active)if(descending)" ↓" else " ↑" else ""),color=if(active)accent else k.muted,fontSize=11.sp,maxLines=1,fontWeight=FontWeight.Bold)
                }
            }
        }
        // Keep leading and trailing widths stable so long titles never move numbers.
        rows.take(if(expanded)rows.size else 5).forEachIndexed{i,r->key(r.id){
            val isOpen=detail==r.id
            val change=previous[r.id]?.minus(i)
            val delta=when{change==null->tr("Weekly new");change>0->"↑$change";change<0->"↓${abs(change)}";else->"—"}
            val deltaSpoken=if(change==null)tr("Weekly new value") else weeklyFormat("Weekly rank change",(if(change>0)"+" else "")+change)
            val deltaColor=when{change==null||change==0->k.muted;change>0->Color(0xff8ce4ac);else->Color(0xffff9391)}
            val display=r.title.ifBlank{tr(if(category==1)"Unknown artist" else "Untitled")}
            val sub=if(category==1)trackCount(r.uniqueTracks) else r.subtitle.ifBlank{tr("Unknown artist")}
            val duration=displayMinutes(r.minutes,hours)
            val changeHint=tr(if(isOpen)"Weekly collapse" else "Weekly details")
            val spoken=listOfNotNull((i+1).toString(),display,sub,deltaSpoken.takeIf{marker},weeklyFormat("Weekly plays value",r.plays),duration).joinToString(", ")
            Box(Modifier.fillMaxWidth().height(1.dp).background(k.ink.copy(alpha=.12f)))
            Row(Modifier.fillMaxWidth().testTag("weekly.rank.$i").clickable(onClickLabel=changeHint){detail=if(isOpen)"" else r.id}.semantics{contentDescription=spoken;selected=isOpen}
                .heightIn(min=57.dp).padding(vertical=4.dp),verticalAlignment=Alignment.CenterVertically) {
                Column(Modifier.width(rankWidth)){
                    Text((i+1).toString(),color=k.muted,fontWeight=FontWeight.Bold,fontSize=12.sp,maxLines=1)
                    if(marker)Text(delta,color=deltaColor,fontSize=10.sp,fontWeight=FontWeight.Bold,maxLines=1,modifier=Modifier.testTag("weekly.rank.movement.$i"))
                }
                WeeklyArt((if(category==1)art[artistArtKey(r.title)]else null)?:art[coverKey(r.artworkId)],artSide,category==1)
                Column(Modifier.weight(1f).padding(horizontal=7.dp)){
                    Text(display,color=k.ink,fontWeight=FontWeight.Bold,fontSize=13.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                    Text(sub,color=k.muted,fontSize=11.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                    val progress by animateFloatAsState((weight(r)/max).toFloat().coerceIn(0f,1f),
                        if(motion)tween(340,delayMillis=(i.coerceAtMost(7))*22) else snap(),label="Rank meter")
                    Spacer(Modifier.height(4.dp))
                    Box(Modifier.fillMaxWidth(progress).height(2.dp).background(accent.copy(alpha=.45f)))
                }
                Box(Modifier.width(playsWidth),contentAlignment=Alignment.CenterEnd){
                    Text(r.plays.toString(),color=if(order==RankOrder.Plays)k.ink else k.muted,fontSize=13.sp,fontWeight=FontWeight.Bold,modifier=Modifier.testTag("weekly.rank.plays.$i"))
                }
                Box(Modifier.width(timeWidth),contentAlignment=Alignment.CenterEnd){
                    Text(duration,color=if(order==RankOrder.Time)k.ink else k.muted,fontSize=12.sp,maxLines=1,modifier=Modifier.testTag("weekly.rank.time.$i"))
                }
            }
            if(isOpen)RankDetails(r,display,category,w,hours)
        }}
        if(rows.size>5)Row(Modifier.fillMaxWidth().padding(top=4.dp).heightIn(min=52.dp).clickable(role=Role.Button){expanded=!expanded;detail=""},
            horizontalArrangement=Arrangement.spacedBy(6.dp,Alignment.CenterHorizontally),verticalAlignment=Alignment.CenterVertically){
            Text(if(expanded)tr("Weekly collapse") else weeklyFormat("Weekly show all",rows.size),color=accent,fontSize=13.sp,fontWeight=FontWeight.SemiBold)
            WeeklyMark(WeeklyGlyph.Down,accent,Modifier.size(12.dp).rotate(if(expanded)180f else 0f))
        }
    }
}
@Composable private fun RankDetails(r:TopEntry,display:String,category:Int,w:WeekReport,hours:Boolean) {
    val k=skin();val accent=weeklyAccent(k)
    val metadata=listOf(r.subtitle,when(category){0->r.album;2->r.year;else->""}).filter{it.isNotBlank()}.joinToString(" · ")
    val share=weeklyFormat("Weekly time share",(w.share(r.seconds)*100).roundToInt())
    val leading=if(category==0)"" else trackCount(r.uniqueTracks)+" · "
    Column(Modifier.fillMaxWidth().testTag("weekly.rank.details").background(k.ink.copy(alpha=.05f),RoundedCornerShape(k.radius)).padding(12.dp),verticalArrangement=Arrangement.spacedBy(3.dp)) {
        Text(display,color=k.ink,fontSize=15.sp,fontWeight=FontWeight.Bold,maxLines=2)
        if(metadata.isNotEmpty())Hint(metadata)
        Hint(leading+share+" · "+displayMinutes(r.minutes,hours))
        Hint(tr("Weekly best "+r.bestDay)+" · "+displayTime(r.days[r.bestDay],hours))
        Row(Modifier.fillMaxWidth().padding(top=6.dp).testTag("weekly.rank.details.days"),horizontalArrangement=Arrangement.spacedBy(4.dp)) {
            val peak=(r.days.maxOrNull()?:1.0).coerceAtLeast(.001)
            repeat(7){i->
                val label=weeklyDay(i,true)+", "+displayTime(r.days[i],hours)
                Column(Modifier.weight(1f).semantics{contentDescription=label},horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(3.dp)){
                    Text(weeklyDay(i),fontSize=9.sp,color=k.muted,maxLines=1)
                    Box(Modifier.fillMaxWidth().height(3.dp).background(k.ink.copy(alpha=.12f))){
                        Box(Modifier.fillMaxWidth((r.days[i]/peak).toFloat().coerceIn(0f,1f)).fillMaxHeight().background(accent))
                    }
                    Text((r.days[i]/60).roundToInt().toString(),color=k.ink,fontWeight=FontWeight.Bold,fontSize=11.sp)
                }
            }
        }
    }
}
@Composable internal fun SkipPanel(w:WeekReport,art:Map<String,String>,motion:Boolean) {
    val k=skin();val accent=weeklyAccent(k)
    var expanded by rememberSaveable{mutableStateOf(false)}
    var tab by rememberSaveable{mutableIntStateOf(0)}
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(k.radius)).background(k.panel).padding(horizontal=13.dp)) {
        val state=tr(if(expanded)"Weekly collapse" else "Weekly details")
        Row(Modifier.fillMaxWidth().heightIn(min=52.dp).testTag("weekly.skips.disclosure").clickable{expanded=!expanded}.semantics{stateDescription=state},verticalAlignment=Alignment.CenterVertically) {
            Text(tr("Weekly skip summary"),Modifier.weight(1f),color=k.ink,fontWeight=FontWeight.Bold,fontSize=16.sp)
            Text(if(expanded)"⌃" else "⌄",color=accent,fontSize=19.sp)
        }
        if(expanded)Column(Modifier.padding(bottom=12.dp),verticalArrangement=Arrangement.spacedBy(10.dp)) {
            StatRow("Weekly completion",if(w.plays==0)"—" else weeklyFormat("Weekly completion value",w.completion),"weekly.skips.completion")
            if(w.skips.isEmpty())Hint("Weekly no skips") else {
                StatRow("Weekly skips",w.skipCount.toString(),"weekly.skips.total")
                StatRow("Weekly first skip",weeklyFormat("%.1f s",w.fastestSkip?:0.0),"weekly.skips.fastest")
                StatRow("Weekly average skip",weeklyFormat("%.1f s",w.averageSkip?:0.0),"weekly.skips.average")
                WeeklyRankSwitch(listOf("Weekly fastest","Weekly frequent","Weekly average"),tab,false,motion){tab=it}
                w.skipRows(SkipOrder.entries[tab]).forEachIndexed{i,r->
                    val spoken=r.title+", "+r.artist+", "+weeklyFormat("Weekly skip details",r.count,r.fastest,r.average)
                    val metric=when(tab){1->"×${r.count}";2->weeklyFormat("%.1f s",r.average);else->weeklyFormat("%.1f s",r.fastest)}
                    Row(Modifier.fillMaxWidth().testTag("weekly.skips.row.$i").semantics{contentDescription=spoken},
                        verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(9.dp)){
                        WeeklyArt(art[coverKey(r.artworkId)],38.dp)
                        Column(Modifier.weight(1f)){
                            Text(r.title,color=k.ink,fontWeight=FontWeight.Bold,fontSize=13.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                            Text(r.artist,color=k.muted,fontSize=12.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                        }
                        Text(metric,color=accent,fontWeight=FontWeight.Bold,fontSize=13.sp)
                    }
                }
            }
        }
    }
}
