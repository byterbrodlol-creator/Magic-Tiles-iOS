package dev.magictiles.android.sources

import android.content.Context
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.runtime.*
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.unit.dp
import dev.magictiles.android.settings.tr
import java.text.DateFormat
import java.util.Date

internal enum class CloudOperation(val title:String){
    Connect("Cloud add account"), Scan("Scan music"), Disconnect("Cloud disconnect"),
    Pin("Keep offline"), Unpin("Release offline"), Export("Cloud export"),
    Save("Cloud save now"), Merge("Cloud merge"), Browse("Cloud versions")
}
internal enum class CloudOutcome{Done,Failed,Cancelled}
internal data class CloudEvent(val epochMs:Long,val operation:CloudOperation,val outcome:CloudOutcome)
internal object CloudActivityCodec {
    const val maxEntries=60
    fun load(value:String):List<CloudEvent>{
        if(value.length>4096)return emptyList()
        return value.lineSequence().mapNotNull{line->
            val p=line.split('|',limit=4)
            if(p.size!=3)return@mapNotNull null
            val at=p[0].toLongOrNull()?.takeIf{it>0}?:return@mapNotNull null
            val op=CloudOperation.entries.firstOrNull{it.name==p[1]}?:return@mapNotNull null
            val result=CloudOutcome.entries.firstOrNull{it.name==p[2]}?:return@mapNotNull null
            CloudEvent(at,op,result)
        }.take(maxEntries).toList()
    }
    fun save(items:List<CloudEvent>)=items.take(maxEntries).joinToString("\n"){
        "${it.epochMs}|${it.operation.name}|${it.outcome.name}"
    }
}
/** Local diagnostics contain only operation, result and time: no URIs, account names, music, tokens or server errors. */
internal object CloudActivityLog {
    private const val key="activity.v1"
    fun entries(c:Context)=CloudActivityCodec.load(c.getSharedPreferences("cloud.activity",Context.MODE_PRIVATE).getString(key,"").orEmpty())
    @Synchronized fun add(c:Context,operation:CloudOperation,outcome:CloudOutcome){
        val items=listOf(CloudEvent(System.currentTimeMillis(),operation,outcome))+entries(c)
        c.getSharedPreferences("cloud.activity",Context.MODE_PRIVATE).edit().putString(key,CloudActivityCodec.save(items)).apply()
    }
}

@Composable internal fun CloudActivityPanel(){
    val c=LocalContext.current
    val locale=LocalConfiguration.current.locales[0]
    val entries=remember(c){CloudActivityLog.entries(c)}
    LazyColumn(verticalArrangement=Arrangement.spacedBy(10.dp),contentPadding=PaddingValues(top=16.dp,bottom=32.dp)){
        if(entries.isEmpty())item{SourceLabel(tr("Cloud no activity"),13,color=SourceOfflineMuted)}
        itemsIndexed(entries){_,event->
            val status=tr(when(event.outcome){CloudOutcome.Done->"Completed";CloudOutcome.Failed->"Failed";CloudOutcome.Cancelled->"Cancelled"})
            val date=remember(event.epochMs,locale){DateFormat.getDateTimeInstance(DateFormat.MEDIUM,DateFormat.SHORT,locale).format(Date(event.epochMs))}
            SourceCloudRow(tr(event.operation.title),"$date · $status",
                if(event.outcome==CloudOutcome.Done)SourceGlyph.CHECK else SourceGlyph.RESTORE,arrow=false,onClick=null)
        }
    }
}
