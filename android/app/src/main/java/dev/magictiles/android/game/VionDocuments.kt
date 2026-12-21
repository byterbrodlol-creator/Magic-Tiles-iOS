package dev.magictiles.android.game

import android.content.Context
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.model.Track
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.*
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.MessageDigest
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import java.util.UUID
import kotlin.math.*

private fun JSONObject.stringField(k:String):String = get(k) as? String ?: error("Invalid text: $k")
private fun JSONObject.numberField(k:String):Double = (get(k) as? Number)?.toDouble()?.takeIf{it.isFinite()} ?: error("Invalid number: $k")
private fun JSONObject.intField(k:String):Int = numberField(k).let{n->require(n==n.toInt().toDouble()){"Invalid integer: $k"};n.toInt()}
private fun JSONObject.boolField(k:String):Boolean = get(k) as? Boolean ?: error("Invalid flag: $k")
private fun JSONArray.numberAt(i:Int):Double = (get(i) as? Number)?.toDouble()?.takeIf{it.isFinite()} ?: error("Invalid number")

internal data class Tempo(val time:Double,val bpm:Double)
internal data class StudioMap(val mode:Difficulty,val notes:List<Tile>,val tempo:List<Tempo> = emptyList(),
    val origin:String="manual",val edits:Int?=0,val imported:Boolean=false,val engine:String?=null,val edited:Boolean?=false) {
    fun json(fingerprint:String,duration:Double):JSONObject {
        val provenance=JSONObject().put("origin",origin).put("imported",imported)
        edits?.let{provenance.put("editCount",it)};engine?.let{provenance.put("engine",it)};edited?.let{provenance.put("wasEdited",it)}
        return JSONObject().put("version",1).put("fingerprint",fingerprint).put("mode",mode.title).put("duration",duration)
            .put("provenance",provenance).put("tempo",JSONArray().apply{tempo.forEach{put(JSONObject().put("time",it.time).put("bpm",it.bpm))}})
            .put("notes",JSONArray().apply{notes.forEachIndexed{i,n->put(JSONObject().put("id",i).put("time",n.time)
                .put("lane",n.lane).put("hold",n.hold).put("chord",n.chord).put("slide",0).put("bends",JSONArray(n.bends))
                .put("scrollSpeed",mode.speed).put("height",.225))}})
    }
    fun normalized()=notes.sortedWith(compareBy<Tile>{it.time}.thenBy{it.lane}).mapIndexed{i,n->n.copy(id=i,speed=mode.speed)}
    fun issue(duration:Double):String? {
        if(notes.isEmpty())return "No playable notes"
        if(notes.size>30000 || duration !in .001..86400.0)return "Invalid note ID or timing"
        if(tempo.size>2048 || tempo.any{!it.time.isFinite() || it.time !in 0.0..duration || it.bpm !in 20.0..400.0} ||
            tempo.zipWithNext().any{(a,b)->a.time>=b.time})return "Invalid tempo map"
        val rows=normalized().groupBy{it.time}.values.toList()
        for((i,row) in rows.withIndex()){
            for(n in row){
                if(!n.time.isFinite() || !n.hold.isFinite() || n.time<0 || n.hold<0 || n.time+n.hold>duration+.001)return "Invalid note ID or timing"
                if(n.lane !in 0..3 || n.bends.size==1 || n.bends.size>64 || n.bends.any{!it.isFinite() || n.lane+it !in 0.0..3.0}) return "Slide exits the board"
                if(n.bends.isNotEmpty() && n.hold<=0)return "Slide without a hold"
            }
            if(row.size>2 || row.size==1 && row.first().chord)return "Invalid simultaneous row"
            if(row.size==2){val a=row[0];val b=row[1];if(!a.chord || !b.chord || abs(a.lane-b.lane)!=2 || a.hold!=b.hold || a.bends!=b.bends)return "Illegal double pattern"}
            if(i>0){val prev=rows[i-1]
                if(prev.any{p->row.any{p.lane==it.lane}})return "Repeated lane in adjacent rows"
                if(row.first().time-prev.first().time-prev.first().hold<=(.225+1e-8)/mode.speed)return "Overlapping tile rows"
                if(row.size==2 && prev.size==2 && (row.first().hold<=0 || prev.first().hold<=0))return "Consecutive short double rows"
            }
        }
        return null
    }
    fun snap(time:Double,division:Int,bpm:Double=120.0):Double {
        if(division==0)return time
        val point=tempo.lastOrNull{it.time<=time}?:Tempo(0.0,bpm.coerceIn(20.0,400.0))
        val interval=240/point.bpm/division
        return min(tempo.firstOrNull{it.time>time}?.time?:Double.MAX_VALUE,point.time+round((time-point.time)/interval)*interval)
    }
    companion object {
        fun read(o:JSONObject,fp:String,duration:Double,fromFile:Boolean):StudioMap {
            require(o.intField("version")==1 && o.stringField("fingerprint")==fp && abs(o.numberField("duration")-duration)<.1){"Incompatible chart"}
            val mode=Difficulty.entries.first{it.title==o.stringField("mode")}
            val n=o.getJSONArray("notes");require(n.length()<=30000)
            val notes=(0 until n.length()).map{i->val item=n.getJSONObject(i)
                item.intField("id");item.numberField("scrollSpeed");item.numberField("height")
                val slide=item.intField("slide")
                val b=item.getJSONArray("bends");require(b.length()<=64)
                val offsets=(0 until b.length()).map{b.numberAt(it)}.ifEmpty{slide.takeIf{it!=0}?.let{listOf(0.0,it.toDouble())}.orEmpty()}
                Tile(i,item.numberField("time"),item.intField("lane"),item.numberField("hold"),mode.speed,offsets,item.boolField("chord"))
            }
            val t=o.optJSONArray("tempo")?:JSONArray();require(t.length()<=2048)
            val tempo=(0 until t.length()).map{val p=t.getJSONObject(it);Tempo(p.numberField("time"),p.numberField("bpm"))}
            if(!o.isNull("engine"))o.stringField("engine")
            if(!o.isNull("provenance"))o.getJSONObject("provenance")
            if(!o.isNull("tempo"))o.getJSONArray("tempo")
            val p=o.optJSONObject("provenance");p?.boolField("imported");val origin=p?.stringField("origin")?:"unknown"
            val engine=p?.takeIf{!it.isNull("engine")}?.stringField("engine")
            val count=p?.takeIf{!it.isNull("editCount")}?.intField("editCount")
            val edited=p?.takeIf{!it.isNull("wasEdited")}?.boolField("wasEdited")
            require(origin in setOf("generated","manual","unknown") && (engine==null || engine in setOf("Classic","Adaptive","Phonon")) &&
                (count==null || count in 0..1000000001) && !(edited==false && (count?:0)>0)){"Invalid chart provenance"}
            return StudioMap(mode,notes,tempo,origin,count,fromFile || p?.optBoolean("imported")==true,engine,edited)
        }
    }
}

