package dev.magictiles.android.wave

import java.text.Normalizer
import java.util.Locale
import kotlin.math.*
import kotlin.random.Random

internal enum class Mood { Any, Joy, Sad, Calm, Energy }
internal data class WSong(val id:String,val title:String,val artist:String,val seconds:Int=0,
    val fileKey:String="",val mood:Mood?=null,val genre:String="",val year:Int=0,val artistMbid:String="",val recordingMbid:String=""){
    val identity get()=WaveRank.identity(title,artist)
    fun features()=listOfNotNull(WaveRank.artist(artist).takeIf{it.isNotBlank()}?.let{"a:$it"},
        WaveRank.norm(genre).takeIf{it.isNotBlank()}?.let{"g:$it"}, mood?.takeIf{it!=Mood.Any}?.let{"m:$it"},
        year.takeIf{it in 1800..2100}?.let{"y:${it/10*10}"}).toSet()
}
internal data class Outcome(val song:WSong,val at:Long,val weight:Double,val session:String="")
internal data class RankingTrace(val song:WSong,val base:Double,val directive:Double,
                                 val context:WaveContextScore,val repetition:Double){
    val finalScore get()=base+directive+context.daypart+context.continuation-repetition
}
internal object WaveRank {
    const val day=86_400_000L
    private val guest=Regex("""(?i)\s*[\[(]\s*(?:feat(?:uring)?|ft)\.?\s+[^\])]*[\])]""")
    private val guestTail=Regex("""(?i)\s+(?:feat(?:uring)?|ft)\.?\s+.*?(?=\s*[\[(]|\s+[-–—]\s+|$)""")
    private val split=Regex("""[^\p{L}\p{N}]+""")
    private val marks=Regex("""\p{M}+""")
    fun norm(s:String)=Normalizer.normalize(s.take(320),Normalizer.Form.NFKD).replace(marks,"").lowercase(Locale.ROOT).replace(split," ").trim()
    fun artist(s:String)=norm(s.replace(guest,"").replace(guestTail,"")).takeUnless{it in setOf("","unknown","unknown artist","various artists","неизвестный исполнитель")}.orEmpty()
    fun identity(title:String,artist:String):String {
        val a=artist(artist);val t=norm(title.replace(guest,"").replace(guestTail,""))
        return if(a.isEmpty()||t.isEmpty()) "" else "$a|$t"
    }
    fun validQuery(s:String):Boolean=s.isNotBlank()&&s.length<=160&&s.none{it.isISOControl()}&&
        !s.contains("://")&&!s.contains('@')&&!s.startsWith('/')&&s.any{it.isLetterOrDigit()}
    fun plan(candidates:List<WSong>,known:Set<String>,blocked:Set<String>,seen:List<Pair<String,Long>>,
             feedback:List<Outcome>,libraryArtists:List<String>,mood:Mood,now:Long,activeArtist:String="",allowUnmeasured:Boolean=false,acoustic:Map<String,Double> = emptyMap(),adjustments:Map<String,Double> = emptyMap(),context:WaveContext?=null):List<WSong> =
        trace(candidates,known,blocked,seen,feedback,libraryArtists,mood,now,activeArtist,allowUnmeasured,acoustic,adjustments,context).map{it.song}

