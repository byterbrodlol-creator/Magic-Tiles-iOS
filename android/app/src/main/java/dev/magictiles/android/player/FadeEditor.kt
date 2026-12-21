package dev.magictiles.android.player

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.dp
import dev.magictiles.android.model.Track
import dev.magictiles.android.settings.tr
import kotlin.math.*

@Composable internal fun FadeEditor(track:Track,durationMs:Long,onClose:()->Unit){
    val p=LocalContext.current.visualPrefs()
    val old=remember(track.id){p.fadeEdit(track.id)}
    val ticks=(durationMs/100).coerceIn(1,Int.MAX_VALUE.toLong()).toInt()
    val defaultSpan=(p.getFloat("crossfadeSeconds",5f)*10).roundToInt().coerceIn(1,120)
    var mode by remember{mutableStateOf(old?.mode ?: "inherit")}
    var curve by remember{mutableStateOf(old?.curve ?: p.getString("crossfadeCurve","equalPower") ?: "equalPower")}
    var start by remember{mutableIntStateOf(((old?.start?.div(100))?.toInt() ?: (ticks-defaultSpan)).coerceIn(0,ticks-1))}
    var length by remember{mutableIntStateOf((((old?.end?.div(100))?.toInt() ?: ticks)-start).coerceIn(1,minOf(120,ticks-start)))}
    AlertDialog(onDismissRequest=onClose,title={Text(tr("Smart Crossfade"))},text={
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState())){
            Text(track.title,style=MaterialTheme.typography.titleMedium)
            listOf("inherit" to "Use player settings","automatic" to "Automatic","manual" to "Manual","off" to "Off").forEach{(key,title)->
                TextButton(onClick={mode=key}){Text((if(mode==key)"✓  " else "")+tr(title))}
            }
            if(mode=="manual"){
                fun update(s:Int){start=s.coerceIn(0,ticks-1);length=length.coerceIn(1,minOf(120,ticks-start))}
                TickEditor(tr("Start point"),start,0,ticks-1){update(it)}
                TickEditor(tr("Duration"),length,1,minOf(120,ticks-start)){length=it}
                Text(tr("Track end")+": "+msLabel((start+length)*100L))
            }
            if(mode=="automatic" || mode=="manual"){
                Text(tr("Fade curve"))
                listOf("linear" to "Linear","equalPower" to "Equal power","sCurve" to "S-curve").forEach{(key,text)->
                    TextButton(onClick={curve=key}){Text((if(curve==key)"✓  " else "")+tr(text))}
                }
            }
        }
    },confirmButton={TextButton(onClick={p.storeFade(track.id,if(mode=="inherit") null else FadeEdit(mode,start*100L,(start+length)*100L,curve));onClose()}){Text(tr("Save"))}},
        dismissButton={TextButton(onClick=onClose){Text(tr("Cancel"))}})
}
@Composable private fun TickEditor(label:String,tick:Int,min:Int,max:Int,onChange:(Int)->Unit){
    Text(label+"  "+("%.1f s".format(tick/10.0)))
    Row{
        TextButton(onClick={onChange(tick-1)},enabled=tick>min){Text("−0.1")}
        if(max>min)Slider(value=tick.toFloat(),onValueChange={onChange(it.roundToInt().coerceIn(min,max))},valueRange=min.toFloat()..max.toFloat(),
            modifier=Modifier.weight(1f).semantics{contentDescription=label})
        TextButton(onClick={onChange(tick+1)},enabled=tick<max){Text("+0.1")}
    }
}
