package dev.magictiles.android.player

import dev.magictiles.android.game.*
import org.junit.Assert.*
import org.junit.Test

class AudioFxTimelineTest {
    @Test fun gateIsAbsoluteAndMusicDriven(){
        val quiet=FloatArray(500){if(it%100 in 40..49).004f else 0f}
        assertEquals(0,GameFxTimeline(emptyList(),quiet,null,1.0).changes.size)
        val loud=FloatArray(500){if(it%100 in 40..49).5f else 0f}
        val fx=GameFxTimeline(emptyList(),loud,null,1.0);assertTrue(fx.changes.size>=3)
        val at=fx.changes.first()
        assertTrue(fx.color(at+.45,1.0).fraction>fx.color(at+.45,2.0).fraction)
        assertEquals(fx.color(at+.2,1.0),fx.color(at+.2,1.0))
        assertEquals(0,fx.color(at-.01,1.0).next)
    }
    @Test fun squareWaveIsCenterOutAndSettlesExactly(){
        val center=GameFxTimeline.scale(.30,0,0,12.0);val edge=GameFxTimeline.scale(.30,6,9,12.0)
        assertTrue(center>edge);assertEquals(1f,GameFxTimeline.scale(1.0,6,9,12.0),.001f)
        assertEquals(0f,GameFxTimeline.scale(0.0,0,0,12.0),0f)
    }
    @Test fun noTextLeaksAcrossInstrumentalGaps(){
        val cue=GameLyricScore(LyricTimeline.parse("[00:00]Hi\n[00:02]You\n[00:30]Again\n[00:32]\n[00:38]Yes"))
        assertTrue(cue.connected(0,1));assertFalse(cue.connected(1,2));assertEquals(-1,cue.active(12_000))
        assertEquals(2,cue.active(31_000));assertEquals(-1,cue.active(33_000));assertEquals(4,cue.active(38_500));assertEquals(-1,cue.active(55_000))
    }
    @Test fun rmsUsesLinearAmplitudeAndKeepsLastPartialWindow(){
        val e=FxRms(100);repeat(5){e.sample(.5f)};repeat(2){e.sample(-.25f)}
        assertArrayEquals(floatArrayOf(.5f,.25f),e.finish(),.00001f)
    }
    @Test fun sevenMusicFormsRepeatOnlyAfterBagIsExhausted(){
        val events=(0 until 40).map{n->Attack(n*3.0,.8,.6,.4,.7,.5,440.0,emptyList(),.8)}
        val score=GameFxTimeline(events,floatArrayOf(),120.0,.3)
        assertEquals(7,score.composition.take(7).map{it.style}.toSet().size)
        assertEquals(-1,GameFxTimeline(emptyList(),floatArrayOf(),null,.3).motion(10.0))
    }
}
