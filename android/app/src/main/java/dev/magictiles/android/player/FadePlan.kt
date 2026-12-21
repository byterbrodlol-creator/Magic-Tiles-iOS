package dev.magictiles.android.player

import kotlin.math.*

internal data class FadeEdit(val mode:String,val start:Long,val end:Long,val curve:String)
internal data class FadeEvidence(val tailDb:Double?=null,val firstBeatMs:Double?=null,val bpm:Double?=null)
internal data class FadeOptions(val enabled:Boolean,val lengthMs:Long,val curve:String,val point:String,val beatSync:Boolean,val silenceDb:Double)
internal data class FadePlan(val startMs:Long,val endMs:Long,val curve:String){
    fun gains(position:Long,start:Long=startMs):Pair<Float,Float>{
        val x=((position-start).toDouble()/(endMs-start).coerceAtLeast(1)).coerceIn(0.0,1.0)
        return when(curve){
            "linear" -> (1-x).toFloat() to x.toFloat()
            "sCurve" -> {val s=x*x*(3-2*x);(1-s).toFloat() to s.toFloat()}
            else -> cos(x*PI*.5).toFloat() to sin(x*PI*.5).toFloat()
        }
    }
    companion object {
        fun make(opt:FadeOptions, edit:FadeEdit?,duration:Long,incoming:Long,out:FadeEvidence,into:FadeEvidence,earliest:Long):FadePlan?{
            if(!opt.enabled || edit?.mode=="off" || duration<100 || incoming<=200)return null
            val maxLen=minOf(12_000L,duration,incoming-100)
            if(edit?.mode=="manual"){
                val end=minOf(edit.end,duration);val len=end-edit.start
                return if(edit.start>=0 && len in 100..maxLen)FadePlan(edit.start,end,edit.curve)else null
            }
            if(opt.lengthMs<100 || (opt.silenceDb> -80 && out.tailDb!=null && out.tailDb<=opt.silenceDb))return null
            val len=minOf(opt.lengthMs,maxLen);val latest=duration-len
            var start=when(opt.point){"start"->earliest.coerceIn(0,latest);"middle"->minOf(latest,duration/2);else->latest}
            if((opt.beatSync||opt.point=="beats") && out.bpm!=null && out.bpm in 30.0..300.0){
                val period=60_000/out.bpm;val phase=(out.firstBeatMs ?: 0.0)-(into.firstBeatMs ?: 0.0)
                val aligned=phase+floor((start-phase)/period)*period
                start=(if(opt.point=="start" && aligned<start)aligned+period else aligned).roundToLong().coerceIn(0,latest)
            }
            return FadePlan(start,minOf(duration,start+len),edit?.curve ?: opt.curve)
        }
        fun phase(levels:DoubleArray,bpm:Double):Double?{
            if(bpm !in 30.0..300.0 || levels.isEmpty())return null
            val threshold=max(.001,(levels.maxOrNull() ?: 0.0)*.08)
            val attacks=DoubleArray(levels.size){max(0.0,levels[it]-(levels.getOrNull(it-1) ?: 0.0))}
            var best=0.0;var beat:Double?=null
            for(i in attacks.indices)if(attacks[i]>=threshold){
                var score=attacks[i];var hits=1;var next=i+6000.0/bpm
                while(next<attacks.size){
                    val k=next.roundToInt()
                    val rise=((k-2).coerceAtLeast(0)..(k+2).coerceAtMost(attacks.lastIndex)).maxOfOrNull{attacks[it]} ?: 0.0
                    if(rise>=threshold){score+=rise;hits++};next+=6000.0/bpm
                }
                if(hits>=3 && score>best){best=score;beat=i*10.0}
            }
            return beat
        }
    }
}
