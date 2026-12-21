package dev.magictiles.android.wave

import android.content.Context
import android.net.Uri
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.model.Track
import dev.magictiles.android.settings.AccountClient
import dev.magictiles.android.sources.TelegramSource
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive

/** Shared by the verified Wave tab and the full player. Never prompts for, queries or sends a new recording. */
internal class WavePreviewSaves private constructor(private val context:Context){
    private val ledger=WaveSaveLedger<ReadyWave>()
    val changes=ledger.changes
    private val source get()=TelegramSource.get(context)
    private fun currentAuthority():WaveSaveAuthority?{
        val appOwner=AccountClient.get(context).profile.value?.optString("id").orEmpty()
        val prefs=WaveProfile(context,appOwner)
        if(!prefs.flag("history"))return null
        val bot=prefs.text("bot")
        val telegramOwner=prefs.text("tgOwner")
        if(telegramOwner.toLongOrNull()?.let{it>0L}!=true||bot.isBlank())return null
        val telegram=source
        if(telegram.state.value.phase!="Ready"||telegram.lastBot()!=bot||telegram.verifiedWaveOwner()!=telegramOwner)return null
        return WaveSaveAuthority(appOwner,telegramOwner,bot)
    }
    private fun Track.key()=WaveSaveKey(id,uri)
    fun offer(session:Any,authority:WaveSaveAuthority,row:ReadyWave){
        val expected="wave-temp:telegram:${row.audio.chatId}:${row.audio.message}"
        if(authority!=currentAuthority()||row.track.id!=expected||row.track.durationMs !in 30_000..480_000||
            !Uri.parse(row.track.uri).scheme.equals("file",true))return
        ledger.offer(session,authority,row.track.key(),row)
    }
    fun forget(session:Any)=ledger.forget(session)
    fun retain(session:Any,trackIds:Set<String>)=ledger.retain(session,trackIds)
    fun state(track:Track):WaveSaveState?=if(!track.id.startsWith("wave-temp:telegram:"))null else
        currentAuthority()?.let{ledger.state(track.key(),it)}

    /** null means the tap was stale or a save of this exact grant is already running. */
    suspend fun save(track:Track,favorite:Boolean):String?{
        val authority=currentAuthority() ?: return null
        val claim=ledger.begin(track.key(),authority) ?: return null
        val coroutine=currentCoroutineContext()
        fun authorized()=ledger.valid(claim)&&currentAuthority()==authority
        fun checkActive(){coroutine.ensureActive();require(authorized()){ "Wave preview access changed" }}
        var saved:String?=null
        try{
            checkActive()
            val library=LibraryStore.get(context)
            val existing=claim.savedId
            if(existing!=null){
                // A successfully imported alias is a normal local favorite. No new Telegram read is necessary.
                val present=if(favorite)library.toggleWaveFavorite(existing){checkActive();true}
                    else library.findTrack(existing)!=null
                if(present){checkActive();saved=existing;return existing}
            }
            // Re-check the verified bot message and download right, but never start another download.
            val row=claim.value
            val local=source.waveFileForSave(authority.bot,authority.telegramOwner,row.audio,row.track.uri,::checkActive)
            checkActive()
            val imported=library.importWavePreview(local,row.audio.filename.ifBlank{"${row.track.title}.mp3"},
                row.track.title,row.track.artist,row.track.durationMs,favorite){checkActive();true}
            checkActive();saved=imported.id
            return imported.id
        }finally{ledger.finish(claim,saved)}
    }
    companion object{
        @Volatile private var instance:WavePreviewSaves?=null
        fun get(context:Context):WavePreviewSaves=instance ?: synchronized(this){
            instance ?: WavePreviewSaves(context.applicationContext).also{instance=it}
        }
    }
}
