package dev.magictiles.android.game

import dev.magictiles.android.player.WaveformAccumulator
import org.junit.Assert.*
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.*

class VionWaveformTest {
    @Test fun nonUniformPcmProducesRealDrawableBars(){
        val seconds=4;val rate=8000
        val pcm=ByteBuffer.allocate(seconds*rate*2).order(ByteOrder.LITTLE_ENDIAN)
        repeat(seconds*rate){i->
            val loudness=when(i/rate){0->0;1->2400;2->24000;else->800}
            pcm.putShort((loudness*sin(i*2*PI*440/rate)).toInt().toShort())
        }
        pcm.rewind()
        val decoded=WaveformAccumulator(4_000_000,256)
        repeat(seconds*rate){i->decoded.sample(i*1_000_000L/rate,pcm.short/32768.0)}
        val levels=checkNotNull(decoded.finish())
        val bars=VionWaveGeometry.bars(levels,4.0,0.0,4.0,16)
        assertEquals(16,bars.size)
        assertTrue(bars.take(4).all{it.level==0f})
        assertTrue(bars.slice(4..7).all{it.level in .08f.. .12f})
        assertTrue(bars.slice(8..11).all{it.level>.95f})
        assertTrue(bars.takeLast(4).all{it.level in .02f.. .05f})
        assertTrue(bars.zipWithNext().all{(a,b)->a.fraction<b.fraction})
        val detail=VionWaveGeometry.bars(levels,4.0,2.0,3.0,32)
        assertTrue(detail.isNotEmpty() && detail.all{it.level>.95f})
        assertTrue(VionWaveGeometry.bars(floatArrayOf(),4.0,0.0,4.0,16).isEmpty())
    }
    @Test fun waveformSeekScrollAndZoomShareOneTimeline(){
        assertEquals(3.0,VionWaveGeometry.seek(.75,4.0),0.0)
        assertEquals(0.0,VionWaveGeometry.seek(-.2,4.0),0.0)
        assertEquals(4.0,VionWaveGeometry.seek(1.2,4.0),0.0)
        val view=VionViewport(10.0,5.0,20.0)
        assertEquals(.72,view.y(10.0),1e-9)
        assertEquals(11.0,view.scroll(.2),1e-9)
        assertEquals(0.0,view.scroll(-3.0),1e-9)
        for(anchor in listOf(.1,.45,.72,.95)){
            val zoom=view.zoom(2.0,anchor)
            assertEquals(2.5,zoom.span,1e-9)
            assertEquals(view.time(anchor),zoom.time(anchor),1e-9)
        }
        assertEquals(2.0,view.time(view.y(2.0)),1e-9)
        assertEquals(8.0,view.zoom(.0001,.5).span,1e-9)
    }
    @Test fun rulerFollowsTempoMarkersWithoutDuplicateTicks(){
        val view=VionViewport(2.0,4.0,4.0)
        val ticks=vionBeats(view,listOf(Tempo(0.0,120.0),Tempo(2.0,60.0)),8,132.0)
        assertTrue(ticks.zipWithNext().all{(a,b)->a.time<b.time})
        assertEquals(1,ticks.count{it.time==2.0})
        assertEquals(.25,ticks.first{it.time>1.5}.time-1.5,1e-9)
        assertEquals(2.5,ticks.first{it.time>2.0}.time,1e-9)
        assertTrue(ticks.first{it.time==3.0}.major)
    }
}
