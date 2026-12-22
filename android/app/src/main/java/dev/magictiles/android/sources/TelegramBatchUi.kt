package dev.magictiles.android.sources

import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedCard
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.invisibleToUser
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import dev.magictiles.android.settings.tr
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance

/** Shared production catalog items. The fixture supplies data above the worker's transport boundary. */
internal fun LazyListScope.telegramCatalogNotice(notice:String){
    if(notice.isNotBlank())item{
        Text(notice,style=MaterialTheme.typography.bodySmall,modifier=Modifier.testTag("telegram.catalog.notice"))
    }
}

internal fun LazyListScope.telegramTransferRows(
    s:TgState,batch:TelegramBatchSnapshot?,runner:TelegramBatch?,transferFraction:Float?,accent:Color,
    requestImport:(List<TgAudio>,Boolean)->Unit,
){
    val inTransfer=batch?.running==true
    if(s.audios.size>1&&batch==null)item{
        TelegramSourceAction(tr("Get all"),enabled=!s.busy,collection=true){requestImport(s.audios,false)}
    }
    if(batch!=null)item{
        TelegramBatchControls(batch,transferFraction,accent,canRetry=!s.busy,
            onCancel={runner?.cancel()},onRetry={runner?.start()})
    }
    val transferRows=batch?.rows.orEmpty().associateBy{it.audio.message}
    itemsIndexed(s.audios,key={_,a->a.message}){_,a->
        val entered=transferRows[a.message]
        if(entered!=null)TelegramBatchStatusRow(entered,accent,transferFraction,duringBatch=inTransfer,canRetry=!s.busy,
            onRetry={runner?.start(a.message)})
        else OutlinedCard(Modifier.fillMaxWidth()){
            Column(Modifier.padding(12.dp)){
                Text(a.title);Text(a.artist,style=MaterialTheme.typography.bodySmall)
                Row{
                    TextButton(onClick={requestImport(listOf(a),true)},enabled=!s.busy&&!inTransfer){Text("Download & play")}
                    TextButton(onClick={requestImport(listOf(a),false)},enabled=!s.busy&&!inTransfer){Text("Import")}
                }
            }
        }
    }
}

/** The screen already receives this source's fraction. Only retain it for the visible owned attempt. */
@Composable internal fun telegramFileProgress(runner:TelegramBatch?,batch:TelegramBatchSnapshot?,source:TgState,
    accountId:String?):Float?{
    var receipt by remember(runner){mutableStateOf<TelegramFileProgress?>(null)}
    val active=batch?.takeIf{it.running}?.rows?.firstOrNull{it.phase==TelegramBatchRowState.Downloading}
    val current=if(batch!=null&&active!=null&&runner!=null&&runner.plan.origin.matches(source,accountId)&&source.audios.contains(active.audio)){
        val live=runner.state.value
        val stillActive=live.attempt==batch.attempt&&live.running&&live.rows.any{
            it.phase==TelegramBatchRowState.Downloading&&it.saved==null&&
                it.audio.message==active.audio.message&&it.audio.file==active.audio.file
        }
        // StateFlow and Compose can briefly disagree about which row is active. In that case
        // tolerate the missing sample rather than applying a new file's percent to the old row.
        TelegramFileProgress.receive(receipt,batch.attempt,active.audio.message,active.audio.file,
            source.fraction.takeIf{stillActive})
    }else null
    // Store only after a successful composition. Rendering uses the same receipt for both rails.
    SideEffect{if(receipt!==current)receipt=current}
    return current?.value
}

@Composable internal fun TelegramBatchControls(batch:TelegramBatchSnapshot,fraction:Float?,accent:Color,
    canRetry:Boolean,onCancel:()->Unit,onRetry:()->Unit){
    Column(Modifier.fillMaxWidth().padding(vertical=4.dp).testTag("telegram.batch.controls"),
        verticalArrangement=Arrangement.spacedBy(8.dp)){
        val completed=batch.fraction(fraction)
        Box(Modifier.fillMaxWidth().testTag("telegram.batch.progress").semantics{
            progressBarRangeInfo=ProgressBarRangeInfo(completed,0f..1f)
        }){SourceTransferRail(accent,completed)}
        Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceBetween){
            val status=tr(when(batch.phase){
                TelegramBatchPhase.Running->"Downloading audio"
                TelegramBatchPhase.Saved->"Saved to music library"
                TelegramBatchPhase.Partial->"Telegram partial collection"
                TelegramBatchPhase.Cancelled->"Artist cancelled"
            })
            SourceLabel(status,12,Modifier.weight(1f),SourceOfflineMuted,lines=1)
            SourceLabel("${batch.saved} / ${batch.expected}",12,color=SourceOfflineMuted,lines=1)
        }
        // Keep the action slot measured when Cancel switches to Retry or completion.
        Box(Modifier.fillMaxWidth().height(44.dp),contentAlignment=Alignment.CenterStart){
            if(batch.running)TelegramBatchAction("Cancel","telegram.batch.cancel",accent,true,onCancel)
            else if(batch.failed>0)TelegramBatchAction("Retry failed","telegram.batch.retry",accent,canRetry,onRetry)
        }
    }
}

