package dev.magictiles.android.wave

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

/** An in-memory grant is scoped to the live Wave panel, app account, bot account and verified bytes. */
internal data class WaveSaveAuthority(val appOwner:String,val telegramOwner:String,val bot:String)
internal data class WaveSaveKey(val trackId:String,val uri:String)
internal data class WaveSaveState(val savedId:String?,val busy:Boolean)

internal class WaveSaveLedger<T> {
    class Entry<T> internal constructor(val session:Any,val authority:WaveSaveAuthority,val key:WaveSaveKey,val value:T){
        internal var savedId:String?=null
        internal var active:Claim<T>?=null
    }
    class Claim<T> internal constructor(internal val entry:Entry<T>,val savedId:String?){
        val authority get()=entry.authority
        val value get()=entry.value
        val key get()=entry.key
    }
    private val entries=LinkedHashMap<String,Entry<T>>()
    private val revision=MutableStateFlow(0)
    val changes=revision.asStateFlow()
    private fun changed(){revision.value++}

    @Synchronized fun offer(session:Any,authority:WaveSaveAuthority,key:WaveSaveKey,value:T){
        require(key.trackId.startsWith("wave-temp:telegram:")&&key.uri.isNotBlank())
        require(authority.telegramOwner.isNotBlank()&&authority.bot.isNotBlank())
        val old=entries[key.trackId]
        if(old!=null&&old.session===session&&old.authority==authority&&old.key==key)return
        entries.remove(key.trackId)
        while(entries.size>=12)entries.remove(entries.keys.first())
        entries[key.trackId]=Entry(session,authority,key,value);changed()
    }
    @Synchronized fun forget(session:Any){if(entries.values.removeAll{it.session===session})changed()}
    @Synchronized fun retain(session:Any,trackIds:Set<String>){
        if(entries.values.removeAll{it.session===session&&it.key.trackId !in trackIds})changed()
    }
    private fun match(key:WaveSaveKey,authority:WaveSaveAuthority):Entry<T>?=
        entries[key.trackId]?.takeIf{it.key==key&&it.authority==authority}
    @Synchronized fun state(key:WaveSaveKey,authority:WaveSaveAuthority):WaveSaveState?=match(key,authority)?.let{WaveSaveState(it.savedId,it.active!=null)}
    @Synchronized fun begin(key:WaveSaveKey,authority:WaveSaveAuthority):Claim<T>?{
        val entry=match(key,authority)?.takeUnless{it.active!=null} ?: return null
        return Claim(entry,entry.savedId).also{entry.active=it;changed()}
    }
    @Synchronized fun valid(claim:Claim<T>):Boolean=entries[claim.key.trackId]===claim.entry && claim.entry.active===claim
    @Synchronized fun finish(claim:Claim<T>,ownedId:String?=null){
        if(!valid(claim))return
        claim.entry.active=null
        if(ownedId!=null)claim.entry.savedId=ownedId
        changed()
    }
}