    fun trace(candidates:List<WSong>,known:Set<String>,blocked:Set<String>,seen:List<Pair<String,Long>>,
              feedback:List<Outcome>,libraryArtists:List<String>,mood:Mood,now:Long,activeArtist:String="",allowUnmeasured:Boolean=false,
              acoustic:Map<String,Double> = emptyMap(),adjustments:Map<String,Double> = emptyMap(),context:WaveContext?=null):List<RankingTrace>{
        val no=known+blocked+seen.filter{now-it.second in 0 until 30*day}.map{it.first}
        val anchors=libraryArtists.take(128).map(::artist).filter(String::isNotBlank).distinct()
        val dedup=HashSet<String>();val ids=HashSet<String>();val src=HashSet<String>();val mb=HashSet<String>()
        val allowed=candidates.asSequence().filter{s->s.id.isNotBlank()&&s.identity.isNotBlank()&&(s.seconds in 30..480||allowUnmeasured&&s.seconds==0)&&
            s.identity !in no&&s.id !in no&&(s.fileKey.isEmpty()||"file:"+s.fileKey !in no)&&(mood==Mood.Any||s.mood==mood)}
            .sortedBy{it.id}.filter{r->r.id !in ids&&r.identity !in dedup&&(r.fileKey.isEmpty()||r.fileKey !in src)&&(r.recordingMbid.isEmpty()||r.recordingMbid !in mb)}
            .onEach{ids+=it.id;dedup+=it.identity;if(it.fileKey.isNotEmpty())src+=it.fileKey;if(it.recordingMbid.isNotEmpty())mb+=it.recordingMbid}.toList()
        fun vector(items:List<Outcome>,half:Double):Map<String,Double> {
            val v=HashMap<String,Double>(); val counts=HashMap<Pair<String,Long>,Int>()
            for(o in items.asReversed()){
                if(!o.weight.isFinite()||o.at>now)continue
                val bucket=o.song.identity to o.at/day
                if(abs(o.weight)<5 && (counts[bucket]?:0)>=2)continue
                counts[bucket]=(counts[bucket]?:0)+1
                val gain=o.weight*exp(-ln(2.0)*(now-o.at)/half)
                for(f in o.song.features())v[f]=(v[f]?:0.0)+gain
            };return v
        }
        val long=vector(feedback.takeLast(256),60.0*day)
        val session=vector(feedback.takeLast(24).filter{now-it.at in 0..(2*60*60*1000)},30.0*60_000)
        fun affinity(v:Map<String,Double>,s:WSong):Double {
            val axes=s.features();val n=sqrt(v.values.sumOf{it*it}*axes.size)
            return if(n<=0) .5 else (.5+.5*axes.sumOf{v[it]?:0.0}/n).coerceIn(0.0,1.0)
        }
        val scored=allowed.associateWith{s->val a=artist(s.artist);val i=anchors.indexOf(a);val pref=if(i<0) 0.0 else max(.35,1-.065*i)
            val longTerm=if(long.isEmpty()) .5+.3*pref else affinity(long,s)
            val meta=.5+.12*pref;val sound=acoustic[s.id]?.takeIf{it in 0.0..1.0}?.let{.75*it+.25*meta}?:meta
            val base=.40*longTerm+.25*sound+.20*affinity(session,s)+.15*(if(anchors.isEmpty()).5 else if(i>=0).57 else .65)
            RankingTrace(s,base,(adjustments[s.id]?.takeIf{it.isFinite()} ?: 0.0).coerceIn(-.45,.32),context?.score(s) ?: WaveContextScore(),0.0)}
        val out=mutableListOf<RankingTrace>();val previous=mutableListOf(artist(activeArtist))
        val remaining=scored.keys.sortedWith(compareBy<WSong>{it.identity}.thenBy{it.id}).toMutableList()
        while(remaining.isNotEmpty()&&out.size<28){
            val recent=previous.takeLast(4).asReversed()
            var best=Double.NEGATIVE_INFINITY;val first=remaining.first()
            var chosen=scored.getValue(first);var repetition=0.0
            for(s in remaining){
                val a=artist(s.artist)
                var penalty=0.0
                recent.forEachIndexed{i,old->if(a==old)penalty+=if(i==0).28 else .12/i}
                val row=scored.getValue(s);val score=row.finalScore-penalty
                if(score>best){best=score;chosen=row;repetition=penalty}
            }
            remaining.remove(chosen.song);out+=chosen.copy(repetition=repetition);previous+=artist(chosen.song.artist)
        }
        return out
    }
    fun ready(plan:List<WSong>,activeArtist:String=""):List<WSong>{
        val artists=mutableSetOf<String>();val staged=mutableListOf<WSong>()
        for(s in plan){val a=artist(s.artist);if(staged.isEmpty()&&a==artist(activeArtist)||!artists.add(a))continue
            staged+=s;if(staged.size==3)break};return staged
    }
}
internal class HeardEvidence {
    private var prev:Pair<Double,Double>?=null
    private val ranges=mutableListOf<Pair<Double,Double>>()
    private var sought=false
    val heard:Double get()=ranges.sumOf{it.second-it.first}
    fun seek(){sought=true;pause()};fun pause(){prev=null};fun reset(){prev=null;sought=false;ranges.clear()}
    fun sample(p:Double,wall:Double){
        if(!p.isFinite()||p !in 0.0..86400.0||!wall.isFinite()){pause();return}
        val last=prev;prev=p to wall;if(last==null)return
        val dt=wall-last.second;val delta=p-last.first
        if(dt<=0||dt>1.8||delta<=0||delta>dt+.16)return
        var lo=last.first;var hi=p;val iter=ranges.iterator()
        while(iter.hasNext()){val r=iter.next();if(r.first<=hi+.001&&r.second>=lo-.001){lo=min(lo,r.first);hi=max(hi,r.second);iter.remove()}}
        if(ranges.size<256)ranges+=lo to hi
    }
    fun outcome(duration:Double,skip:Boolean):Double? {if(duration<=0||!duration.isFinite())return null
        val f=heard/duration;return when{f>=.9->3.0;f>=.5->1.0;skip&&!sought&&heard>=1.0&&(prev?.first?:duration)<duration*.1->-2.0;else->null}}
}
