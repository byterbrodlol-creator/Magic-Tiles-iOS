package dev.magictiles.android.library

import dev.magictiles.android.wave.WaveRank
import kotlin.math.abs

internal data class AlbumCandidate(val id:Long,val title:String,val artist:String,val count:Int?,val date:String?)
internal data class AlbumRecording(val id:Long,val title:String,val artist:String,val seconds:Int)
internal data class ArtistAlbumReference(val id:Long,val title:String,val artist:String,val tracks:List<AlbumRecording>){
    val link get()="https://www.deezer.com/album/$id"
    val collectionKey get()="album:deezer:$id"
    val valid get()=id>0&&AlbumProtocol.validLabel(title)&&AlbumProtocol.validLabel(artist)&&tracks.size in 1..50&&
        tracks.map{it.id}.toSet().size==tracks.size&&tracks.all{it.id>0&&AlbumProtocol.validLabel(it.title)&&
            AlbumProtocol.validLabel(it.artist)&&it.seconds in 1..3600}
}
internal data class AlbumReplyParent(val chat:Long,val message:Long,val external:Boolean=false)
internal data class AlbumReply(
    val chat:Long,val sender:Long,val message:Long,val outgoing:Boolean=false,val unsafe:Boolean=false,
    val parent:AlbumReplyParent?=null,val text:String="",val buttons:List<AlbumCallback> = emptyList(),
    val audio:AlbumAudio?=null
)
internal data class AlbumCallback(val label:String,val payload:ByteArray)
internal data class AlbumAudio(
    val file:Int,val stableId:String,val title:String,val artist:String,val seconds:Int,val saveable:Boolean
)
internal data class AlbumMatch(val index:Int,val message:Long,val audio:AlbumAudio)

internal object AlbumProtocol {
    private val guest=Regex("""(?i)\s*[(\[](?:feat\.?|featuring|ft\.?)\s+[^)\]]+[)\]]\s*$""")
    private val free=Regex("""(?i)^\s*[⬇↓📥]?\s*get\s+all\s*[⬇↓📥]?\s*$""")
    private val tracksButton=Regex("""(?i)^\s*(?:tracks|track ?list|list(?: of)? tracks|show tracks|show track ?list)\s*$""")
    private val timeLine=Regex("""^\s*(\d{1,2}:\d{2}(?::\d{2})?)\s*\|\s*(.{1,480})\s*$""")
    private fun norm(s:String)=WaveRank.norm(s)
    fun validLabel(s:String)=s.isNotBlank()&&s.length<=250&&!s.contains("://")&&s.none{it.isISOControl()}&&norm(s).isNotBlank()
    fun exact(a:String,b:String)=validLabel(a)&&validLabel(b)&&norm(a)==norm(b)

    fun chooseRelease(rows:List<AlbumCandidate>,title:String,artist:String,count:Int,date:String):AlbumCandidate? {
        if(count !in 1..50)return null
        val matching=rows.filter{it.id>0&&exact(it.title,title)&&exact(it.artist,artist)&&(it.count==null||it.count==count)}
            .groupBy{it.id}
        if(matching.values.any{values->values.distinct().size!=1})return null
        val candidates=matching.values.map{it.first()}
        return candidates.singleOrNull() ?: date.takeIf{it.matches(Regex("""\d{4}-\d{2}-\d{2}"""))}?.let{wanted->
            candidates.singleOrNull{it.date?.take(10)==wanted}
        }
    }

    /** Do not conflate cover versions or remix/explicit/live editions. One listing may omit a credited guest. */
    fun matches(title:String,artist:String,seconds:Int,expected:AlbumRecording):Boolean{
        if(!exact(artist,expected.artist)||!validLabel(title)||seconds !in 1..3600||abs(seconds-expected.seconds)>12)return false
        if(exact(title,expected.title))return true
        val plain=norm(title.replace(guest,""))
        val other=norm(expected.title.replace(guest,""))
        return plain.isNotBlank()&&plain==other&&(plain==norm(title)||other==norm(expected.title))
    }
    fun fresh(reply:AlbumReply,chat:Long,bot:Long,after:Long,parents:Set<Long>):Boolean =
        reply.chat==chat&&reply.sender==bot&&reply.message>after&&!reply.outgoing&&!reply.unsafe&&
            (reply.parent?.let{!it.external&&(it.chat==chat||it.chat==0L)&&it.message in parents} ?: true)