@Composable internal fun TelegramBatchStatusRow(row:TelegramBatchRow,accent:Color,fraction:Float?,
    duringBatch:Boolean,canRetry:Boolean,onRetry:()->Unit){
    val active=row.phase==TelegramBatchRowState.Downloading
    val saved=row.phase==TelegramBatchRowState.Saved
    val failed=row.phase==TelegramBatchRowState.Failed
    val apple=LocalAppearance.current!=Appearance.Spectrum
    val error=Color(.98f,.64f,.60f)
    val motion=sourceReduced()
    val fileFraction by animateFloatAsState(when {
        active->fraction?.takeIf{it.isFinite()}?.coerceIn(0f,1f)?:0f
        saved||failed->1f
        else->0f
    },if(motion)snap()else tween(280,easing=LinearEasing),label="Telegram recording progress")
    Row(Modifier.fillMaxWidth().background(SourceOfflineSurface)
        .padding(horizontal=10.dp,vertical=11.dp).testTag("telegram.batch.row.${row.audio.message}"),
        horizontalArrangement=Arrangement.spacedBy(10.dp),verticalAlignment=Alignment.CenterVertically){
        Box(Modifier.size(46.dp).background(SourceSurface),contentAlignment=Alignment.Center){
            SourceIcon(SourceGlyph.NOTE,SourceOfflineMuted,18.dp)
            Canvas(Modifier.matchParentSize()){
                val inset=1.25.dp.toPx()
                val track=Path().apply{
                    moveTo(inset,inset);lineTo(size.width-inset,inset);lineTo(size.width-inset,size.height-inset)
                    lineTo(inset,size.height-inset);close()
                }
                val rail=Stroke(2.5.dp.toPx())
                drawPath(track,Color(.38f,.38f,.38f),style=rail)
                if(fileFraction>0f){
                    val selected=if(fileFraction>=1f)track else Path().apply {
                        val measure=PathMeasure().also{it.setPath(track,false)}
                        measure.getSegment(0f,measure.length*fileFraction,this,true)
                    }
                    val colors=if(failed)listOf(error,error)else if(apple)listOf(accent,accent) else
                        listOf(Color(.9f,1f,.54f),accent,Color(.58f,.9f,.69f),Color(.66f,.85f,.82f),accent)
                    drawPath(selected,Brush.linearGradient(colors,Offset.Zero,Offset(size.width,size.height)),style=rail)
                }
            }
        }
        Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(4.dp)){
            SourceLabel(row.audio.title,13,weight=FontWeight.Bold,lines=2)
            if(row.audio.artist.isNotBlank())SourceLabel(row.audio.artist,12,color=SourceOfflineMuted,lines=1)
        }
        val stateLabel=tr(when(row.phase){
            TelegramBatchRowState.Waiting->"Waiting";TelegramBatchRowState.Downloading->"Downloading"
            TelegramBatchRowState.Saved->"Saved";TelegramBatchRowState.Failed->"Failed"
        }).let{if(apple)it else it.uppercase()}
        Box(contentAlignment=Alignment.CenterEnd){
            SourceLabel(tr("Downloading").let{if(apple)it else it.uppercase()},10,Modifier.alpha(0f).semantics{invisibleToUser()},
                color=SourceOfflineMuted,weight=FontWeight.Bold,lines=1)
            Row(horizontalArrangement=Arrangement.spacedBy(4.dp),verticalAlignment=Alignment.CenterVertically){
                if(saved)SourceIcon(SourceGlyph.CHECK,accent,14.dp)
                SourceLabel(stateLabel,10,color=if(failed)error else if(saved)accent else SourceOfflineMuted,
                    weight=FontWeight.Bold,lines=1)
            }
        }
        if(failed&&!duringBatch){
            TelegramBatchAction("Retry","telegram.batch.retry.${row.audio.message}",accent,canRetry,onRetry,
                description=tr("Retry")+" "+row.audio.title)
        }
    }
}

@Composable private fun TelegramBatchAction(key:String,tag:String,accent:Color,enabled:Boolean,onClick:()->Unit,description:String?=null){
    SourcePress(Modifier.testTag(tag).then(if(description==null)Modifier else Modifier.semantics{contentDescription=description}),
        enabled=enabled,menu=true,onClick=onClick){
        Box(Modifier.widthIn(min=44.dp).heightIn(min=44.dp).padding(horizontal=8.dp),contentAlignment=Alignment.Center){
            SourceLabel(tr(key),12,color=accent.copy(alpha=if(enabled)1f else .45f),weight=FontWeight.SemiBold,lines=1)
        }
    }
}
