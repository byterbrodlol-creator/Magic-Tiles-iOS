package dev.magictiles.android.player

import kotlin.random.Random

internal data class QueueMix<T>(val upcoming:List<T>,val picks:Set<T>)

/** Keep the advertised next item in the actual Media3 timeline, including lock-screen skips. */
internal object QueuePlan {
    fun <T> startingAt(source:List<T>, selected:T):List<T> {
        val unique=source.distinct(); val i=unique.indexOf(selected)
        return if(i<0) unique else unique.drop(i)+unique.take(i)
    }
    fun <T> restore(remaining:List<T>, original:List<T>, extras:Set<T>):List<T> {
        val allowed=remaining.toSet()-extras
        return (original+remaining).distinct().filter(allowed::contains)
    }
    fun <T> shuffled(list:List<T>,random:Random=Random.Default):List<T>{
        if(list.size<=1)return list
        return list.shuffled(random).let {if(it==list)it.drop(1)+it.first() else it}
    }
    fun <T> mix(upcoming:List<T>, ranked:List<T>, played:Set<T>, random:Random=Random.Default,preceding:Int=1):QueueMix<T> {
        val original=upcoming.distinct().filterNot(played::contains)
        val members=original.toSet();val picks=LinkedHashSet<T>();val slots=mutableListOf<Pair<Int,T>>()
        var run=preceding.coerceIn(0,3);var remaining=original.size
        for (candidate in ranked.distinct()) {
            if(candidate in played)continue
            val local=if(candidate in members)1 else 0
            val goal=random.nextInt(2,4)
            val fits=remaining-local+run
            val count=(minOf(goal,maxOf(2,fits))-run).coerceAtLeast(0)
            if(remaining<count+local)break
            slots+=count to candidate;picks+=candidate;remaining-=count+local;run=0
        }
        val ordinary=original.filterNot(picks::contains).iterator()
        val out=ArrayList<T>()
        for((n,id) in slots){repeat(n){if(ordinary.hasNext())out+=ordinary.next()};out+=id}
        out+=ordinary.asSequence().toList()
        return QueueMix(out,picks)
    }
}
