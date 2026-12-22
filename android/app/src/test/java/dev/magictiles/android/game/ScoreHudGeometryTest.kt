package dev.magictiles.android.game

import org.junit.Assert.*
import org.junit.Test
import kotlin.math.*

class ScoreHudGeometryTest {
    @Test fun exactShapeCountAndOrderPerQualityAndDensity(){
        val big=ScoreHudGeometry.frame(.375,1.0,1.0,true,false)!!
        assertEquals(14,big.count);assertEquals(.5,big.fade,0.0);assertEquals(87.625,big.radius,0.0)
        val kinds=buildList {ScoreHudGeometry.shapes(big){i,x,y,r->
            if(isEmpty()){
                val d=28+.375*110
                assertEquals(cos(.24)*d,x,1e-10);assertEquals(sin(.24)*d*.55,y,1e-10);assertEquals(1.5,r,1e-10)
            }
            add(i)
        }}
        assertEquals(List(14){it%5},kinds)
        assertEquals(8,ScoreHudGeometry.frame(0.0,1.0,1.0,false,false)!!.count)
        assertEquals(7,ScoreHudGeometry.frame(0.0,1.0,.5,true,false)!!.count)
        assertEquals(4,ScoreHudGeometry.frame(0.0,1.0,.5,false,false)!!.count)
        assertEquals(0,ScoreHudGeometry.frame(0.0,1.0,.05,false,false)!!.count)
    }
    @Test fun fpsIndependentLifetimeUsesWallClockEquivalentAtCurrentSpeed(){
        val steady=ScoreHudGeometry.frame(.31,1.0,.75,false,false)
        assertNotNull(steady)
        for(r in listOf(1.0,1.25,2.0)){
            for(hz in listOf(60,90,120)){
                val lit=(0 until hz).count{ScoreHudGeometry.frame(r*it/hz,r,1.0,true,false)!=null}
                assertEquals(ceil(.75*hz).toInt(),lit)
            }
            val fast=ScoreHudGeometry.frame(.31*r,r,.75,false,false)!!
            assertEquals(steady!!.radius,fast.radius,1e-10)
        }
        assertNull(ScoreHudGeometry.frame(.1,1.0,1.0,true,true))
        assertNull(ScoreHudGeometry.frame(.75,1.0,1.0,true,false))
        assertNull(ScoreHudGeometry.frame(0.0,1.0,0.0,true,false))
    }
    @Test fun latestAllowedEffectDoesNotDropAtBoardPointFiveSeconds(){
        val events=BoardImpactLog()
        assertNull(events.latest())
        events.record(0,.125,.54,1.0,1.0,"HOLD")
        events.record(2,.625,.70,1.2,1.0,"COOL")
        assertFalse(events.latest()!!.large)
        assertEquals("COOL",events.latest()!!.label)
        val frame=ScoreHudGeometry.frame(1.85-events.latest()!!.time,1.0,1.0,events.latest()!!.large,false)
        assertNotNull(frame);assertEquals(8,frame!!.count)
        events.clear();assertNull(events.latest())
    }
    @Test fun backdropBloomExpiresOnSourceClockAndHasNativeWidthRatio(){
        assertEquals(.12,ScoreHudGeometry.bloom(0.0)!!.radiusRatio,0.0)
        val f=ScoreHudGeometry.bloom(.275)!!
        assertEquals(.25,f.fade,1e-10);assertEquals(.274,f.radiusRatio,1e-10)
        assertNull(ScoreHudGeometry.bloom(-.0001));assertNull(ScoreHudGeometry.bloom(.55))
    }
}
