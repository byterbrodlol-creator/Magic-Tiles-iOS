package dev.magictiles.android.game

import kotlin.math.*

internal enum class Difficulty(val title:String, val speed:Double, val threshold:Double, val pair:Double) {
    EASY("Easy",.43,.63,.95), NORMAL("Normal",.55,.42,.83), HARD("Hard",.83,.23,.68), EXPERT("Expert",1.25,.075,.54);
    // Retain iOS TileRules' operand order. The rounded decimal literal .237 is one ULP lower.
    val gap get() = (.225+.012)/speed
}

internal data class Attack(val time:Double,val strength:Double,val bass:Double,val high:Double,val layered:Double,
                           val sustain:Double,val pitch:Double,val motion:List<Double>,val beatWeight:Double)
internal data class Tile(val id:Int,val time:Double,val lane:Int,val hold:Double,val speed:Double,
                         val bends:List<Double> = emptyList(),val chord:Boolean = false) {
    fun bottom(t:Double) = .8325+(t-time)*speed
    fun top(t:Double) = .6075+(t-time-hold)*speed
    fun fraction(t:Double,y:Double) = ((bottom(t)-y)/(bottom(t)-top(t))).coerceIn(0.0,1.0)
    fun x(fraction:Double):Double {
        if(bends.size<2) return (lane+.5)/4
        val u=fraction.coerceIn(0.0,1.0)*(bends.size-1)
        val i=min(bends.size-2,u.toInt())
        return (lane+.5+bends[i]+(bends[i+1]-bends[i])*(u-i))/4
    }
    fun contains(t:Double,x:Double,y:Double,tol:Double=0.0):Boolean =
        x in 0.0..1.0 && y in 0.0..1.0 && y>=top(t)-tol && y<=bottom(t)+tol && abs(x-x(fraction(t,y)))<=.125+tol
}

internal object AdaptiveChart {
    fun generate(events:List<Attack>,duration:Double,d:Difficulty):List<Tile> {
        if(!duration.isFinite() || duration<=0) return emptyList()
        val end=max(.01,duration-.06)
        val all=events.filter{it.time.isFinite() && it.time in 0.0..end}.sortedBy{it.time}
        if(all.isEmpty()) return emptyList()
        fun priority(e:Attack)=e.strength*.88+e.beatWeight*.18+e.high*.10+e.bass*.06
        val candidates=all.filter{priority(it)>=d.threshold*.94}.ifEmpty{listOf(all.maxBy(::priority))}
        val selected=mutableListOf<Attack>()
        var i=0
        while(i<candidates.size) {
            var best=i
            var j=i+1
            while(j<candidates.size && candidates[j].time-candidates[i].time<d.gap) {
                if(priority(candidates[j])>priority(candidates[best])+.07) best=j
                j++
            }
            selected+=candidates[best]
            i=best+1
            while(i<candidates.size && candidates[i].time-candidates[best].time<d.gap) i++
        }
        fun path(values:List<Double>,lanes:List<Int>):List<Double> {
            if(d==Difficulty.EASY || values.size<2) return emptyList()
            for(v in listOf(values, values.map{ -it }) +
                if(lanes.size==2) listOf(values.map{abs(it)},values.map{-abs(it)}) else emptyList()) {
                if(v.any{it!=0.0} && lanes.all { l -> v.all { l+it in 0.0..3.0 } }) return v
            }
            return emptyList()
        }
        fun contour(e:Attack,hold:Double):List<Double> {
            if(hold<.48) return emptyList()
            var p=e.motion
            if(p.size<2) {
                val start=all.binarySearchBy(e.time){it.time}.let{if(it<0) -it-1 else it}
                val phrase=all.asSequence().drop(start).takeWhile{it.time<=e.time+hold}
                    .filter{it.pitch>0 && it.strength>=.18}.toList()
                if(phrase.size>=2) {
                    val pitches=phrase.indices.step(max(1,phrase.size/5)).take(5).map{phrase[it].pitch}
                    val offsets=pitches.map{12*log2(it/max(1.0,pitches[0]))}
                    val span=offsets.maxOf(::abs)
                    if(span>=2) p=offsets.map{it/span}
                }
            }
            if(p.size<2 || p.any{!it.isFinite()}) return emptyList()
            val span=p.maxOf{abs(it-p[0])}
            if(span<=.24) return emptyList()
            val result=mutableListOf(0.0)
            for(v in p.drop(1)) {
                val f=(v-p[0])/span
                val q=sign(f)*floor(abs(f)+.5)
                if(q!=result.last()) result+=q
            }
            return if(result.size>1) result else emptyList()
        }
        val notes=mutableListOf<Tile>()
        var previous=emptyList<Int>()
        var holdEnd=-100.0
        var lastPair=-100.0
        var lastDouble=-100.0
        var lastZig=-100.0
        var doubleSeries=0
        var shortRows=10
        var row=0
        while(row<selected.size) {
            val e=selected[row]
            val t=e.time
            var hold=0.0
            var next=row+1
            val continuation=doubleSeries in 1..1 && e.sustain>=.55 && e.layered>=.75 && e.strength>=.66 && t-holdEnd<=1.4
            if(e.sustain>=.34 && e.strength>=.30 && ((shortRows>=5 && t-holdEnd>=if(d==Difficulty.EXPERT) 3.1 else 3.8) || continuation)) {
                val desired=minOf(e.sustain,2.4,max(0.0,end-t))
                var stop=next
                while(stop<selected.size && selected[stop].time<t+desired+d.gap) {
                    val f=selected[stop]
                    val accent=(f.sustain>=.55 && f.layered>=.75 && f.strength>=.66) || (f.strength>=.78 && f.beatWeight>=.45)
                    if(f.time-t>=.48+d.gap && accent) break
                    stop++
                }
                val limit=if(stop<selected.size) selected[stop].time-t-d.gap else end-t
                val available=min(desired,max(0.0,limit))
                if(available>=.32) { hold=available;next=stop }
            }
            val motion=contour(e,hold)
            val canPair=previous.size!=2 && e.layered>=d.pair && e.strength>=.72 &&
                t-lastPair>=when(d){Difficulty.EXPERT->.85;Difficulty.HARD->1.4;else->2.4}
            val layer=when(d){Difficulty.EASY->.88;Difficulty.NORMAL->.76;else->.66}
            val double=hold>=.45 && ((canPair && e.layered>=layer && t-lastDouble>=10) || continuation)
            val hint=if(e.pitch>0) log2(max(110.0,e.pitch)/110).toInt().coerceIn(0,3) else if(e.bass>e.high) 0 else 3
            val available=(0..3).filter{it !in previous}
            var lanes=if((canPair && hold==0.0)||double) listOf(listOf(0,2),listOf(1,3))
                .filter{p->p.none{it in previous}}
                .minWithOrNull(compareBy<List<Int>>{p->p.minOf{abs(it-hint)}}.thenBy{path(motion,it).isEmpty()}).orEmpty() else emptyList()
            if(lanes.isNotEmpty()) lastPair=t
            if(lanes.isEmpty()) {
                val pool=available.filter{hold<.48 || motion.isEmpty() || path(motion,listOf(it)).isNotEmpty()}.ifEmpty{available}
                lanes=listOf(pool.minBy{abs(it-hint)})
            }
            val bends=if(hold>=.48 && !(lanes.size==2 && (hold<.8 || t-lastZig<18))) path(motion,lanes) else emptyList()
            lanes.forEach{notes+=Tile(notes.size,t,it,hold,d.speed,bends,lanes.size==2)}
            if(hold>0) {
                holdEnd=t+hold;shortRows=0
                if(lanes.size==2) {lastDouble=t;if(bends.size>1) lastZig=t}
            } else shortRows++
            doubleSeries=if(hold>0 && lanes.size==2) doubleSeries+1 else 0
            previous=lanes;row=next
        }
        return balance(notes)
    }

