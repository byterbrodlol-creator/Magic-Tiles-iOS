package dev.magictiles.android.sources

import android.content.Context
import dev.magictiles.android.library.LibraryStore
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONArray
import org.json.JSONObject
import java.io.*
import java.security.MessageDigest
import java.util.UUID

/** Separate Android replica namespace: no unverified platform-specific ledger is advertised to iOS readers.
 * Each entity is resolved as a unit. A stale live record cannot resurrect a tombstone. */
internal object CloudSync {
    private val lock=Mutex()
    private const val max=16*1024*1024
    private fun digest(bytes:ByteArray)=MessageDigest.getInstance("SHA-256").digest(bytes)
    private fun hex(bytes:ByteArray)=bytes.joinToString(""){"%02x".format(it)}
    private fun canonical(v:Any?):String=when(v){
        is JSONObject->v.keys().asSequence().toList().sorted().joinToString(",","{","}"){JSONObject.quote(it)+":"+canonical(v.get(it))}
        is JSONArray->(0 until v.length()).joinToString(",","[","]"){canonical(v.get(it))}
        is String->JSONObject.quote(v);null,JSONObject.NULL->"null";else->v.toString()
    }
    private fun payloads(state:JSONObject):Map<String,JSONObject> = buildMap{
        for((group,prefix) in listOf("tracks" to "track/","playlists" to "list/")){
            val rows=state.getJSONArray(group)
            for(i in 0 until rows.length()){val obj=rows.getJSONObject(i);val key=prefix+UUID.fromString(obj.getString("id")).toString()
                require(put(key,obj)==null){"Duplicate sync record"}}
        }
    }
    private fun compare(a:JSONObject,b:JSONObject):Int{
        fun epoch(s:JSONObject)=if(s.isNull("digest"))s.getLong("counter")else s.optLong("delete",0)
        return compareValuesBy(a,b,{epoch(it)},{it.getLong("counter")},{it.isNull("digest")},{it.getString("device")},{it.optString("digest")})
    }
    private fun read(f:File,strict:Boolean):JSONObject=DataInputStream(f.inputStream().buffered()).use{input->
        require(ByteArray(8).also{input.readFully(it)}.contentEquals(SpectrumBackup.magic));val n=input.readLong();require(n in 1..max.toLong())
        val sum=ByteArray(32).also{input.readFully(it)};val bytes=ByteArray(n.toInt()).also{input.readFully(it)}
        require(MessageDigest.isEqual(sum,digest(bytes)));val manifest=JSONObject(String(bytes,Charsets.UTF_8));require(manifest.getInt("version")==2)
        if(strict)require(manifest.getJSONArray("resources").length()==0 && input.read()==-1)
        manifest
    }
    private fun write(f:File,manifest:JSONObject){val bytes=manifest.toString().toByteArray();require(bytes.size<=max)
        DataOutputStream(f.outputStream().buffered()).use{out->out.write(SpectrumBackup.magic);out.writeLong(bytes.size.toLong());out.write(digest(bytes));out.write(bytes)}}
    private fun manifest(state:JSONObject)=JSONObject().put("version",2).put("created",System.currentTimeMillis()/1000.0-978307200.0)
        .put("state",state).put("resources",JSONArray())
    private fun state(rows:Map<String,JSONObject>)=JSONObject().put("tracks",JSONArray(rows.filterKeys{it.startsWith("track/")}.values.toList()))
        .put("playlists",JSONArray(rows.filterKeys{it.startsWith("list/")}.values.toList()))
    private fun stamp(counter:Long,epoch:Long,device:String,digest:String?,old:JSONObject?)=JSONObject().apply{
        put("counter",counter);put("device",device);put("delete",epoch);put("digest",digest?:JSONObject.NULL)
        old?.optString("ref")?.takeIf{it.isNotBlank()}?.let{put("ref",it)}
    }
    suspend fun synchronize(store:CloudStore,s:CloudSlot):Int=withContext(Dispatchers.IO){lock.withLock{
        require(store.flag(s,"sync") && store.flag(s,"write")){"Enable cloud sync first"}
        val c=store.appContext;val prefs=c.getSharedPreferences("cloud-sync",Context.MODE_PRIVATE)
        val device=prefs.getString("device",null)?:UUID.randomUUID().toString().also{prefs.edit().putString("device",it).commit()}
        val tmp=File.createTempFile("sync-",".spectrum",c.cacheDir)
        try{
            SpectrumBackup.export(c,tmp,false);val local=read(tmp,false)
            val rows=payloads(local.getJSONObject("state")).toMutableMap()
            val ledger=JSONObject(prefs.getString("ledger."+s.id,"{}")!!)
            for(key in rows.keys+ledger.keys().asSequence().toSet()){
                val old=ledger.optJSONObject(key);val body=rows[key];val value=body?.let{hex(digest(canonical(it).toByteArray()))}
                if((old?.optString("digest")?.takeUnless{it=="null"})!=value || old==null){
                    val prev=old?.getLong("counter")?:0;val epoch=if(old?.isNull("digest")==true)prev else old?.optLong("delete",0)?:0
                    val next=stamp(prev+1,epoch,device,value,old);if(body!=null)next.put("ref",if(key.startsWith("track/"))body.getString("fingerprint")else body.getString("id"));ledger.put(key,next)
                }
            }
            val candidates=CloudTransfers.versions(store,s,true).filterNot{it.name.startsWith("SpectrumAndroidSync_"+device+"_")}
                .groupBy{it.name.split('_').getOrNull(1)}.values.mapNotNull{xs->xs.maxByOrNull{it.name}}.take(64)
            val incoming=HashSet<String>();val verified=mutableListOf<CloudEntry>()
            for(entry in candidates){ensureActive();if(!store.flag(s,"sync"))error("Sync disabled")
                if(entry.size>max+48L || prefs.getString("seen."+s.id+"."+entry.name,null)==entry.rev) continue
                val downloaded=CloudTransfers.fetch(store,s,entry);try{
                    val m=read(downloaded,true);val remote=m.getJSONObject("androidLedger");val bodies=payloads(m.getJSONObject("state"))
                    val claimed=m.getString("androidDevice");require(UUID.fromString(claimed).toString()==claimed && entry.name.startsWith("SpectrumAndroidSync_"+claimed+"_"))
                    require(remote.length()<=100000&&bodies.keys.all{remote.has(it)})
                    for(key in remote.keys()){
                        require(key.matches(Regex("(?:track|list)/[0-9a-f-]{36}")));val next=remote.getJSONObject(key);val count=next.getLong("counter")
                        require(count in 1..999999999999L&&next.getLong("delete") in 0 until count);UUID.fromString(next.getString("device"))
                        val body=bodies[key];require(if(body==null)next.isNull("digest")else next.getString("digest")==hex(digest(canonical(body).toByteArray())))
                        val old=ledger.optJSONObject(key)
                        if(old==null||compare(next,old)>0){if(body==null)rows.remove(key)else rows[key]=body;ledger.put(key,next);incoming.add(key)}
                    }
                    verified.add(entry)
                }finally{downloaded.delete()}
            }
            val ownHash=hex(digest(canonical(ledger).toByteArray()))
            val publish=prefs.getString("sent."+s.id,null)!=ownHash || incoming.isNotEmpty()
            fun commitLocal(){
                // A failed publish cannot make already-applied remote rows look like local edits.
                val commit=prefs.edit().putString("ledger."+s.id,ledger.toString())
                verified.forEach{commit.putString("seen."+s.id+"."+it.name,it.rev)}
                check(commit.commit()){"Could not record the local synchronization checkpoint"}
            }
            if(incoming.isNotEmpty()){
                // Resolve deletions against the current local identity, not remote paths or a title.
                write(tmp,manifest(state(rows.filterKeys{it in incoming})))
                val lib=LibraryStore.get(c)
                val mappings=c.getSharedPreferences("spectrum-ids",Context.MODE_PRIVATE)
                val mappedLists=lib.observePlaylists().first().mapNotNull{p->mappings.getString("list/"+p.id,null)?.lowercase()?.let{it to p.id}}.toMap()
                val removeSongs=mutableSetOf<String>();val removeLists=mutableSetOf<Long>()
                for(key in incoming)if(ledger.getJSONObject(key).isNull("digest")){
                    val ref=ledger.getJSONObject(key).optString("ref")
                    val identity=key.substringAfter('/')
                    if(key.startsWith("track/") && ref.matches(Regex("[0-9a-f]{64}")) && mappings.getString("song/"+ref,null)?.lowercase()==identity)
                        removeSongs.add(ref)
                    else if(key.startsWith("list/"))mappedLists[identity]?.let(removeLists::add)
                }
                tmp.inputStream().use{input->SpectrumBackup.prepare(c,input).use{prepared->
                    // A private checkpoint stays available for user recovery. The database batch itself
                    // rolls back all tracks, lists and tombstones if any write in the batch fails.
                    SpectrumBackup.save(c,false,"Safety",includeStats=true)
                    ensureActive()
                    withContext(NonCancellable){prepared.applyReplica(c,removeSongs,removeLists);commitLocal()}
                }}
            } else commitLocal()
            if(publish){
                val result=manifest(state(rows)).put("androidDevice",device).put("androidLedger",ledger)
                write(tmp,result);CloudTransfers.put(store,s,tmp,"SpectrumAndroidSync_${device}_${System.currentTimeMillis()}_${UUID.randomUUID()}.spectrum")
                check(prefs.edit().putString("sent."+s.id,ownHash).commit()){"Backup uploaded, but the local publish checkpoint could not be saved"}
            }
            incoming.size

        }finally{tmp.delete()}
    }}
}