    private fun field(body:String,key:String):String?=Regex("(?im)^.{0,8}(?:$key)\\s*[:：]\\s*([^\\r\\n]+)$")
        .findAll(body).map{it.groupValues[1].trim()}.toList().singleOrNull()
    fun exactCard(reply:AlbumReply,ref:ArtistAlbumReference):Boolean {
        if(reply.text.length !in 1..12000)return false
        val title=field(reply.text,"Album")?:return false
        val artist=field(reply.text,"Artists?")?:return false
        val count=field(reply.text,"Tracks?|Total tracks?")?.takeIf{it.matches(Regex("[0-9]{1,2}"))}?.toIntOrNull()
        return exact(title,ref.title)&&exact(artist,ref.artist)&&count==ref.tracks.size
    }
    fun trackList(reply:AlbumReply,ref:ArtistAlbumReference):Boolean {
        if(reply.text.length>12000||reply.buttons.size>100)return false
        val matched=(reply.text.lineSequence()+reply.buttons.asSequence().map{it.label}).mapNotNull{line->
            val row=timeLine.matchEntire(line)?:return@mapNotNull null
            val clock=row.groupValues[1].split(':').map{it.toInt()}
            if(clock.any{it !in 0..59})return@mapNotNull null
            val s=clock.fold(0){acc,v->acc*60+v}
            val label=row.groupValues[2]
            ref.tracks.indices.singleOrNull{i->val t=ref.tracks[i];exact(t.artist+" "+t.title,label)&&abs(t.seconds-s)<=12}
        }.toSet()
        return matched.size>=minOf(3,ref.tracks.size)
    }
    fun getAll(reply:AlbumReply)=buttons(reply,free).singleOrNull()
    fun ambiguousGetAll(reply:AlbumReply)=buttons(reply,free).size>1
    fun showTracks(reply:AlbumReply)=buttons(reply,tracksButton).singleOrNull()
    private fun buttons(reply:AlbumReply,pattern:Regex):List<AlbumCallback> = reply.buttons.filter{
        it.payload.size in 1..192&&pattern.matches(it.label.replace("\uFE0E","").replace("\uFE0F",""))
    }
    fun provesAlbum(reply:AlbumReply,ref:ArtistAlbumReference,card:Long):Boolean =
        reply.message>=card&&(exactCard(reply,ref)||trackList(reply,ref)||reply.parent?.message==card)

    /** Conflict between two genuinely different audio files for a slot is withheld, not arbitrarily ranked. */
    fun audioMatches(rows:Collection<AlbumReply>,chat:Long,bot:Long,after:Long,
                     parents:Set<Long>,ref:ArtistAlbumReference,needed:Set<Int>):List<AlbumMatch> {
        val candidates=rows.mapNotNull{r->
            val a=r.audio?:return@mapNotNull null
            if(!fresh(r,chat,bot,after,parents)||!a.saveable||a.file<=0)return@mapNotNull null
            val i=ref.tracks.indices.singleOrNull{matches(a.title,a.artist,a.seconds,ref.tracks[it])}?:return@mapNotNull null
            if(i !in needed)return@mapNotNull null
            AlbumMatch(i,r.message,a)
        }
        val ordered=candidates.groupBy{it.index}.mapNotNull{(_,choices)->
            choices.groupBy{it.audio.stableId.ifBlank{"file:"+it.audio.file}}.values.singleOrNull()?.maxByOrNull{it.message}
        }.sortedBy{it.index}
        // Never fill two slots from the same cached file even after ambiguous provider metadata.
        return ordered.groupBy{it.audio.stableId.ifBlank{"file:"+it.audio.file}}.values.mapNotNull{it.singleOrNull()}.sortedBy{it.index}
    }
}