internal data class VionImport(val folder:File,val audio:File,val cover:File?,val header:JSONObject,
    val signer:String?,val maps:List<StudioMap>) { fun clean(){folder.deleteRecursively()} }

internal object VionDocuments {
    private val hash=Regex("[0-9a-f]{64}")
    private fun safeKey(name:String)=VionEnvelope.hex(MessageDigest.getInstance("SHA-256").digest(name.toByteArray()))
    private fun store(c:Context,id:String,d:Difficulty,draft:Boolean,slot:String?=null):AtomicFile {
        require(slot in setOf(null,"Adaptive","Phonon"))
        val base=File(c.filesDir,"VionMaps").apply{mkdirs()}
        return AtomicFile(File(base,safeKey(id)+"-"+d.name+(slot?.let{"-"+it}?:"")+if(draft)".draft" else ".chart"))
    }
    private fun saveRaw(f:AtomicFile,json:JSONObject,keep:()->Boolean={true}) {
        val data=json.toString().toByteArray();require(data.size<=VionEnvelope.MAX_HEADER)
        synchronized(this){if(!keep())return;val stream=f.startWrite();try{stream.write(data);f.finishWrite(stream)} catch(e:Throwable){f.failWrite(stream);throw e}}
    }
    private fun readRaw(file:AtomicFile):JSONObject {
        require(file.baseFile.length()<=VionEnvelope.MAX_HEADER)
        return JSONObject(file.readFully().toString(Charsets.UTF_8))
    }
    /** Old Android .chart files used one shared path. iOS never falls back between banks.
     * Ordinary legacy charts migrate to Adaptive; legacy package receipts marked imported
     * populate both banks. Once moved, deleting one bank cannot resurrect it on next read. */
    @Synchronized private fun migrate(c:Context,t:Track,d:Difficulty){
        val old=store(c,t.id,d,false)
        if(!old.baseFile.isFile)return
        val raw=readRaw(old)
        val map=StudioMap.read(raw.getJSONObject("map"),t.id,t.durationMs/1000.0,false)
        require(map.mode==d){"Stored chart difficulty differs"}
        val banks=if(map.imported)listOf("Adaptive","Phonon")else listOf("Adaptive")
        for(bank in banks){val target=store(c,t.id,d,false,bank);if(!target.baseFile.isFile)saveRaw(target,raw)}
        old.delete();check(!old.baseFile.exists()){"Could not migrate the saved chart."}
    }
    @Synchronized fun save(c:Context,t:Track,m:StudioMap,lyrics:String,draft:Boolean,slot:String?=null,keep:()->Boolean={true}) {
        require(slot in setOf(null,"Adaptive","Phonon"))
        val duration=t.durationMs/1000.0
        if(!draft){m.issue(duration)?.let{error(it)};migrate(c,t,m.mode)}
        saveRaw(store(c,t.id,m.mode,draft,if(draft)null else slot?:"Adaptive"),JSONObject().put("map",m.json(t.id,duration)).put("lyrics",lyrics),keep)
    }
    fun restore(c:Context,fp:String,map:StudioMap,raw:JSONObject,lyrics:String,slot:String,exact:Boolean) {
        val target=store(c,fp,map.mode,false,slot)
        synchronized(this){if(exact||!target.baseFile.isFile)saveRaw(target,JSONObject().put("map",raw).put("lyrics",lyrics))}
    }
    @Synchronized fun archived(c:Context,t:Track,d:Difficulty,slot:String):JSONObject? {
        migrate(c,t,d)
        val file=store(c,t.id,d,false,slot)
        return if(file.baseFile.isFile)readRaw(file).getJSONObject("map") else null
    }
    @Synchronized fun load(c:Context,t:Track,d:Difficulty,draft:Boolean,slot:String?=null):Pair<StudioMap,String>? {
        if(!draft)migrate(c,t,d)
        val f=store(c,t.id,d,draft,if(draft)null else slot?:"Adaptive")
        if(!f.baseFile.isFile)return null
        val j=readRaw(f)
        val m=StudioMap.read(j.getJSONObject("map"),t.id,t.durationMs/1000.0,false)
        require(m.mode==d){"Stored chart difficulty differs"}
        return m to j.optString("lyrics")
    }
    fun savedForGame(c:Context,t:Track,d:Difficulty,slot:String):List<Tile>? = try {
        val map=load(c,t,d,false,slot)?.first
        if(map==null||map.issue(t.durationMs/1000.0)!=null)null else map.normalized()
    } catch(e:kotlinx.coroutines.CancellationException){throw e} catch(_:Exception){null}
    private fun copy(input:InputStream,output:OutputStream,max:Long,sha:MessageDigest?=null):Long {
        val buf=ByteArray(65536);var count=0L
        while(true){val n=input.read(buf);if(n<0)break;count+=n;require(count<=max){"File is too large"};output.write(buf,0,n);sha?.update(buf,0,n)}
        return count
    }
    private fun readPart(r:RandomAccessFile,file:File,size:Int,sha:MessageDigest?=null){file.outputStream().buffered().use{out->
        val buf=ByteArray(65536);var remaining=size
        while(remaining>0){val n=minOf(remaining,buf.size);r.readFully(buf,0,n);out.write(buf,0,n);sha?.update(buf,0,n);remaining-=n}
    }}
    private fun duration(file:File):Double {
        val r=MediaMetadataRetriever()
        return try{r.setDataSource(file.path);require(r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO)=="yes"){"No audio track"}
            (r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()?:0)/1000.0}finally{r.release()}
    }
    private fun strictObject(bytes:ByteArray):JSONObject {
        var depth=0;var quoted=false;var escaped=false
        for(b in bytes){val ch=b.toInt().toChar()
            if(quoted){if(escaped)escaped=false else if(ch=='\\')escaped=true else if(ch=='"')quoted=false}
            else when(ch){'"'->quoted=true;'[','{'->{depth++;require(depth<=24){"Too many nested values"}};']','}'->depth--}
        }
        require(depth==0 && !quoted){"Invalid manifest"}
        val text=Charsets.UTF_8.newDecoder().decode(java.nio.ByteBuffer.wrap(bytes)).toString()
        android.util.JsonReader(StringReader(text)).use{j->j.isLenient=false;j.beginObject()
            while(j.hasNext()){j.nextName();j.skipValue()};j.endObject();require(j.peek()==android.util.JsonToken.END_DOCUMENT)}
        return JSONObject(text)
    }
    /** A chart-only sidecar contains no audio, art or signature. Authentication concerns the .vion envelope only. */
    fun decodeSidecar(data:ByteArray,fingerprint:String,duration:Double,mode:Difficulty):StudioMap{
        require(hash.matches(fingerprint)){"Import the original audio as a local library track first."}
        require(data.size in 1..8_000_000){"Chart exceeds the sidecar size limit."}
        val map=StudioMap.read(strictObject(data),fingerprint,duration,true)
        require(map.mode==mode){"Chart difficulty does not match."}
        map.issue(duration)?.let{error(it)}
        return map.copy(notes=map.normalized())
    }
    fun encodeSidecar(map:StudioMap,fingerprint:String,duration:Double):ByteArray {
        require(hash.matches(fingerprint)){"Import the original audio as a local library track first."}
        map.issue(duration)?.let{error(it)}
        return map.json(fingerprint,duration).toString().toByteArray().also{require(it.size<=8_000_000){"Chart exceeds the sidecar size limit."}}
    }
    suspend fun readSidecar(c:Context,t:Track,mode:Difficulty,uri:Uri):StudioMap=withContext(Dispatchers.IO){
        val out=ByteArrayOutputStream()
        requireNotNull(c.contentResolver.openInputStream(uri)).use{copy(it,out,8_000_000L)}
        decodeSidecar(out.toByteArray(),t.id,t.durationMs/1000.0,mode)
    }
    suspend fun writeSidecar(c:Context,t:Track,map:StudioMap,uri:Uri)=withContext(Dispatchers.IO){
        val data=encodeSidecar(map,t.id,t.durationMs/1000.0)
        requireNotNull(c.contentResolver.openOutputStream(uri,"wt")).use{it.write(data)}
    }
    /** The lock is also used by save(): no AtomicFile writer and delete can overlap. */
    @Synchronized fun clear(c:Context,t:Track,mode:Difficulty,draft:Boolean,slot:String?=null){
        require(slot in setOf(null,"Adaptive","Phonon"))
        if(!draft)migrate(c,t,mode)
        val file=store(c,t.id,mode,draft,if(draft)null else slot?:"Adaptive")
        file.delete();check(!file.baseFile.exists()){"Could not remove the chart."}
    }
    suspend fun inspect(c:Context,uri:Uri):VionImport=withContext(Dispatchers.IO){
        val folder=File(c.cacheDir,"vion-"+UUID.randomUUID()).apply{check(mkdirs())}
        try{
            val file=File(folder,"input.vion")
            c.contentResolver.openInputStream(uri)!!.use{src->file.outputStream().use{copy(src,it,VionEnvelope.MAX_SIZE)}}
            val verified=VionEnvelope.verify(file)
            RandomAccessFile(file,"r").use{r->
                r.seek(12);val header=ByteArray(verified.manifestLength);r.readFully(header)
                val m=strictObject(header);if(!m.isNull("theme"))m.getJSONObject("theme");if(!m.isNull("lyricsEdited"))m.boolField("lyricsEdited")
                val fp=m.stringField("fingerprint");val dur=m.numberField("duration")
                val audioSize=m.intField("audioBytes");val coverSize=m.intField("coverBytes")
                val ext=m.stringField("audioExtension")
                require(m.intField("version")==verified.version && hash.matches(fp) && dur.isFinite() && dur>0 && dur<=86400 &&
                    audioSize in 1..VionEnvelope.MAX_AUDIO && coverSize in 0..VionEnvelope.MAX_COVER &&
                    verified.end==12L+header.size+audioSize+coverSize && ext.matches(Regex("[a-z0-9]{1,10}")))
                require(m.stringField("title").let{it.isNotBlank() && it.toByteArray().size<=1024} && m.stringField("artist").toByteArray().size<=1024 &&
                    m.stringField("lyrics").toByteArray().size<=1000000)
                if(!m.isNull("bpm"))require(m.numberField("bpm")>0 && m.numberField("bpm")<=1000)
                m.optJSONObject("theme")?.let{theme->
                    UUID.fromString(theme.stringField("id"));require(theme.stringField("name").let{it.isNotBlank() && it.length<=60})
                    val colors=theme.getJSONArray("colors");require(colors.length()==13)
                    for(i in 0 until 13){val group=colors.getJSONArray(i);require(group.length() in (if(i<5)1..1 else if(i==7)2..5 else 2..4))
                        for(j in 0 until group.length()){val v=group.numberAt(j);require(v in 0.0..4294967295.0 && v==v.toLong().toDouble())}}
                }
                val all=m.getJSONArray("charts");require(all.length() in 1..4)
                val maps=(0 until all.length()).map{StudioMap.read(all.getJSONObject(it),fp,dur,true).also{map->map.issue(dur)?.let{error(it)}}}
                require(maps.map{it.mode}.distinct().size==maps.size)
                val audio=File(folder,"track.$ext");val digest=MessageDigest.getInstance("SHA-256");readPart(r,audio,audioSize,digest)
                require(VionEnvelope.hex(digest.digest())==fp && abs(duration(audio)-dur)<.15){"Audio duration or fingerprint differs"}
                val cover=if(coverSize>0)File(folder,"cover").also{f->readPart(r,f,coverSize);val opts=BitmapFactory.Options().apply{inJustDecodeBounds=true}
                    BitmapFactory.decodeFile(f.path,opts);require(opts.outWidth>0 && opts.outHeight>0){"Invalid artwork"}} else null
                VionImport(folder,audio,cover,m,verified.signer,maps)
            }
        } catch(e:Throwable){folder.deleteRecursively();throw e}
    }
    suspend fun install(c:Context,p:VionImport):Track=withContext(Dispatchers.IO){
        val store=LibraryStore.get(c);val fp=p.header.getString("fingerprint")
        require(store.findTrack(fp)==null){"This audio is already in your library"}
        val track=store.importFile(Uri.fromFile(p.audio),p.audio.name)
        try{
            val cover=p.cover?.let{val dst=File(File(c.filesDir,"LibraryMedia"),fp+".vion-cover");it.copyTo(dst,true);Uri.fromFile(dst).toString()}
            val t=track.copy(title=p.header.getString("title"),artist=p.header.getString("artist"),artworkUri=cover?:track.artworkUri)
            store.upsert(listOf(t));val lyrics=p.header.getString("lyrics");store.setLyrics(fp,lyrics)
            p.maps.forEach{map->for(bank in listOf("Adaptive","Phonon"))save(c,t,map,lyrics,false,slot=bank)}
            val receipt=c.getSharedPreferences("vion.receipts",Context.MODE_PRIVATE)
            receipt.edit().putString(fp,p.signer?:"unsigned legacy").putString("$fp.theme",p.header.optJSONObject("theme")?.toString()).apply()
            t
        } catch(e:Throwable){
            for(map in p.maps)for(bank in listOf("Adaptive","Phonon"))runCatching{clear(c,track,map.mode,false,bank)}
            store.deleteTrack(track.id);throw e
        }
    }
    @Synchronized private fun key():KeyStore.PrivateKeyEntry {
        val alias="MagicTiles.Vion.Signing.v2"
        val ks=KeyStore.getInstance("AndroidKeyStore").apply{load(null)}
        if(!ks.containsAlias(alias)){
            val gen=KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC,"AndroidKeyStore")
            gen.initialize(KeyGenParameterSpec.Builder(alias,KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_VERIFY)
                .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1")).setDigests(KeyProperties.DIGEST_SHA256).build())
            gen.generateKeyPair()
        }
        return ks.getEntry(alias,null) as KeyStore.PrivateKeyEntry
    }
    suspend fun export(c:Context,t:Track,maps:List<StudioMap>,lyrics:String,uri:Uri)=withContext(Dispatchers.IO){
        LibraryStore.get(c).requireShareableAudio(t.id)
        require(maps.size in 1..4 && maps.distinctBy{it.mode}.size==maps.size)
        val inputUri=Uri.parse(t.uri);require(inputUri.scheme in setOf("file","content")){"Download this track first"}
        val dir=File(c.cacheDir,"vion-"+UUID.randomUUID()).apply{check(mkdirs())}
        try{
            val audio=File(dir,"audio");val digest=MessageDigest.getInstance("SHA-256")
            c.contentResolver.openInputStream(inputUri)!!.use{src->audio.outputStream().use{copy(src,it,VionEnvelope.MAX_AUDIO.toLong(),digest)}}
            val dur=duration(audio);require(dur>0 && dur<=86400);val fp=VionEnvelope.hex(digest.digest())
            val ext=inputUri.lastPathSegment?.substringAfterLast('.', "")?.lowercase()?.takeIf{it.matches(Regex("[a-z0-9]{1,10}"))}
                ?: android.webkit.MimeTypeMap.getSingleton().getExtensionFromMimeType(c.contentResolver.getType(inputUri))?:"m4a"
            val cover=t.artworkUri?.let{Uri.parse(it)}?.takeIf{it.scheme in setOf("file","content")}?.let{art->File(dir,"cover").also{dst->
                c.contentResolver.openInputStream(art)?.use{src->dst.outputStream().use{copy(src,it,VionEnvelope.MAX_COVER.toLong())}}}}
            require(t.title.isNotBlank() && t.title.toByteArray().size<=1024 && t.artist.toByteArray().size<=1024 && lyrics.toByteArray().size<=1000000)
            val header=JSONObject().put("version",2).put("title",t.title).put("artist",t.artist).put("fingerprint",fp)
                .put("duration",dur).put("audioExtension",ext).put("audioBytes",audio.length()).put("coverBytes",cover?.length()?:0).put("lyrics",lyrics)
                .put("lyricsEdited",true).put("charts",JSONArray().apply{maps.forEach{m->m.issue(dur)?.let{error(it)};put(m.json(fp,dur))}})
            c.getSharedPreferences("vion.receipts",0).getString(t.id+".theme",null)?.let{header.put("theme",JSONObject(it))}
            val bytes=header.toString().toByteArray();require(bytes.size<=VionEnvelope.MAX_HEADER)
            val out=File(dir,"signed.vion");DataOutputStream(out.outputStream().buffered()).use{s->
                s.writeBytes("VION0002");s.writeInt(bytes.size);s.write(bytes);audio.inputStream().use{it.copyTo(s)};cover?.takeIf{it.exists()}?.inputStream()?.use{it.copyTo(s)}
            }
            val k=key();VionEnvelope.seal(out,k.privateKey,k.certificate.publicKey as ECPublicKey)
            VionEnvelope.verify(out)
            requireNotNull(c.contentResolver.openOutputStream(uri,"wt")).use{s->out.inputStream().use{it.copyTo(s)}}
            Unit
        }finally{dir.deleteRecursively()}
    }
}
