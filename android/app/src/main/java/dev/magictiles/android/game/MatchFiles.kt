package dev.magictiles.android.game

import android.content.Context
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.util.Base64
import dev.magictiles.android.model.Track
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.security.MessageDigest
import java.util.UUID
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.*

internal enum class MatchMode(val label:String) {
    SCORE("Score Battle"),ACCURACY("Accuracy Battle"),SURVIVAL("Survival"),ENSEMBLE("Ensemble")
}
internal data class MatchPart(val sha:String,val size:Int){
    fun json()=JSONObject().put("sha",sha).put("size",size)
}
internal data class MatchRole(val player:String,val stems:List<String>,val count:Int,val part:String?=null){
    fun json()=json("player" to player,"stems" to JSONArray(stems),"count" to count,"part" to part)
}
internal data class MatchOffer(val id:String,val title:String,val artist:String,val ext:String,val duration:Double,
                               val count:Int,val difficulty:Difficulty,val mode:MatchMode,val parts:Map<Int,MatchPart>,
                               val format:Int=1,val engine:String="Adaptive",val roles:List<MatchRole> = emptyList()){
    fun countFor(player:String)=roles.firstOrNull{it.player==player}?.count?:count
    fun json()=JSONObject().put("id",id).put("title",title).put("artist",artist).put("ext",ext)
        .put("duration",duration).put("count",count).put("difficulty",difficulty.title)
        .put("engine",engine).put("mode",mode.label).put("format",format)
        .put("audio",parts.getValue(2).json()).put("map",parts.getValue(0).json()).also{j->
            parts[1]?.let{j.put("cover",it.json())}
            if(roles.isNotEmpty())j.put("roles",JSONArray(roles.map{it.json()}))
        }
    companion object {
        val extensions=setOf("mp3","wav","m4a","aac","aiff","caf","flac","mp4")
        private val hex=Regex("[0-9a-f]{64}")
        fun decode(j:JSONObject):MatchOffer {
            val id=j.getString("id")
            require(UUID.fromString(id).toString().equals(id,true))
            val format=j.getInt("format");val engine=j.getString("engine")
            require((format==1 && engine in setOf("Adaptive","Classic")) || (format in 2..4 && engine=="Phonon"))
            val mode=MatchMode.entries.first{it.label==j.getString("mode")}
            val ext=j.getString("ext");require(ext in extensions)
            val duration=j.getDouble("duration");require(duration in 1.0..1800.0)
            val count=j.getInt("count");require(count in 1..20000)
            val parts=buildMap {
                listOf(Triple(0,"map",4*1024*1024),Triple(1,"cover",2*1024*1024),Triple(2,"audio",80*1024*1024)).forEach{(kind,name,max)->
                    val p=j.optJSONObject(name)
                    if(kind==1&&p==null)return@forEach
                    require(p!=null);val size=p.getInt("size");val sha=p.getString("sha")
                    require(size in 1..max && hex.matches(sha));put(kind,MatchPart(sha,size))
                }
            }
            val roles=if(mode==MatchMode.ENSEMBLE){
                require(format in 3..4)
                val a=j.getJSONArray("roles");require(a.length() in 2..4)
                val list=(0 until a.length()).map{i->
                    val r=a.getJSONObject(i);val player=r.getString("player");require(UUID.fromString(player).toString().equals(player,true))
                    val stems=r.getJSONArray("stems");require(stems.length() in 1..4)
                    val tags=(0 until stems.length()).map{stems.getString(it)}
                    require(tags.distinct()==tags && tags.all{it in setOf("vocals","drums","bass","other")})
                    val n=r.getInt("count");require(n in 1..20000)
                    MatchRole(player,tags,n,r.optString("part").takeUnless{it.isBlank()||r.isNull("part")})
                }
                require(list.map{it.player}.distinct().size==list.size && list.maxOf{it.count}==count)
                val owners=list.flatMap{r->r.stems.map{it to r}}.groupBy({it.first},{it.second})
                for(group in owners.values){
                    if(group.size==1)require(group[0].part==null)
                    else require(format==4 && group.all{it.stems.size==1} && group.map{it.part}.toSet()==(1..group.size).map{"$it/${group.size}"}.toSet())
                }
                list
            } else {
                require(format<=2 && j.isNull("roles"));emptyList()
            }
            return MatchOffer(id,j.getString("title").take(160),j.getString("artist").take(160),ext,duration,count,
                Difficulty.entries.first{it.title==j.getString("difficulty")},mode,parts,format,engine,roles)
        }
    }
}
internal data class MatchMaterial(val offer:MatchOffer,val track:Track,val notes:List<Tile>,val lyrics:String="")
internal data class AssignedChart(val role:MatchRole,val notes:List<Tile>)
internal data class MatchWindow(val kind:Int,val first:Int,val count:Int){
    fun json()=JSONObject().put("kind",kind).put("first",first).put("count",count)
}

