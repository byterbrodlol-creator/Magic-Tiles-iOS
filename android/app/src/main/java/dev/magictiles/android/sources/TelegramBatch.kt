package dev.magictiles.android.sources

import dev.magictiles.android.model.Track
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

internal data class TelegramBatchOrigin(val owner:String?,val bot:String,val collection:String?,val cardMessage:Long?,val chat:Long){
    fun matches(s:TgState,currentOwner:String?):Boolean =
        owner==currentOwner&&s.phase=="Ready"&&s.gate==null&&s.connectedBot.equals(bot,true)&&
            s.collection==collection&&s.card?.message==cardMessage&&s.audios.any{it.chatId==chat}
}
internal data class TelegramBatchPlan(
    val origin:TelegramBatchOrigin,val rows:List<TgAudio>,val expected:Int,val collectionKey:String?,val name:String,
    val play:Boolean,
){
    companion object {
        fun create(state:TgState,owner:String?,selection:List<TgAudio>,play:Boolean):TelegramBatchPlan?{
            val rows=selection.distinctBy{it.message}
            val first=rows.firstOrNull()?:return null
            val bot=state.connectedBot.takeIf{it.isNotBlank()}?:return null
            val collection=state.collection
            val card=state.card
            val origin=TelegramBatchOrigin(owner,bot,collection,card?.message,first.chatId)
            if(first.chatId==0L || !origin.matches(state,owner))return null
            val eligible=state.audios.toHashSet()
            if(rows.any{it.chatId!=first.chatId || it !in eligible})return null
            val isBatch=rows.size>1
            val key=if(!isBatch)null else collection?.let{canonical->
                "spotify:"+canonical.substringAfter("open.spotify.com/").replace('/',':')
            }?:if(card?.kind=="album")"telegram:album:${card.artist}:${card.name}:${card.total}"
            else "telegram:collection:$bot:${first.message}"
            val name=card?.name?.takeIf{it.isNotBlank()}?:collection?.substringAfterLast('/')?.let{"Telegram · ${it.take(7)}"}
                ?:"Telegram · ${first.title}"
            return TelegramBatchPlan(origin,rows,if(isBatch)maxOf(rows.size,card?.total?:0)else 1,
                key,name.take(240),play)
        }
    }
}

internal enum class TelegramBatchRowState{Waiting,Downloading,Saved,Failed}
internal enum class TelegramBatchPhase{Running,Saved,Partial,Cancelled}
internal data class TelegramBatchRow(val audio:TgAudio,val phase:TelegramBatchRowState,val saved:Track?=null)
internal data class TelegramBatchSnapshot(val rows:List<TelegramBatchRow>,val expected:Int,val phase:TelegramBatchPhase){
    val running get()=phase==TelegramBatchPhase.Running
    val saved get()=rows.count{it.phase==TelegramBatchRowState.Saved}
    val failed get()=rows.count{it.phase==TelegramBatchRowState.Failed}
    fun fraction(current:Float?):Float{
        if(expected<1)return 0f
        if(saved>=expected)return 1f
        val valid=current?.takeIf{it.isFinite()&&rows.any{r->r.phase==TelegramBatchRowState.Downloading}}?.coerceIn(0f,1f)?:0f
        return ((saved+valid)/expected).coerceIn(0f,Math.nextDown(1f))
    }
}

/**
 * Screen-owned job for already returned recordings. Retry is manual and local to the same verified
 * query; it does not dispatch a bot callback, request assets again, or cancel another worker.
 */
internal class TelegramBatch(
    val plan:TelegramBatchPlan,private val scope:CoroutineScope,private val eligible:()->Boolean,
    private val download:suspend(TgAudio)->Track,private val persist:suspend(List<String>)->Unit,
    private val onPlay:(Track)->Unit={},
){
    private val snapshot=MutableStateFlow(TelegramBatchSnapshot(
        plan.rows.map{TelegramBatchRow(it,TelegramBatchRowState.Waiting)},plan.expected,TelegramBatchPhase.Partial))
    val state=snapshot.asStateFlow()
    @Volatile private var active:Job?=null
    private var started=false

    private fun update(message:Long,phase:TelegramBatchRowState,saved:Track?=null){
        snapshot.value=snapshot.value.copy(rows=snapshot.value.rows.map{
            if(it.audio.message==message)it.copy(phase=phase,saved=saved?:it.saved)else it
        })
    }

    /** Calls come from the Compose screen's main dispatcher. */
    fun start(retry:Long?=null):Boolean{
        if(active!=null||!eligible())return false
        val first=!started
        if(first&&retry!=null)return false
        val rows=snapshot.value.rows.filter{
            it.phase!=TelegramBatchRowState.Saved&&(retry==null||it.audio.message==retry)
        }
        if(rows.isEmpty())return false
        started=true
        val selected=rows.map{it.audio.message}.toSet()
        snapshot.value=snapshot.value.copy(phase=TelegramBatchPhase.Running,rows=snapshot.value.rows.map{
            if(it.audio.message in selected)it.copy(phase=TelegramBatchRowState.Waiting)else it
        })
        val job=scope.launch(start=CoroutineStart.LAZY){
            fun current(){
                ensureActive()
                if(!eligible())throw CancellationException("This Telegram result is no longer active")
            }
            var completed=false
            try {
                for(row in rows){
                    current()
                    val id=row.audio.message
                    update(id,TelegramBatchRowState.Downloading)
                    try {
                        // A failed library write can reuse a previously downloaded and validated track.
                        val track=row.saved?:download(row.audio)
                        current()
                        update(id,TelegramBatchRowState.Downloading,track)
                        if(plan.collectionKey!=null){
                            val ids=snapshot.value.rows.mapNotNull{
                                it.saved?.id?.takeIf{_->it.phase==TelegramBatchRowState.Saved||it.audio.message==id}
                            }
                            persist(ids)
                        }
                        update(id,TelegramBatchRowState.Saved,track)
                    }catch(_:TimeoutCancellationException){
                        current()
                        update(id,TelegramBatchRowState.Failed)
                    }catch(e:CancellationException){throw e}
                    catch(_:Exception){current();update(id,TelegramBatchRowState.Failed)}
                }
                current()
                completed=true
                if(first&&plan.play) snapshot.value.rows.firstOrNull{it.phase==TelegramBatchRowState.Saved}?.saved?.let(onPlay)
            }finally{
                val latest=snapshot.value
                snapshot.value=latest.copy(
                    rows=if(completed)latest.rows else latest.rows.map{
                        if(it.phase!=TelegramBatchRowState.Saved&&it.audio.message in selected)
                            it.copy(phase=TelegramBatchRowState.Failed)else it
                    },
                    phase=if(!completed)TelegramBatchPhase.Cancelled
                        else if(latest.saved>=latest.expected)TelegramBatchPhase.Saved else TelegramBatchPhase.Partial
                )
                active=null
            }
        }
        active=job
        // A dispatched job can be cancelled before it first enters its body/finally.
        job.invokeOnCompletion{
            if(active===job){
                val latest=snapshot.value
                snapshot.value=latest.copy(phase=TelegramBatchPhase.Cancelled,rows=latest.rows.map{
                    if(it.phase!=TelegramBatchRowState.Saved&&it.audio.message in selected)
                        it.copy(phase=TelegramBatchRowState.Failed)else it
                })
                active=null
            }
        }
        if(!job.start())return false
        return true
    }

    fun cancel(){active?.cancel()}
}
