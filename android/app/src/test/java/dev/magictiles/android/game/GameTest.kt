package dev.magictiles.android.game

import org.junit.Assert.*
import org.junit.Test

class GameTest {
    @Test fun timingAndWrongLaneMatchTheOriginalRules(){
        val g=GameRun(listOf(Tile(0,.5,0,0.0,.55),Tile(1,1.3,1,0.0,.55)),4.0)
        g.step(.5,0.0)
        g.down(1,.125,.72,0.0)
        assertEquals(3,g.score)
        assertEquals(1,g.combo)
        g.down(1,.875,.72,0.0)
        assertTrue(g.failed)
        assertEquals(1,g.misses)
        g.continueRun()
        assertFalse(g.failed)
        assertEquals(0,g.score)
        assertEquals(2.0,g.shield,0.0001)
    }
    @Test fun chordAndRepeatedTouchUseTheSameGeometryAsIos(){
        val g=GameRun(listOf(Tile(0,1.0,0,0.0,.55,chord=true),Tile(1,1.0,2,0.0,.55,chord=true)),4.0)
        g.step(1.0,0.0)
        g.down(1,.125,.72,0.0)
        g.down(2,.125,.72,0.0)
        g.down(3,.625,.72,0.0)
        assertFalse(g.failed)
        assertEquals(6,g.score)
        assertEquals(2,g.combo)
        assertEquals(2,g.timingCount)
        g.down(4,.875,.72,0.0)
        assertTrue(g.failed)
        assertEquals(1,g.misses)
    }
    @Test fun timingUsesWallMillisecondsAtFasterRates(){
        val g=GameRun(listOf(Tile(0,1.0,0,0.0,.55)),4.0)
        g.nextLap()
        g.step(1.1,0.0)
        g.down(1,.125,.72,.02)
        assertEquals(1,g.timingCount)
        assertEquals(60.0,g.timingSum,.000001)
        assertEquals(3,g.score)
    }
    @Test fun onlySuccessfulHoldsContributeTiming(){
        val g=GameRun(listOf(Tile(0,1.0,0,1.0,.55)),4.0)
        g.step(1.025,0.0)
        g.down(1,.125,.72,0.0)
        assertEquals(0,g.timingCount)
        g.step(2.25,1.225)
        assertEquals(1,g.timingCount)
        assertEquals(25.0,g.timingSum,.000001)
        assertEquals(7,g.score)
    }
    @Test fun stationaryFingerLeavesMovingSlideAndJudgesAPartialHold(){
        val tile=Tile(0,1.0,0,1.0,.55,listOf(0.0,1.0))
        val g=GameRun(listOf(tile),4.0)
        g.step(1.0,0.0)
        val f=tile.fraction(g.clock,.72)
        g.down(1,tile.x(f),.72,0.0)
        assertNotNull(g.held(0))
        g.move(1,.99,.72)
        assertNull(g.held(0))
        assertEquals(1,g.misses)
        assertEquals(0,g.timingCount)
        assertFalse(g.failed)
    }
    @Test fun adaptiveUsesRealAttacksNeverInventedBeats(){
        val inputs=(0..60).map{Attack(it*.4,.80,.58,.68,.83,if(it%10==0)1.1 else 0.0,220.0,listOf(0.0,1.0),.7)}
        val chart=AdaptiveChart.generate(inputs,30.0,Difficulty.HARD)
        assertTrue(chart.size>18)
        assertEquals(chart.indices.toList(),chart.map{it.id})
        assertTrue(chart.zipWithNext().all{(a,b)->b.time>=a.time})
        assertTrue(chart.all{tile->inputs.any{it.time==tile.time}})
        assertTrue(chart.all{tile->tile.bends.all{tile.lane+it in 0.0..3.0}})
        assertTrue(chart.groupBy{it.time}.values.all{row->row.size==1 || (row.size==2 && kotlin.math.abs(row[0].lane-row[1].lane)==2)})
    }
    @Test fun stagesAndClock(){
        val g=GameRun(emptyList(),30.0)
        assertEquals(1.0,g.rate,1e-8)
        g.nextLap();assertEquals(1.25,g.rate,1e-8)
        g.nextLap();assertEquals(1.4,g.rate,1e-8)
        val clock=SmoothClock()
        clock.reset(1.0,10.0)
        val a=clock.advance(1.03,10.02,1.0)
        val b=clock.advance(.0,10.04,1.0)
        assertTrue(b>=a)
    }
}
