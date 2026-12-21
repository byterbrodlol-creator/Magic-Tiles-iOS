package dev.magictiles.android.sources

import android.content.Context
import android.net.Uri
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.model.Track
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import org.json.JSONArray
import org.json.JSONObject
import java.io.*
import java.security.MessageDigest
import java.util.UUID

/** iOS Spectrum v2 framing. Only validated audio / thumbnails are materialized at locally derived paths. */
internal object SpectrumBackup {
    const val maxHeader=96*1024*1024
    const val maxImage=12L shl 20
    const val maxAudio=8L shl 30
    const val maxTotal=256L shl 30
    val magic="SPECTRUM".toByteArray(Charsets.US_ASCII)
    private val hash=Regex("[0-9a-f]{64}")
    private fun ByteArray.hex()=joinToString(""){"%02x".format(it)}
    private fun uuid(s:String)=UUID.nameUUIDFromBytes(s.toByteArray()).toString().uppercase()
    private fun now()=System.currentTimeMillis()/1000.0-978307200.0
    private fun songs(c:Context)=File(c.filesDir,"LibraryMedia")
    fun versions(c:Context):List<File> = File(c.noBackupFilesDir,"spectrum-versions").listFiles()?.filter{it.isFile&&it.name.endsWith(".spectrum")}?.sortedByDescending{it.lastModified()}.orEmpty()
    private suspend fun copy(source:InputStream,n:Long,out:OutputStream?=null):String{
        val digest=MessageDigest.getInstance("SHA-256");val buf=ByteArray(65536);var left=n
        while(left>0){currentCoroutineContext().ensureActive();val r=source.read(buf,0,minOf(left,buf.size.toLong()).toInt());require(r>0){"Incomplete backup resource"};digest.update(buf,0,r);out?.write(buf,0,r);left-=r}
        return digest.digest().hex()
    }
    suspend fun export(c:Context,target:File,includeAudio:Boolean):Int=withContext(Dispatchers.IO){
        val lib=LibraryStore.get(c);val all=lib.observeTracks().first();val fav=lib.observeFavorites().first()
        val playlist=lib.observePlaylists().first();val rows=JSONArray();val resources=JSONArray();val files=ArrayList<File>()
        val scoped=all.filter{hash.matches(it.id)}
        val uuids=HashMap<String,String>();val prefs=c.getSharedPreferences("spectrum-ids",Context.MODE_PRIVATE);val ids=prefs.edit();val added=lib.observeAdded().first()
        val media=songs(c).canonicalFile
        for(t in scoped){
            ensureActive();val u=prefs.getString("song/"+t.id,null)?:uuid(t.id);ids.putString("song/"+t.id,u);uuids[t.id]=u
            val audio=Uri.parse(t.uri).takeIf{it.scheme=="file"}?.path?.let{File(it).canonicalFile}?.takeIf{it.parentFile==media && it.isFile}
            val art=t.artworkUri?.let(Uri::parse)?.takeIf{it.scheme=="file"}?.path?.let{File(it).canonicalFile}?.takeIf{it.parentFile==media && it.isFile && it.length() in 1..maxImage}
            val name=u+"."+(audio?.extension?.lowercase()?.takeIf{it in audioExtensions}?:"m4a")
            rows.put(JSONObject().apply{
                put("id",u);put("title",t.title);put("filename",name);put("fingerprint",t.id);put("duration",t.durationMs/1000.0);put("best",0);put("completions",0)
                put("favorite",t.id in fav);put("userTitle",t.title);put("userArtist",t.artist)
                put("addedAt",(added[t.id]?:System.currentTimeMillis())/1000.0-978307200.0)
                put("metadata",JSONObject().put("artwork",art!=null).put("title",t.title).put("artist",t.artist).put("album",t.album))
                lib.lyrics(t.id)?.let{put("userLyrics",it)};put("androidGenre",t.genre);put("androidYear",t.year)
            })
            if(art!=null){
                val digest=art.inputStream().use{copy(it,art.length())};resources.put(JSONObject().put("track",u).put("kind","cover").put("size",art.length()).put("hash",digest));files.add(art)
            }
            if(includeAudio&&audio!=null){require(audio.length() in 1..maxAudio);resources.put(JSONObject().put("track",u).put("kind","audio").put("size",audio.length()).put("hash",t.id));files.add(audio)}
        }
        val state=JSONObject().put("tracks",rows).put("playlists",JSONArray().apply{
            for(p in playlist){val u=prefs.getString("list/"+p.id,null)?:uuid("list/"+(p.sourceKey?:p.id.toString()));ids.putString("list/"+p.id,u);put(JSONObject().put("id",u).put("name",p.name).put("fingerprints",JSONArray(p.trackIds.filter{it in uuids})).apply{p.sourceKey?.let{put("telegramCollectionKey",it)}})}
        })
        val header=JSONObject().put("version",2).put("created",now()).put("state",state).put("resources",resources).toString().toByteArray()
        val bytes=files.sumOf{it.length()}
        require(header.size in 1..maxHeader && bytes+header.size+48<=maxTotal){"Backup is too large"}
        DataOutputStream(target.outputStream().buffered()).use {out->
            out.write(magic);out.writeLong(header.size.toLong());out.write(MessageDigest.getInstance("SHA-256").digest(header));out.write(header)
            files.forEachIndexed{i,file->val r=resources.getJSONObject(i);file.inputStream().use{require(copy(it,r.getLong("size"),out)==r.getString("hash")){"A source file changed during backup"}}}
        };ids.apply();scoped.size
    }
    suspend fun save(c:Context,withAudio:Boolean,prefix:String="Manual"):File=withContext(Dispatchers.IO){
        val dir=File(c.noBackupFilesDir,"spectrum-versions").apply{mkdirs()}
        val tmp=File.createTempFile("staging-",".part",dir)
        try{export(c,tmp,withAudio);val date=java.time.Instant.now().toString().replace(':','-')
            val dst=File(dir,"$prefix-$date.spectrum");require(tmp.renameTo(dst));if(prefix=="Auto")versions(c).filter{it.name.startsWith("Auto-")}.drop(10).forEach{it.delete()};dst
        }finally{tmp.delete()}
    }
    private data class Staged(val state:JSONObject,val resources:Map<Pair<String,String>,File>,val dir:File)
    private suspend fun stage(c:Context,input:InputStream):Staged=withContext(Dispatchers.IO){
        val stream=DataInputStream(input.buffered());val tmp=File(c.cacheDir,"restore-"+UUID.randomUUID()).apply{mkdirs()}
        try{
            require(ByteArray(8).also{stream.readFully(it)}.contentEquals(magic)){"Not a Spectrum backup"}
            val size=stream.readLong();require(size in 1..maxHeader.toLong()){"Invalid backup header"}
            val checksum=ByteArray(32).also{stream.readFully(it)};val header=ByteArray(size.toInt()).also{stream.readFully(it)}
            require(MessageDigest.isEqual(checksum,MessageDigest.getInstance("SHA-256").digest(header))){"Backup header checksum mismatch"}
            val manifest=JSONObject(String(header,Charsets.UTF_8));require(manifest.getInt("version") in 1..2){"Unsupported backup version"}
            val state=manifest.getJSONObject("state");val tracks=state.getJSONArray("tracks");val lists=state.getJSONArray("playlists");val ids=HashMap<String,JSONObject>();val fingerprints=HashSet<String>()
            require(tracks.length()<=100000 && lists.length()<=100000)
            for(i in 0 until tracks.length()){
                val t=tracks.getJSONObject(i);val id=UUID.fromString(t.getString("id")).toString();require(!ids.containsKey(id));ids[id]=t
                require(hash.matches(t.getString("fingerprint")));fingerprints.add(t.getString("fingerprint"));require(t.getDouble("duration") in 0.0..1.0e9)
                require(t.getString("title").length<=65535 && t.optString("userLyrics").length<=1_000_000)
            }
            val listIds=HashSet<String>()
            for(i in 0 until lists.length()){val p=lists.getJSONObject(i);require(listIds.add(UUID.fromString(p.getString("id")).toString()));require(p.getString("name").isNotBlank());val tracksRef=p.getJSONArray("fingerprints");for(j in 0 until tracksRef.length())require(hash.matches(tracksRef.getString(j)))}
            val rows=manifest.getJSONArray("resources");val staged=LinkedHashMap<Pair<String,String>,File>();var total=48+size
            for(i in 0 until rows.length()){
                val r=rows.getJSONObject(i);val id=UUID.fromString(r.getString("track")).toString();val track=ids[id]?:error("Orphaned backup resource")
                val kind=r.getString("kind");val n=r.getLong("size");val want=r.getString("hash")
                require(kind in setOf("audio","cover","custom") && n in 1..(if(kind=="audio")maxAudio else maxImage)&&hash.matches(want) && !staged.containsKey(id to kind))
                if(kind=="audio")require(track.getString("fingerprint")==want&&track.isNull("cloud")&&manifest.isNull("syncDevice"))
                total+=n;require(total<=maxTotal && n+64L*1024*1024<tmp.usableSpace){"Not enough free storage"}
                val file=File(tmp,"$i-$kind");file.outputStream().buffered().use{out->require(copy(stream,n,out)==want){"Backup resource checksum mismatch"}}
                if(kind!="audio"){val o=android.graphics.BitmapFactory.Options().apply{inJustDecodeBounds=true};android.graphics.BitmapFactory.decodeFile(file.path,o)
                    require(o.outWidth in 1..8192 && o.outHeight in 1..8192 && o.outWidth.toLong()*o.outHeight<=32_000_000){"Invalid cover image"}}
                staged[id to kind]=file
            };require(stream.read()==-1){"Unexpected trailing backup data"}
            Staged(state,staged,tmp)
        }catch(e:Throwable){tmp.deleteRecursively();throw e}
    }
    /** Merge-only, preserves unrelated songs and lists. No paths or provider credentials from the archive are trusted. */
    suspend fun restore(c:Context,input:InputStream,importAudio:Boolean=true,exact:Boolean=false):Int=withContext(Dispatchers.IO){
        val staged=stage(c,input)
        try{
            val lib=LibraryStore.get(c);val rows=staged.state.getJSONArray("tracks");val known=lib.observeFavorites().first().toMutableSet()
            for(i in 0 until rows.length()){
                ensureActive();val t=rows.getJSONObject(i);if(!t.isNull("cloud"))continue
                val id=UUID.fromString(t.getString("id")).toString();val fp=t.getString("fingerprint");val meta=t.optJSONObject("metadata");c.getSharedPreferences("spectrum-ids",Context.MODE_PRIVATE).edit().putString("song/"+fp,id.uppercase()).apply();val file=staged.resources[id to "audio"]
                val ext=t.getString("filename").substringAfterLast('.').lowercase().takeIf{it in audioExtensions}?:"m4a"
                val existing=if(importAudio && file!=null)lib.importFile(Uri.fromFile(file),"$fp.$ext") else lib.findTrack(fp)
                val title=t.optString("userTitle").ifBlank{meta?.optString("title").orEmpty().ifBlank{t.getString("title")}}
                val artist=t.optString("userArtist").ifBlank{meta?.optString("artist").orEmpty()};val album=meta?.optString("album").orEmpty()
                val track=(existing?:Track(fp,title,artist,album,Uri.fromFile(File(songs(c),"$fp.$ext")).toString())).copy(title=title,artist=artist,album=album,durationMs=(t.getDouble("duration")*1000).toLong(),
                    genre=t.optString("androidGenre"),year=t.optInt("androidYear"))
                lib.upsert(listOf(track));val lyrics=t.optString("downloadedTimedLyrics").ifBlank{t.optString("userLyrics").ifBlank{meta?.optString("lyrics").orEmpty().ifBlank{t.optString("downloadedPlainLyrics")}}}
                if(lyrics.isNotBlank() || exact)lib.setLyrics(fp,lyrics.ifEmpty{null})
                if(exact)lib.setFavorite(fp,t.optBoolean("favorite")) else if(t.optBoolean("favorite")&&known.add(fp))lib.toggleFavorite(fp)
                (staged.resources[id to "custom"]?:staged.resources[id to "cover"])?.let{lib.setCover(fp,Uri.fromFile(it))}
            }
            val lists=staged.state.getJSONArray("playlists")
            for(i in 0 until lists.length()){val list=lists.getJSONObject(i);val names=list.getJSONArray("fingerprints");val source=list.optString("telegramCollectionKey")
                .takeIf{it.startsWith("telegram:")||it.startsWith("spotify:")}?:("spectrum:"+list.getString("id"))
                val saved=if(exact)lib.replaceCollection(source,list.getString("name"),(0 until names.length()).map(names::getString))
                    else lib.upsertCollection(source,list.getString("name"),(0 until names.length()).map(names::getString))
                c.getSharedPreferences("spectrum-ids",Context.MODE_PRIVATE).edit().putString("list/"+saved,list.getString("id").uppercase()).apply()}
            rows.length()
        }finally{staged.dir.deleteRecursively()}
    }
}