internal class MatchFiles private constructor(val offer:MatchOffer,private val dir:File) {
    companion object {
        private const val CHUNK=16384
        private fun digest(bytes:ByteArray)=MessageDigest.getInstance("SHA-256").digest(bytes)
        private fun hex(bytes:ByteArray)=bytes.joinToString(""){ it.toUByte().toString(16).padStart(2,'0') }
        private fun part(file:File,max:Int):MatchPart {
            val expected=file.length()
            require(expected in 1..max.toLong()){"Invalid match file size"}
            val digest=MessageDigest.getInstance("SHA-256");var count=0L
            file.inputStream().use{stream->
                val b=ByteArray(256*1024)
                while(true){val n=stream.read(b);if(n<0)break;count+=n;require(count<=expected);digest.update(b,0,n)}
            }
            require(count==expected)
            return MatchPart(hex(digest.digest()),count.toInt())
        }
        private fun stage(context:Context,uri:Uri,to:File,max:Int) {
            require(uri.scheme in setOf("file","content")){"Download the song to this device before sharing it."}
            val stream=context.contentResolver.openInputStream(uri)?:error("Could not read the file")
            stream.use{input->to.outputStream().use{out->
                val b=ByteArray(64*1024);var count=0
                while(true){val n=input.read(b);if(n<0)break;count+=n;require(count<=max){"The shared file is too large"};out.write(b,0,n)}
                require(count>0)
            }}
        }
        fun host(context:Context,track:Track,d:Difficulty,mode:MatchMode,analysis:TrackAnalysis,notes:List<Tile>,lyrics:String="",engine:String="Adaptive",assigned:List<AssignedChart> = emptyList(),revision:Int=2):MatchFiles{
            val ext=Uri.parse(track.uri).lastPathSegment?.substringAfterLast('.', "")?.lowercase()?.takeIf{it in MatchOffer.extensions}
                ?: error("Choose a local MP3, WAV, M4A, AAC, AIFF, CAF, FLAC or MP4")
            val id=UUID.randomUUID().toString()
            val folder=kotlin.io.path.createTempDirectory(context.cacheDir.toPath(),"match-").toFile()
            try {
                val audio=File(folder,"song.$ext")
                stage(context,Uri.parse(track.uri),audio,80*1024*1024)
                val chart=File(folder,"map.json")
                val format=if(assigned.isNotEmpty())4 else if(engine=="Phonon")2 else 1
                fun render(tiles:List<Tile>)=JSONArray(tiles.map{t->JSONObject().put("id",t.id).put("time",t.time).put("lane",t.lane).put("hold",t.hold)
                    .put("chord",t.chord).put("slide",0).put("scrollSpeed",t.speed).put("bends",JSONArray(t.bends)).put("height",.225)})
                val rows=render(assigned.firstOrNull()?.notes?:notes)
                chart.writeText(JSONObject().put("version",format).put("lyrics",lyrics.take(128*1024)).put("notes",rows).also{j->
                    analysis.bpm?.let{j.put("bpm",it)}
                    if(format>1)j.put("generator",1).put("phononRevision",if(format==4)3 else revision)
                    if(format==4)j.put("roleCharts",JSONArray(assigned.map{c->json("player" to c.role.player,"notes" to render(c.notes))}))
                }.toString())
                val parts=mutableMapOf(0 to part(chart,4*1024*1024),2 to part(audio,80*1024*1024))
                val count=assigned.maxOfOrNull{it.notes.size}?:notes.size
                val offer=MatchOffer.decode(MatchOffer(id,track.title.take(160),track.artist.take(160),ext,analysis.duration,count,d,mode,parts,
                    format,engine,assigned.map{it.role}).json())
                return MatchFiles(offer,folder).also{it.loaded+=parts.keys}
            } catch(e:Exception){folder.deleteRecursively();throw e}
        }
        fun guest(context:Context,offer:MatchOffer) =
            MatchFiles(offer,kotlin.io.path.createTempDirectory(context.cacheDir.toPath(),"match-").toFile())
    }
    private val saved=IntArray(3)
    private val loaded=HashSet<Int>()
    private var retries=0
    private fun file(kind:Int) = File(dir,when(kind){0->"map.json";1->"cover.jpg";else->"song.${offer.ext}"})
    fun close(){dir.deleteRecursively()}
    fun next():MatchWindow? {
        for(kind in 0..2) if(kind !in loaded) {
            val p=offer.parts[kind]?:continue
            val count=(p.size+CHUNK-1)/CHUNK
            return MatchWindow(kind,saved[kind],min(8,count-saved[kind]))
        }
        return null
    }
    fun fraction():Double = offer.parts.entries.sumOf{(k,p)->if(k in loaded)p.size else min(p.size,saved[k]*CHUNK)}.toDouble() /
            offer.parts.values.sumOf{it.size}
    fun packets(w:MatchWindow):List<String> {
        val p=offer.parts[w.kind]?:return emptyList()
        val total=(p.size+CHUNK-1)/CHUNK
        if(w.kind !in loaded || w.first !in 0 until total || w.count !in 1..8) return emptyList()
        return RandomAccessFile(file(w.kind),"r").use{r->
            (w.first until min(total,w.first+w.count)).map{i->
                val data=ByteArray(min(CHUNK,p.size-i*CHUNK));r.seek(i.toLong()*CHUNK);r.readFully(data)
                Base64.encodeToString(ByteBuffer.allocate(40+data.size).putInt(w.kind shl 24).putInt(i).put(digest(data)).put(data).array(),Base64.NO_WRAP)
            }
        }
    }
    fun accept(encoded:String,window:MatchWindow):Boolean {
        if(encoded.length !in 56..21900 || next()?.kind!=window.kind) return false
        val packet=runCatching{Base64.decode(encoded,Base64.NO_WRAP)}.getOrNull()?:return false
        if(packet.size !in 41..(CHUNK+40)) return false
        val buf=ByteBuffer.wrap(packet)
        val field=buf.int;val kind=field ushr 24;val i=buf.int
        if(field and 0xffffff !=0 || kind!=window.kind || i!=saved[kind] || i>=window.first+window.count) return false
        val p=offer.parts.getValue(kind);val block=packet.copyOfRange(40,packet.size);val expected=min(CHUNK,p.size-i*CHUNK)
        if(block.size!=expected || !MessageDigest.isEqual(digest(block),packet.copyOfRange(8,40))) {
            require(++retries<=4){"Corrupted transfer"};return true
        }
        RandomAccessFile(file(kind),"rw").use{r->if(i==0)r.setLength(0);r.seek(i.toLong()*CHUNK);r.write(block)}
        saved[kind]++
        if(i*CHUNK+expected==p.size) {
            if(part(file(kind),p.size)!=p){saved[kind]=0;require(++retries<=4){"Corrupted shared file"}}
            else loaded+=kind
            return true
        }
        return i+1>=window.first+window.count
    }
    fun metadata():String=json("chart" to Base64.encodeToString(file(0).readBytes(),Base64.NO_WRAP),
        "cover" to file(1).takeIf{1 in offer.parts}?.let{Base64.encodeToString(it.readBytes(),Base64.NO_WRAP)}).toString()
    fun importAudio(context:Context,uri:Uri) {
        val expected=offer.parts.getValue(2)
        val candidate=File(dir,"incoming-audio")
        try{
            stage(context,uri,candidate,expected.size)
            require(part(candidate,expected.size)==expected){"The selected file is not the host's exact audio."}
            require(candidate.renameTo(file(2)));loaded+=2
        }finally{candidate.delete()}
    }
    fun importMetadata(context:Context,uri:Uri) {
        val local=File(dir,"incoming-meta")
        try{
            stage(context,uri,local,9*1024*1024)
            val dat=JSONObject(local.readText())
            val verified=listOf(0 to "chart",1 to "cover").mapNotNull{(kind,name)->
                val p=offer.parts[kind]?:return@mapNotNull null
                val encoded=dat.getString(name);require(encoded.length<=((p.size+2)/3)*4+2)
                val bytes=Base64.decode(encoded,Base64.DEFAULT)
                require(MatchPart(hex(digest(bytes)),bytes.size)==p){"Match metadata checksum did not match."}
                kind to bytes
            }
            verified.forEach{(kind,bytes)->file(kind).writeBytes(bytes);loaded+=kind}
        }finally{local.delete()}
    }
    fun material(context:Context,player:String=""):MatchMaterial {
        require(next()==null)
        offer.parts.forEach{(k,p)->require(part(file(k),p.size)==p){"Could not verify match files"}}
        val audio=file(2)
        val retriever=MediaMetadataRetriever()
        val duration=try { val r=retriever
            r.setDataSource(context,Uri.fromFile(audio))
            (r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()?:0L)/1000.0
        } finally { retriever.release() }
        require(abs(duration-offer.duration)<.075){"Shared audio duration does not match the chart"}
        if(1 in offer.parts) {
            val bounds=BitmapFactory.Options().also{it.inJustDecodeBounds=true}
            BitmapFactory.decodeFile(file(1).path,bounds)
            require(bounds.outWidth in 1..4096 && bounds.outHeight in 1..4096)
        }
        val j=JSONObject(file(0).readText())
        require(j.getInt("version")==offer.format && (offer.format==1||j.optInt("generator")==1) &&
            (offer.format<=2||j.optInt("phononRevision")==3) && j.getString("lyrics").toByteArray().size<=512*1024)
        fun decodeNotes(a:JSONArray,count:Int):List<Tile> {
        require(a.length()==count)
        val notes=(0 until a.length()).map{i->
            val o=a.getJSONObject(i);val lane=o.getInt("lane");val time=o.getDouble("time");val hold=o.getDouble("hold")
            val bends=o.getJSONArray("bends");val slide=o.getInt("slide")
            require(o.getInt("id")==i && lane in 0..3 && time in 0.0..offer.duration && hold in 0.0..120.0 &&
                time+hold<=offer.duration+.001 && abs(o.getDouble("scrollSpeed")-offer.difficulty.speed)<1e-8 &&
                abs(o.getDouble("height")-.225)<1e-8 && bends.length()<=32 && slide in -3..3)
            val path=(0 until bends.length()).map{bends.getDouble(it)}.ifEmpty{if(slide==0)emptyList()else listOf(0.0,slide.toDouble())}
            require(path.all{lane+it in 0.0..3.0} && (path.isEmpty() || (path.size>=2 && path.first()==0.0 && hold>0)))
            Tile(i,time,lane,hold,offer.difficulty.speed,path,o.getBoolean("chord"))
        }
        require(notes.zipWithNext().all{(a,b)->b.time>=a.time})
        val rows=notes.groupBy{it.time}.values.toList()
        require(rows.all{r->if(r.size==1)!r[0].chord else r.size==2 && r.all{it.chord} && abs(r[0].lane-r[1].lane)==2 &&
            r[0].hold==r[1].hold && r[0].bends==r[1].bends})
        require(rows.zipWithNext().all{(a,b)->b.first().time-a.first().time>a.maxOf{it.hold}+.225/offer.difficulty.speed &&
            a.none{old->b.any{it.lane==old.lane}} && (a.size!=2||b.size!=2||(a.first().hold>0&&b.first().hold>0))})
        return notes
        }
        val notes=if(offer.format>=3){
            val unpacked=j.getJSONArray("roleCharts")
            require(unpacked.length()==offer.roles.size)
            val maps=(0 until unpacked.length()).map{i->
                val c=unpacked.getJSONObject(i);val id=c.getString("player");val role=offer.roles.first{it.player==id}
                id to decodeNotes(c.getJSONArray("notes"),role.count)
            }.toMap()
            require(maps.size==offer.roles.size)
            decodeNotes(j.getJSONArray("notes"),unpacked.getJSONObject(0).getJSONArray("notes").length())
            maps[player]?:error("The host did not assign a chart to this player.")
        } else {
            require(j.isNull("roleCharts"));decodeNotes(j.getJSONArray("notes"),offer.count)
        }
        return MatchMaterial(offer,Track("room:${offer.id}",offer.title,offer.artist,uri=Uri.fromFile(audio).toString(),durationMs=(duration*1000).roundToLong(),
            artworkUri=file(1).takeIf{1 in offer.parts}?.let{Uri.fromFile(it).toString()}),notes,j.getString("lyrics"))
    }
}
