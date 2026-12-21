package dev.magictiles.android.game

import kotlin.math.*

/** Positions shared by the waveform, time ruler, tap/drag and playhead. */
internal data class VionViewport(val playhead:Double,val span:Double,val duration:Double) {
    companion object { const val hitY=.72 }
    fun y(time:Double) = hitY-(time-playhead)/span
    fun time(y:Double) = playhead+(hitY-y)*span
    fun scroll(deltaY:Double) = (playhead+deltaY*span).coerceIn(0.0,duration)
    fun zoom(factor:Double,anchor:Double):VionViewport {
        if(!factor.isFinite() || factor<=0 || !anchor.isFinite())return this
        val next=(span/factor).coerceIn(1.0,8.0)
        val head=(playhead+(hitY-anchor.coerceIn(0.0,1.0))*(span-next)).coerceIn(0.0,duration)
        return copy(playhead=head,span=next)
    }
}
internal data class VionWaveBar(val fraction:Double,val level:Float)
internal object VionWaveGeometry {
    fun seek(fraction:Double,duration:Double):Double=(if(fraction.isFinite())fraction.coerceIn(0.0,1.0) else 0.0)*duration
    fun bars(peaks:FloatArray,duration:Double,left:Double,right:Double,maxBars:Int):List<VionWaveBar> {
        if(peaks.isEmpty() || duration<=0 || maxBars<1 || !duration.isFinite() ||
            !left.isFinite() || !right.isFinite() || right<=left)return emptyList()
        val a=left.coerceIn(0.0,duration);val b=right.coerceIn(0.0,duration)
        if(a>=b)return emptyList()
        val scale=peaks.size/duration
        val n=min(maxBars,min(peaks.size,max(1,ceil((b-a)*scale).toInt())))
        return List(n){i->
            val lo=a+(b-a)*i/n;val hi=a+(b-a)*(i+1)/n
            val start=floor(lo*scale+1e-8).toInt().coerceIn(peaks.indices)
            val end=(ceil(hi*scale-1e-8).toInt()-1).coerceIn(start,peaks.lastIndex)
            var peak=0f
            for(j in start..end){val v=peaks[j];if(v.isFinite())peak=max(peak,v.coerceIn(0f,1f))}
            VionWaveBar(((lo+hi)*.5-left)/(right-left),peak)
        }
    }
}
internal data class VionBeat(val time:Double,val major:Boolean,val beatSpacing:Double)
internal fun vionBeats(view:VionViewport,markers:List<Tempo>,division:Int,fallback:Double):List<VionBeat> {
    val stepCount=if(division in setOf(4,8,16,32))division else 8
    val fallbackBpm=fallback.takeIf{it in 20.0..400.0}?:120.0
    val clean=markers.filter{it.time in 0.0..view.duration && it.bpm in 20.0..400.0}.distinctBy{it.time}.sortedBy{it.time}
    val segments=listOf(Tempo(0.0,clean.firstOrNull{it.time==0.0}?.bpm?:fallbackBpm))+clean.filter{it.time>0}
    val low=max(0.0,view.time(1.0));val high=min(view.duration,view.time(0.0))
    val result=ArrayList<VionBeat>();val majorEvery=stepCount/4
    segments.forEachIndexed{i,p->
        val next=segments.getOrNull(i+1)?.time
        val end=min(high,next?:view.duration)
        if(end<low || p.time>end || result.size>=512)return@forEachIndexed
        val step=240/p.bpm/stepCount
        val first=max(0,ceil((low-p.time)/step-1e-7).toInt())
        val last=min(first+512-result.size-1,floor((end-p.time)/step+1e-7).toInt())
        for(k in first..last){val t=p.time+k*step
            if(next==null || t<next-1e-7)result+=VionBeat(t,k%majorEvery==0,60/p.bpm)}
    }
    return result
}
