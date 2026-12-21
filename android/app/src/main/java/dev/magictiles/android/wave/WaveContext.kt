package dev.magictiles.android.wave

import java.time.Instant
import java.time.ZoneId
import kotlin.math.min

internal enum class WaveContextReason{Daypart,Continuation}
internal data class WaveContextScore(val daypart:Double=0.0,val continuation:Double=0.0){
    val reason get()=when{
        continuation>=.02 && continuation>=daypart->WaveContextReason.Continuation
        daypart>=.015->WaveContextReason.Daypart
        else->null
    }
}

/** Local, bounded evidence only. Never adds candidates, triggers a query, or shares timestamps. */
internal class WaveContext private constructor(private val periodTags:Map<String,Int>,private val periodSample:Int,
                                               private val nextTags:Map<String,Double>){
    fun score(song:WSong):WaveContextScore {
        val tags=song.features()
        val daytime=if(periodSample>=4).03*(tags.maxOfOrNull{periodTags[it] ?: 0} ?: 0)/periodSample else 0.0
        val follow=.09*min(1.0,tags.maxOfOrNull{nextTags[it] ?: 0.0} ?: 0.0)
        return WaveContextScore(daytime,follow)
    }
    companion object{
        private const val gap=45*60_000L
        fun build(outcomes:List<Outcome>,session:String,now:Long,zone:ZoneId=ZoneId.systemDefault()):WaveContext{
            val all=outcomes.takeLast(256).filter{it.weight.isFinite()&&it.at in 1..now&&it.song.identity.isNotEmpty()}
                .sortedBy{it.at}
            fun period(at:Long)=Instant.ofEpochMilli(at).atZone(zone).hour/6
            val window=period(now)
            val daytime=all.takeLast(80).asReversed().filter{it.weight>=1 && period(it.at)==window}
                .distinctBy{it.song.identity}
            val byTag=daytime.flatMap{it.song.features()}.groupingBy{it}.eachCount()
            val active=ArrayList<Outcome>()
            var newer=now
            if(session.isNotEmpty())for(e in all.asReversed()){
                if(e.session!=session)continue
                if(newer-e.at>gap || active.size>=24)break
                active.add(e);newer=e.at
            }
            val recovery=active.takeWhile{it.weight<0}.size
            val query=active.take(4).filter{it.weight>=1}.flatMap{it.song.features()}.toSet()
            if(query.isEmpty() || recovery>=3)return WaveContext(byTag,daytime.size,emptyMap())
            data class Vote(val overlap:Double,val item:WSong,val id:String)
            val winners=mutableListOf<Vote>()
            // Legacy rows without a verified session can provide daypart evidence, not transitions.
            val history=all.filter{it.session.isNotEmpty()&&it.session!=session}.groupBy{it.session}
            for((id,events) in history){
                val prefix=ArrayDeque<WSong>()
                var previous=0L
                var best:Vote?=null
                for(e in events){
                    if(e.at-previous>gap)prefix.clear()
                    previous=e.at
                    if(e.weight<1){prefix.clear();continue}
                    val item=e.song
                    if(prefix.any{it.identity==item.identity})continue
                    val tags=prefix.flatMap{it.features()}.toSet()
                    if(tags.isNotEmpty()){
                        val overlap=query.intersect(tags).size.toDouble()/query.union(tags).size
                        if(overlap>0 && (best==null || overlap>best.overlap))best=Vote(overlap,item,id)
                    }
                    prefix.addLast(item);if(prefix.size>4)prefix.removeFirst()
                }
                best?.let(winners::add)
            }
            val votes=mutableMapOf<String,Double>()
            for(w in winners.sortedWith(compareByDescending<Vote>{it.overlap}.thenBy{it.item.identity}.thenBy{it.id}).take(5)){
                for(tag in w.item.features())votes[tag]=(votes[tag] ?: 0.0)+w.overlap
            }
            return WaveContext(byTag,daytime.size,votes)
        }
    }
}
