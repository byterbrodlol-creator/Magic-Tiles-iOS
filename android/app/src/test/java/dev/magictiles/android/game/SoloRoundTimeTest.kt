package dev.magictiles.android.game

import org.junit.Assert.*
import org.junit.Test

class SoloRoundTimeTest {
    private val tolerance=1e-8

    @Test fun stagePreferencesWaitOnlyAtTheirOwnMilestones(){
        val crownOnly=SoloStagePauses(crowns=true,endless=false)
        val endlessOnly=SoloStagePauses(crowns=false,endless=true)
        assertFalse(crownOnly.before(0));assertTrue(crownOnly.before(1));assertFalse(crownOnly.before(2))
        assertFalse(endlessOnly.before(1));assertTrue(endlessOnly.before(2));assertFalse(endlessOnly.before(3))
        val time=SoloRoundTime()
        time.begin(100.0,true)
        assertEquals(3.0,time.stageRemaining(100.0),tolerance)
        assertEquals(0.0,time.stageRemaining(103.0),tolerance)
        assertEquals(-1.3*1.25,time.preroll(103.0,1.25),tolerance)
        assertFalse(time.startAudio(104.299))
        assertTrue(time.startAudio(104.30001))
        assertFalse(time.startAudio(104.31))
        time.begin(200.0,false)
        assertEquals(0.0,time.stageRemaining(200.0),tolerance)
        assertFalse(time.startAudio(201.29))
        assertTrue(time.startAudio(201.30001))
    }

    @Test fun aCancelledResumeNeverConsumesTheFrozenStageOrBackgroundTime(){
        val time=SoloRoundTime()
        time.begin(10.0,stage=true)
        time.pause(10.8)
        assertEquals(2.2,time.stageRemaining(100.0),tolerance)
        assertTrue(time.requestResume(12.0))
        assertFalse(time.requestResume(12.2)) // cannot extend or duplicate a pending timer
        val before=time.tickResume(12.5) as ResumeStep.Counting
        assertEquals(1.5,before.remaining,tolerance)
        time.cancelResume() // ON_PAUSE
        assertEquals(ResumeStep.Idle,time.tickResume(1100.0))
        assertTrue(time.isPaused)
        assertFalse(time.startAudio(1100.0))
        assertTrue(time.requestResume(1100.0))
        assertEquals(ResumeStep.Resume(false),time.tickResume(1102.0))
        assertEquals(2.2,time.stageRemaining(1102.0),tolerance)
        assertEquals(-1.3*1.25,time.preroll(1104.2,1.25),tolerance)
        assertTrue(time.startAudio(1105.50001))
    }

    @Test fun preRollAndLatencyTailResumeAtTheFrozenMusicalPosition(){
        val time=SoloRoundTime()
        time.begin(0.0,false)
        time.pause(.65)
        assertEquals(-.65,time.preroll(20.0,1.0),tolerance)
        assertTrue(time.requestResume(20.0))
        assertEquals(ResumeStep.Resume(false),time.tickResume(22.0))
        assertEquals(-.65,time.preroll(22.0,1.0),tolerance)
        assertFalse(time.startAudio(22.64));assertTrue(time.startAudio(22.65001))
        time.beginTail(49.0)
        val correction=.30
        assertEquals(59.7,time.tail(49.0,60.0,1.25,correction,59.6),tolerance)
        time.pause(49.1)
        assertEquals(59.825,time.tail(150.0,60.0,1.25,correction,59.7),tolerance)
        assertTrue(time.requestResume(150.0))
        assertEquals(ResumeStep.Resume(false),time.tickResume(152.0))
        assertEquals(59.825,time.tail(152.0,60.0,1.25,correction,59.8),tolerance)
        assertEquals(60.0,time.tail(152.14001,60.0,1.25,correction,59.8),tolerance)
        time.reachedEnd()
        assertEquals(SoloPhase.REACHED_END,time.phase)
    }

    @Test fun onlyConsecutiveAudibleFramesCountAndContinueDoesNotUseTheResumeCountdown(){
        val time=SoloRoundTime()
        time.begin(3.0,false)
        assertEquals(0.0,time.audibleDelta(4.0,true),tolerance)
        assertTrue(time.startAudio(4.31))
        assertEquals(0.0,time.audibleDelta(4.31,true),tolerance)
        assertEquals(.06,time.audibleDelta(4.37,true),tolerance)
        assertEquals(0.0,time.audibleDelta(4.40,false),tolerance)
        assertEquals(0.0,time.audibleDelta(8.0,true),tolerance)
        time.pause(8.03)
        time.requestResume(30.0)
        assertEquals(0.0,time.audibleDelta(31.99,true),tolerance)
        assertEquals(ResumeStep.Resume(true),time.tickResume(32.0))
        assertEquals(0.0,time.audibleDelta(32.05,true),tolerance)
        assertEquals(.05,time.audibleDelta(32.10,true),tolerance)
        time.pause(32.10)
        assertTrue(time.revive(37.0,2.0,10.0,1.0)) // Continue should play immediately in AUDIO
        assertEquals(ResumeStep.Idle,time.tickResume(37.0))
        assertEquals(0.0,time.audibleDelta(37.0,true),tolerance)

        time.begin(100.0,false)
        time.pause(100.5)
        assertFalse(time.revive(150.0,-.8,10.0,1.0))
        assertEquals(-.8,time.preroll(150.0,1.0),tolerance)
        assertFalse(time.startAudio(150.79))
        assertTrue(time.startAudio(150.80001))
    }

    @Test fun pausingAHoldDoesNotScoreOrMissAndItsOriginalTailSurvivesARegrab(){
        val g=GameRun(listOf(Tile(0,1.0,0,.8,.55)),4.0)
        g.step(1.0,0.0)
        g.down(1,.125,.72,0.0)
        assertNotNull(g.held(0));assertTrue(g.hasValidHold)
        g.suspendSoloHolds()
        assertEquals(0,g.misses);assertEquals(0,g.score);assertFalse(g.hasValidHold);assertNotNull(g.held(0))
        g.up(1) // old finger no longer owns the contact
        g.step(1.05,0.0)
        g.down(2,.125,.72,0.0)
        assertTrue(g.hasValidHold);assertEquals(0,g.timingCount)
        g.step(1.9,.05);g.up(2)
        assertTrue(g.score>0);assertEquals(0,g.misses)
        // The successful regrab contributes only its original onset, after judgment.
        assertEquals(1,g.timingCount);assertEquals(0.0,g.timingSum,tolerance)
    }

    @Test fun soloAudioEndCountsUnresolvedNotesOnceAndContinueCanAdvance(){
        val g=GameRun(listOf(Tile(0,2.0,0,0.0,.55),Tile(1,2.9,1,0.0,.55)),3.0)
        g.step(2.5,0.0)
        g.finishSoloAudio()
        assertTrue(g.failed);assertEquals(2,g.misses)
        g.continueRun()
        assertFalse(g.failed);assertEquals(2,g.misses);assertEquals(2.0,g.shield,tolerance)
        g.nextLap()
        assertEquals("CROWNS",g.stage);assertEquals(2.0,g.shield,tolerance)
    }
}
