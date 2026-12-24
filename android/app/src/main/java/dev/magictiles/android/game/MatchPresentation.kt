package dev.magictiles.android.game

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import dev.magictiles.android.settings.tr
import org.json.JSONObject
import java.text.NumberFormat
import java.util.Locale
import kotlin.math.roundToInt

private fun MatchRole.label()=stems.joinToString(" + "){it.replaceFirstChar{c->c.titlecase(Locale.getDefault())}}+
        (part?.let{" · Part $it"}.orEmpty())

@Composable
internal fun MatchHud(members:List<JSONObject>,offer:MatchOffer,player:String,connected:Boolean,accent:Color) {
    val locale=LocalConfiguration.current.locales[0]
    val lines=remember(members,offer){MatchStandings.order(members.map(MatchLine::from),offer.mode,offer::countFor,false)}
    Column(horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(4.dp)) {
        if(offer.mode==MatchMode.ENSEMBLE){
            val points=lines.sumOf{it.score};val combo=lines.sumOf{it.perfect+it.great+it.cool}
            HudChip("TEAM ${NumberFormat.getIntegerInstance(locale).format(points)} · $combo COMBO")
            offer.roles.find{it.player==player}?.let{HudChip(it.label())}
        }
        Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(5.dp,Alignment.CenterHorizontally)){
            lines.filter{it.id!=player}.take(3).forEach{line->
                val metric=if(line.state=="eliminated")tr("OUT") else if(offer.mode==MatchMode.SURVIVAL)
                    NumberFormat.getIntegerInstance(locale).format(line.score) else MatchStandings.text(line,offer.mode,offer.countFor(line.id),locale)
                val leader=offer.mode!=MatchMode.ENSEMBLE && line.id==lines.firstOrNull()?.id
                HudChip("${line.name} · $metric",Modifier.weight(1f,fill=false),crown=if(leader)accent else null)
            }
        }
        if(!connected)HudChip(tr("Reconnecting…"))
    }
}
@Composable
private fun HudChip(label:String,modifier:Modifier=Modifier,crown:Color?=null) {
    Row(modifier.background(Color(0xDB17131B),RoundedCornerShape(20.dp)).padding(horizontal=8.dp,vertical=5.dp),
        horizontalArrangement=Arrangement.spacedBy(4.dp),verticalAlignment=Alignment.CenterVertically){
        if(crown!=null)MatchCrownMark(crown,tr("Crown"))
        Text(label,color=Color.White,style=MaterialTheme.typography.labelSmall,fontWeight=FontWeight.Bold,
            maxLines=1,overflow=TextOverflow.Ellipsis)
    }
}
@Composable
internal fun MatchResultCard(line:MatchLine,offer:MatchOffer,mine:Boolean) {
    val locale=LocalConfiguration.current.locales[0]
    val percent=offer.mode==MatchMode.ACCURACY||offer.mode==MatchMode.SURVIVAL
    val isTeam=offer.mode==MatchMode.ENSEMBLE
    val winner=line.rank==1&&line.state!="left"&&!isTeam
    var entered by remember(line.id){mutableStateOf(false)}
    LaunchedEffect(line.id){entered=true}
    val value by animateFloatAsState(if(entered)line.metric(offer.mode,offer.countFor(line.id)).toFloat() else 0f,
        animationSpec=tween(540),label="match result metric")
    val detail=when{
        isTeam->offer.roles.find{it.player==line.id}?.label()?:tr("Part")
        line.state=="left"->tr("Left match")
        winner->tr("WINNER")
        offer.mode==MatchMode.SURVIVAL->tr(if(line.state=="eliminated")"Eliminated" else "Finished")
        else->NumberFormat.getPercentInstance(locale).format(line.accuracy(offer.countFor(line.id)))+" "+tr("Accuracy")
    }
    val color=if(winner)MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface
    Surface(Modifier.fillMaxWidth().padding(vertical=4.dp),shape=RoundedCornerShape(14.dp),
        color=MaterialTheme.colorScheme.surfaceContainerHigh,tonalElevation=if(winner)5.dp else 0.dp){
        Row(Modifier.fillMaxWidth().padding(12.dp),horizontalArrangement=Arrangement.spacedBy(10.dp),verticalAlignment=Alignment.CenterVertically){
            if(!isTeam)Text(if(line.rank>0)line.rank.toString().padStart(2,'0') else "–",style=MaterialTheme.typography.headlineSmall,color=color,fontWeight=FontWeight.Black)
            Box(Modifier.size(36.dp).background(color.copy(alpha=.20f),CircleShape),contentAlignment=Alignment.Center) {
                Text(line.name.take(1).uppercase(locale),color=color,fontWeight=FontWeight.Black)
            }
            Column(Modifier.weight(1f)){
                Text(line.name+(if(mine)" · "+tr("YOU") else ""),maxLines=1,overflow=TextOverflow.Ellipsis,fontWeight=FontWeight.Black)
                Text(detail,style=MaterialTheme.typography.labelSmall,maxLines=2,color=MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Column(horizontalAlignment=Alignment.End){
                Text(if(percent)NumberFormat.getPercentInstance(locale).apply{maximumFractionDigits=1}.format(value)
                    else NumberFormat.getIntegerInstance(locale).format(value.roundToInt()),color=color,
                    fontWeight=FontWeight.Black,style=MaterialTheme.typography.headlineSmall)
                Text(if(percent)"${line.score} "+tr("pts") else tr(if(isTeam)"PART SCORE" else "POINTS"),style=MaterialTheme.typography.labelSmall)
            }
        }
    }
}
