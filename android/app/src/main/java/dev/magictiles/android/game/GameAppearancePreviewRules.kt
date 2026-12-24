package dev.magictiles.android.game

import kotlin.math.*
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive

/** Pinned Native/ExtraScreens.swift:210–341 and MusicAnalysis.swift:520–555, 785–802. */
internal object GameAppearancePreviewRules {
    val presets=listOf("Auto","Classic","Mixed","Sparkles","Dust","Confetti","Orbits","Motion Mix")
    val motionColorTimes=listOf(1.0,3.8,6.6,9.4,12.2,15.0,17.8,20.6,23.4)
    val colorTimes=listOf(1.0,2.4,3.8,5.2,6.6,8.0,9.4,10.8,12.2,13.6,15.0,16.4)
    const val thumbnailSeconds=9.4
    const val motionSeconds=26.0
    const val colorSeconds=18.0
    const val intervalMs=33L
    const val ratio=9f/19.5f
    const val captionHeight=28
    const val shineMs=500
    const val shineRestMs=510
    const val kickDelayMs=16L

    data class Sample(val time:Double,val bass:Double,val high:Double,val layered:Double,val sustain:Double,val pitch:Double)
    val score=List(48){i->
        val band=i%4
        Sample(i*.55,if(band==0).9 else .22,if(band==1).8 else .18,
            if(band==2).8 else .2,if(band==3).7 else .15,220.0+(i%5)*90.0)
    }
    data class Frame(val prior:Int,val next:Int,val fraction:Double)
    fun time(epochMs:Long,seconds:Double):Double=(epochMs/1000.0-978307200.0).mod(seconds)
    fun viewportContainsPixels(width:Float,height:Float)=width.isFinite()&&height.isFinite()&&width>0f&&height>0f
    fun runsFrames(hostActive:Boolean,windowStarted:Boolean,inViewport:Boolean)=hostActive&&windowStarted&&inViewport

    // The absolute Swift-reference date is the source of phase; never integrate
    // elapsed time here, because neither an obscuring sheet nor scroll pauses time.
    suspend fun tick(period:Double,active:Boolean,nowMillis:()->Long,emit:(Double)->Unit,
        awaitNext:suspend (Long)->Unit={delay(it)}){
        if(!active)return
        while(true){
            awaitNext(intervalMs)
            currentCoroutineContext().ensureActive()
            emit(time(nowMillis(),period))
        }
    }

    fun seed(preset:String)=if(preset=="Auto")11 else 0
    fun fraction(raw:Float,fallback:Float=.3f)=if(raw.isFinite())raw.coerceIn(0f,1f) else fallback
    fun slider(raw:Float,fallback:Float=.3f)=(fraction(raw,fallback)*10).roundToInt()/10f
    fun columns(container:Float,minimum:Float)=floor((container+10f)/(minimum+10f)).toInt().coerceAtLeast(1)
    fun chooseShine(phase:Float,reduced:Boolean):Float?=
        if(reduced||phase !in 0f..1f)null else 1.9f*(phase-.5f)

    fun cues(samples:List<Double>,sensitivity:Float):List<Double> {
        val minimumGap=1.35+6.65*(1-fraction(sensitivity).toDouble())
        val result=ArrayList<Double>()
        samples.filter{it.isFinite()&&it>=0.0}.sorted().forEach{time->
            if(result.isEmpty()||time-result.last()>=minimumGap)result.add(time)
        }
        return result
    }
    fun frame(time:Double,cues:List<Double>):Frame {
        if(!time.isFinite()||time<0)return Frame(0,0,1.0)
        val index=cues.binarySearch(time).let{if(it<0)-it-2 else it}
        if(index<0)return Frame(0,0,1.0)
        val duration=min(.875,cues.getOrNull(index+1)?.minus(cues[index]) ?: .875)
        return Frame(index,index+1,((time-cues[index])/duration).coerceIn(0.0,1.0))
    }
}
