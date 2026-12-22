package dev.magictiles.android.game

import org.junit.Assert.*
import org.junit.Test
import kotlin.math.*

class BoardImpactTest {
    private fun events(log:BoardImpactLog,at:Double)=buildList { log.forEachVisible(at){fx,age->add(fx to age)} }
    @Test fun swiftHalfwayFrame() {
        val t=.5
        assertEquals(.25,BoardImpactGeometry.fade(t),0.0)
        assertEquals(49.0,BoardImpactGeometry.glow(t),0.0)
        assertEquals(53.0,BoardImpactGeometry.outerRing(t),0.0)
        assertEquals(39.0,BoardImpactGeometry.innerRing(t),0.0)
        var stars=0;var trails=0
        BoardImpactGeometry.sparks(t){i,x,y,r,tx,ty->
            stars++
            if(i%2==0)trails++
            if(i==0) {
                val d=10+sqrt(.5)*35
                assertEquals(cos(.17)*d,x,1e-10);assertEquals(8+sin(.17)*d,y,1e-10)
                assertEquals(.7,r,1e-10);assertEquals(12*cos(.17),tx,1e-10);assertEquals(12*sin(.17),ty,1e-10)
            }
        }
        assertEquals(20,stars);assertEquals(10,trails)
        for(large in listOf(false,true)){
            var count=0
            BoardImpactGeometry.shards(.25,large){x,y,r->
                if(count++==0){assertEquals(cos(.25)*38.25,x,1e-10);assertEquals(sin(.25)*38.25+3.125,y,1e-10);assertEquals(if(large)5.0 else 2.0,r,0.0)}
            }
            assertEquals(if(large)9 else 5,count)
        }
    }
    @Test fun normalAndAcceleratedClockExpireWithoutFrameCounting(){
        for(rate in listOf(1.0,1.25,2.0)){
            val log=BoardImpactLog();log.record(2,.59,.65,1.0,rate,"PERFECT")
            assertEquals(0,events(log,.99).size)
            for(hz in listOf(60,90,120)){
                val progress=(0..hz).count { f->events(log,1.0+rate*f/hz).isNotEmpty() }
                assertEquals(hz/2,progress)
            }
            assertEquals(.25,events(log,1.0+.25*rate).single().second,1e-10)
            assertTrue(events(log,1.0+.5*rate).isEmpty())
        }
    }
    @Test fun twoTouchesSameFrameAreNotCoalescedAndDuplicatesMakeNoEffects(){
        val g=GameRun(listOf(Tile(0,1.0,0,0.0,.55,chord=true),Tile(1,1.0,2,0.0,.55,chord=true)),3.0)
        g.step(1.0,1.0/60);g.down(1,.08,.70,0.0);g.down(2,.57,.74,0.0);g.down(3,.08,.70,0.0)
        val hits=events(g.boardImpacts,1.0).map{it.first}
        assertEquals(6,g.score);assertEquals(2,g.contacts)
        assertEquals(listOf(0,2),hits.map{it.lane});assertEquals(listOf(.08,.57),hits.map{it.x});assertEquals(listOf(.70,.74),hits.map{it.y})
        assertTrue(hits.all{it.label=="PERFECT" && it.large})
        g.nextLap();assertTrue(events(g.boardImpacts,1.0).isEmpty())
    }
    @Test fun holdStartResumeAndCompletionAreDistinctAndUseLastContact(){
        val g=GameRun(listOf(Tile(0,1.0,0,1.0,.55)),4.0)
        g.step(1.0,.01);g.down(1,.125,.72,0.0)
        assertEquals("HOLD",events(g.boardImpacts,1.0).single().first.label)
        g.suspendSoloHolds();g.down(2,.125,.72,0.0)
        assertEquals(1,events(g.boardImpacts,1.0).size)
        g.move(2,.13,.74);g.step(2.0,1.0);g.up(2)
        val end=events(g.boardImpacts,2.0).single().first
        assertEquals("PERFECT",end.label);assertEquals(.13,end.x,0.0);assertEquals(.74,end.y,0.0)
        assertTrue(g.score>0)
    }
    @Test fun noMissBurstNoStaleReplayNoMotionWithReducedSetting(){
        val log=BoardImpactLog();repeat(32){log.record(it%4,it/40.0,.72,1.0,1.0,"COOL")}
        assertEquals(24,events(log,1.1).size)
        log.record(1,.13,.7,2.0,1.0,"MISS");assertTrue(events(log,2.0).isEmpty())
        log.clear();assertTrue(events(log,1.1).isEmpty())
        for(flash in listOf(true,false))for(particles in listOf(true,false)){
            val s=BoardImpactStyle(flash,particles)
            assertFalse(s.flashEnabled(true));assertFalse(s.sparksEnabled(true));assertEquals(flash,s.flashEnabled(false));assertEquals(particles,s.sparksEnabled(false))
        }
    }
}
