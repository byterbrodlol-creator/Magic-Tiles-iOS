package dev.magictiles.android.game

import kotlin.math.max
import kotlin.math.min

internal data class SoloStagePauses(val crowns:Boolean=true,val endless:Boolean=true) {
    fun before(lap:Int)=when(lap){1->crowns;2->endless;else->false}
}

internal enum class SoloPhase { READY, PREROLL, AUDIO, TAIL, REACHED_END }
internal sealed interface ResumeStep {
    data object Idle:ResumeStep
    data class Counting(val remaining:Double):ResumeStep
    data class Resume(val playAudio:Boolean):ResumeStep
}

/** Only solo is governed by this clock. Multiplayer has its own server-synchronized anchor. */
internal class SoloRoundTime {
    companion object { const val PREROLL_SECONDS=1.3; const val STAGE_SECONDS=3.0; const val RESUME_SECONDS=2.0 }
    var phase=SoloPhase.READY
        private set
    private var startAt=0.0
    private var stageAt:Double?=null
    private var tailAt=0.0
    private var pausedAt:Double?=null
    private var resumeAt:Double?=null
    private var previousAudible:Double?=null
    val isPaused get()=pausedAt!=null

    fun reset(){phase=SoloPhase.READY;stageAt=null;tailAt=0.0;pausedAt=null;resumeAt=null;breakAudioInterval()}
    fun begin(now:Double,stage:Boolean){
        reset();phase=SoloPhase.PREROLL
        stageAt=if(stage)now+STAGE_SECONDS else null
        startAt=(stageAt?:now)+PREROLL_SECONDS
    }
    fun stageRemaining(now:Double)=stageAt?.let{max(0.0,it-(pausedAt?:now))}?:0.0
    fun preroll(now:Double,rate:Double)=min(0.0,((pausedAt?:now)-startAt)*rate)
    fun startAudio(now:Double):Boolean {
        if(phase!=SoloPhase.PREROLL || isPaused || now<startAt)return false
        stageAt=null;phase=SoloPhase.AUDIO;breakAudioInterval();return true
    }
    fun beginTail(now:Double) {
        if(phase!=SoloPhase.AUDIO)return
        phase=SoloPhase.TAIL;tailAt=now;breakAudioInterval()
    }
    fun tail(now:Double,duration:Double,rate:Double,correction:Double,previous:Double):Double =
        min(duration,max(previous,duration+((pausedAt?:now)-tailAt)*rate-correction))
    fun reachedEnd(){phase=SoloPhase.REACHED_END;breakAudioInterval()}
    fun pause(now:Double) {
        if(pausedAt==null)pausedAt=now
        cancelResume();breakAudioInterval()
    }
    fun requestResume(now:Double):Boolean {
        if(pausedAt==null || resumeAt!=null)return false
        resumeAt=now+RESUME_SECONDS
        return true
    }
    fun cancelResume(){resumeAt=null}
    fun tickResume(now:Double):ResumeStep {
        val deadline=resumeAt?:return ResumeStep.Idle
        if(now<deadline)return ResumeStep.Counting(deadline-now)
        val pause=pausedAt?:return ResumeStep.Idle
        val shift=max(0.0,now-pause)
        when(phase){
            SoloPhase.PREROLL->{startAt+=shift;stageAt=stageAt?.plus(shift)}
            SoloPhase.TAIL->tailAt+=shift
            else->Unit
        }
        pausedAt=null;cancelResume();breakAudioInterval()
        return ResumeStep.Resume(phase==SoloPhase.AUDIO)
    }
    /** Continue after a miss is immediate, unlike the Resume button. */
    fun revive(now:Double,rawSongClock:Double,duration:Double,rate:Double):Boolean {
        when(phase){
            SoloPhase.PREROLL->startAt=now-rawSongClock/rate
            SoloPhase.TAIL->tailAt=now-(rawSongClock-duration)/rate
            else->Unit
        }
        pausedAt=null;cancelResume();breakAudioInterval()
        return phase==SoloPhase.AUDIO
    }
    fun breakAudioInterval(){previousAudible=null}
    /** Both ends of the interval must be audible. No preroll, buffering, pause, tail or background credit. */
    fun audibleDelta(now:Double,playing:Boolean):Double{
        if(!playing || phase!=SoloPhase.AUDIO || isPaused){breakAudioInterval();return 0.0}
        val prior=previousAudible;previousAudible=now
        return prior?.let{(now-it).coerceIn(0.0,.10)}?:0.0
    }
}