    private fun balance(original:List<Tile>):List<Tile> {
        val rows=original.groupBy{it.time}
        val long=rows.values.filter{it.first().hold>0}.sortedWith(compareByDescending<List<Tile>>{it.first().hold}.thenBy{it.first().time})
        fun allowance(ratio:Double,predicate:(List<Tile>)->Boolean)=long.filter(predicate).take((long.size*ratio).toInt()).map{it.first().time}.toSet()
        val pairZigs=allowance(.02){it.size==2 && it.first().bends.size>2}
        val pairs=allowance(.05){it.size==2 && it.first().time !in pairZigs}
        val zigs=allowance(.20){it.first().bends.size>2 && it.first().time !in pairZigs && it.first().time !in pairs}
        val diagonals=allowance(.08){it.first().bends.size==2 && it.first().time !in pairs}
        val counts=IntArray(4);val recentCounts=IntArray(4);val recent=ArrayDeque<Pair<Double,Int>>()
        var previous=emptyList<Int>()
        val output=mutableListOf<Tile>()
        for((time,row) in rows) {
            val first=row.first()
            while(recent.firstOrNull()?.let{time-it.first>8}==true) recentCounts[recent.removeFirst().second]--
            val paired=row.size==2 && (first.hold==0.0 || time in pairs || time in pairZigs)
            val motion=if(first.hold==0.0 || time in pairZigs || time in zigs || time in diagonals) first.bends else emptyList()
            val single=(0..3).filter{it !in previous}.map{listOf(it)}
            val choices=(if(paired) listOf(listOf(0,2),listOf(1,3)).filter{p->p.none{it in previous}} else single).ifEmpty{single}
            fun cost(lanes:List<Int>):Double {
                val projected=counts.copyOf();val window=recentCounts.copyOf()
                lanes.forEach{projected[it]++;window[it]++}
                fun hand(c:IntArray)=abs(c[0]+c[1]-c[2]-c[3])
                fun spread(c:IntArray)=c.max()-c.min()
                return hand(projected)*5+spread(projected)*3+hand(window)*3+spread(window)*2+lanes.minOf{abs(it-first.lane)}*.65
            }
            val lanes=choices.minBy(::cost)
            val bends=listOf(motion,motion.map{-it}).firstOrNull{p->lanes.all{l->p.all{l+it in 0.0..3.0}}}.orEmpty()
            lanes.forEach{l->
                output+=first.copy(id=output.size,lane=l,bends=bends,chord=lanes.size==2)
                counts[l]++;recentCounts[l]++;recent.addLast(time to l)
            }
            previous=lanes
        }
        return output
    }
}
