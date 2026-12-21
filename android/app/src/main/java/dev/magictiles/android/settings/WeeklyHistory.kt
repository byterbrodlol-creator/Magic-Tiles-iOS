package dev.magictiles.android.settings

import java.time.*
import java.time.temporal.ChronoUnit
import java.util.UUID
import java.util.Locale
import kotlin.math.*

internal data class SongSnapshot(val id:String,val title:String,val artist:String,val album:String,val duration:Double,val genre:String="",val year:String="",val artwork:Boolean=false,val fingerprint:String=id)
internal data class Slice(val sequence:Int,val kind:String,val stamp:Long,val localDay:Long,val hour:Int,val zone:String,val offset:Int,val position:Double,val seconds:Double,val heard:Double,val percent:Double)
internal data class Moment(val position:Long,val stamp:Long,val uptime:Long,val zone:ZoneId)

/** Never counts seeks, stalls, pauses or background wall time as listening. */
internal class ListenTimeline(var media:SongSnapshot, val started:Long, val session:String=UUID.randomUUID().toString()) {
    private var last:Moment?=null
    private var paused=false
    private var sequence=0
    private var interval:Slice?=null
    private var heard=0.0
    fun observe(kind:String,at:Moment,seekTo:Long?=null):List<Slice> {
        if (at.position < 0) return emptyList()
        val out= mutableListOf<Slice>()
        fun emit(action:String, stamp:Long, zone:ZoneId, pos:Long, delta:Long=0) {
            val local=Instant.ofEpochMilli(stamp).atZone(zone)
            val day=local.toLocalDate().toEpochDay()
            val old=interval?.takeIf{action=="listen" && it.localDay==day && it.hour==local.hour && it.zone==zone.id && it.offset==local.offset.totalSeconds}
            if(old==null) sequence++
            heard+=delta/1000.0
            val row=Slice(sequence,action,stamp,day,local.hour,zone.id,local.offset.totalSeconds,pos/1000.0,(old?.seconds?:0.0)+delta/1000.0,heard,if(media.duration>0) min(100.0,heard*100/media.duration) else 0.0)
            interval=if(action=="listen") row else null
            out.add(row)
        }
        last?.let { prev->
            val dt=at.uptime-prev.uptime
            val dx=at.position-prev.position
            if(!paused && dt>0 && dx>0 && dx<=dt+250) {
                var cursor=at.stamp-min(dt,dx)
                while(cursor<at.stamp) {
                    val local=Instant.ofEpochMilli(cursor).atZone(prev.zone)
                    val endHour=local.truncatedTo(ChronoUnit.HOURS).plusHours(1).toInstant().toEpochMilli()
                    val end=min(at.stamp,if(endHour>cursor) endHour else at.stamp)
                    emit("listen",cursor,prev.zone,at.position-(at.stamp-end),end-cursor)
                    cursor=end
                }
            }
        }
        if(kind!="listen") emit(kind,at.stamp,at.zone,seekTo?:at.position)
        if(kind=="pause") paused=true
        if(kind=="resume") paused=false
        last=at.copy(position=seekTo?:at.position)
        return out
    }
}

internal data class TopEntry(val id:String,val title:String,val subtitle:String,val seconds:Double,val plays:Int,val days:List<Double>)
internal data class SkipEntry(val id:String,val title:String,val artist:String,val count:Int,val fastest:Double,val average:Double)
internal data class WeekReport(val first:LocalDate,val grid:List<List<Double>>,val dailyPlays:List<Int>,val plays:Int,val completion:Double,val tracks:List<TopEntry>,val artists:List<TopEntry>,val albums:List<TopEntry>,val skips:List<SkipEntry>) {
    val days=grid.map {it.sum()}
    val hours=(0..23).map{h->grid.sumOf{it[h]}}
    val minutes=(days.sum()/60).roundToInt()
    val peakDay=(0..6).maxByOrNull{days[it]}?:0
    val peakHour=(0..23).maxByOrNull{hours[it]}?:0
}
internal class WeekBuilder(private val start:LocalDate) {
    private data class Rank(val title:String,val sub:String,val days:DoubleArray=DoubleArray(7),val plays:MutableSet<Long> = mutableSetOf())
    private data class Skips(val media:SongSnapshot,var total:Double=0.0,var n:Int=0,var fastest:Double=Double.POSITIVE_INFINITY)
    private val grid=Array(7){DoubleArray(24)}
    private val plays=Array(7){mutableSetOf<Long>()}
    private val completion=mutableMapOf<Long,Double>()
    private val tracks=mutableMapOf<String,Rank>(); private val artists=mutableMapOf<String,Rank>(); private val albums=mutableMapOf<String,Rank>()
    private val skips=mutableMapOf<String,Skips>()
    fun add(song:SongSnapshot,play:Long,day:Int,hour:Int,seconds:Double,percent:Double) {
        if(day !in 0..6 || hour !in 0..23 || !seconds.isFinite() || seconds<=0) return
        plays[day].add(play); completion[play]=max(completion[play]?:0.0,percent.coerceIn(0.0,100.0)); grid[day][hour]+=seconds
        val artist=song.artist.trim().lowercase(Locale.ROOT)
        fun MutableMap<String,Rank>.update(key:String,name:String,sub:String) {getOrPut(key){Rank(name,sub)}.let{it.days[day]+=seconds;it.plays.add(play)}}
        tracks.update(song.fingerprint.ifEmpty{song.id},song.title,song.artist)
        artists.update(artist,song.artist,song.genre)
        albums.update(artist+"\u001f"+song.album.trim().lowercase(Locale.ROOT),song.album,song.artist)
    }
    fun skip(song:SongSnapshot,heard:Double) {skips.getOrPut(song.fingerprint.ifEmpty{song.id}){Skips(song)}.apply{n++;total+=heard;fastest=min(fastest,heard)}}
    fun build():WeekReport {
        fun ranked(m:Map<String,Rank>)=m.map{(id,r)->TopEntry(id,r.title,r.sub,r.days.sum(),r.plays.size,r.days.toList())}.sortedWith(compareByDescending<TopEntry>{it.seconds}.thenByDescending{it.plays}.thenBy{it.id})
        return WeekReport(start,grid.map{it.toList()},plays.map{it.size},completion.size,if(completion.isEmpty()) 0.0 else completion.values.average(),ranked(tracks),ranked(artists),ranked(albums),skips.map{(id,s)->SkipEntry(id,s.media.title,s.media.artist,s.n,s.fastest,s.total/s.n)}.sortedWith(compareBy<SkipEntry>{it.fastest}.thenBy{it.id}))
    }
}
internal fun monday(date:LocalDate=LocalDate.now()):LocalDate=date.minusDays((date.dayOfWeek.value-1).toLong())

