package dev.magictiles.android.game

import kotlin.math.*

/** Render-only trace of native TileBoard/RhythmPolish. Time belongs to the audio clock,
 * not frame counters; the speed is captured on each contact, never sampled at draw time. */
internal data class BoardImpact(val lane:Int,val x:Double,val y:Double,val time:Double,val rate:Double,val label:String) {
    val large get()=label=="PERFECT" || label=="HOLD" || label=="SLIDE"
    fun age(clock:Double)=(clock-time)/max(.01,rate)
}
internal class BoardImpactLog {
    private val recent=ArrayDeque<BoardImpact>(24)
    fun record(lane:Int,x:Double,y:Double,time:Double,rate:Double,label:String) {
        while(recent.isNotEmpty() && recent.first().age(time)>=.85) recent.removeFirst()
        if(recent.size==24) recent.removeFirst()
        recent.addLast(BoardImpact(lane,x,y,time,rate,label))
    }
    fun latest():BoardImpact?=recent.lastOrNull()
    fun clear()=recent.clear()
    fun forEachVisible(clock:Double,draw:(BoardImpact,Double)->Unit) {
        for(event in recent){
            val age=event.age(clock)
            if(age>=0.0 && age<.5 && event.label!="MISS") draw(event,age)
        }
    }
}
internal data class BoardImpactStyle(val flashes:Boolean=true,val particles:Boolean=true,val color:String="White") {
    fun flashEnabled(reduced:Boolean)=flashes && !reduced
    fun sparksEnabled(reduced:Boolean)=particles && !reduced
}
/** Swift Canvas points before device scaling. No RNG: native burst and glass use index-defined angles. */
internal object BoardImpactGeometry {
    private val sparkX=DoubleArray(20){cos(it*PI/10+.17)}
    private val sparkY=DoubleArray(20){sin(it*PI/10+.17)}
    fun fade(t:Double)=(1-t)*(1-t)
    fun glow(t:Double)=16+66*t
    fun outerRing(t:Double)=8+90*t
    fun innerRing(t:Double)=12+54*t
    fun sparks(t:Double,emit:(i:Int,x:Double,y:Double,r:Double,trailDx:Double,trailDy:Double)->Unit) {
        val root=sqrt(t);val gravity=32*t*t
        for(i in 0 until 20) {
            val dist=10+root*(35+i%3*16)
            emit(i,sparkX[i]*dist,sparkY[i]*dist+gravity,(1.4+i%3*.75)*(1-t),sparkX[i]*12,sparkY[i]*12)
        }
    }
    fun shards(age:Double,large:Boolean,emit:(x:Double,y:Double,r:Double)->Unit) {
        for(i in 0 until if(large)9 else 5) {
            val a=i*2.39996+age
            val d=12+age*(105+i%3*65)
            emit(cos(a)*d,sin(a)*d+50*age*age,(if(large)5+i%4*2 else 2+i%3).toDouble())
        }
    }
}
