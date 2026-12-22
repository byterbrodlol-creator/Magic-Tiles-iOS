package dev.magictiles.android.game

import org.junit.Assert.*
import org.junit.Test
import kotlin.math.*

class NativeMotionScoreTest {
    private fun hit(t:Double,weight:Double=.9,pitch:Double=0.0,bass:Double=.9)=Attack(t,weight,bass,.8,.2,.1,pitch,emptyList(),.8)
    @Test fun exactBitSeedOrderAndSourceBagInvariants(){
        // FNV bits independently evaluated from IEEE-754 bytes, with wrapping every multiplication.
        assertEquals(14695981039346656037uL,NativeMotionScore(emptyList(),120.0).seed)
        assertEquals(SEED_AT_ONE,NativeMotionScore(listOf(hit(1.0)),null).seed)
        val hits=(0 until 80).map{hit(1+it*.5)}
        val s=NativeMotionScore(hits,120.0)
        assertEquals(s.cues,NativeMotionScore(hits.asReversed(),120.0).cues)
        assertEquals(7,s.cues.take(7).map{it.style}.toSet().size)
        assertTrue(s.cues.take(4).any{it.style==6})
        assertNull(s.frame(.5));assertEquals(true,s.frame(1.1)?.entry)
        for(i in 1 until s.cues.size){
            val a=s.cues[i-1];val b=s.cues[i]
            assertNotEquals(a.style,b.style)
            assertTrue(b.event.time-a.event.time>=1.15)
            val f=s.frame(b.event.time)!!
            assertEquals(0.0,f.phase,0.0);assertEquals(a.style,f.previousStyle)
            assertEquals(a.turn.toDouble(),f.turn,0.0)
        }
    }
    @Test fun sourcePhaseContinuousAcrossCueAndSilenceSeeks(){
        val s=NativeMotionScore((0..30).map{hit(it*.5)}+hit(30.0),120.0)
        val prev=s.cues[1];val c=s.cues[2]
        val a=s.frame(c.event.time-1e-8)!!;val b=s.frame(c.event.time)!!
        assertEquals(a.turn,b.turn,1e-9);assertEquals(a.drive,b.drive,1e-9)
        assertEquals(prev.style,b.previousStyle);assertEquals(a.bass,b.bass,1e-6)
        assertNull(s.frame(18.21));assertNull(s.frame(29.99))
        val fresh=s.frame(30.0)!!;assertTrue(fresh.entry);assertEquals(fresh.style,fresh.previousStyle);assertEquals(0.0,fresh.entryAge,0.0)
        val x=s.frame(33.075)!!
        assertEquals(0.5,x.visibility,1e-12);assertNull(s.frame(33.21))
        assertEquals(x,s.frame(33.075));assertNull(s.frame(Double.NaN))
    }
    @Test fun preservesStructureAcrossDropAndCalmAndDoesNotAdvanceOnDisplayTicks(){
        val events=(0..23).map{n->if(n<9)hit(n*.5,.18,bass=.15) else hit(n*.5,.98,bass=.9)}
        val s=NativeMotionScore(events,120.0)
        assertTrue(s.cues.any{it.context.phrase==NativePhrase.Drop})
        assertTrue(s.cues.any{it.context.phrase==NativePhrase.Calm})
        val drop=s.cues.first{it.context.phrase==NativePhrase.Drop}
        assertEquals(.48,drop.duration,0.0)
        val mid=s.frame(drop.event.time+.24)!!
        assertEquals(1.0,mid.impact,1e-12)
        for(hz in listOf(60,90,120)){
            for(f in 0..(hz*5))s.frame(f.toDouble()/hz)
            assertEquals(mid,s.frame(drop.event.time+.24))
        }
        assertEquals("Motion Mix",NativeMotionScore.canonicalPreset("3D Carousel"))
        assertEquals("Off",NativeMotionScore.canonicalPreset("Off"))
    }
    @Test fun fortyStableLayersAndActualPerspectiveForAllSevenForms(){
        val base=NativeMotionScore(listOf(hit(1.0),hit(1.5),hit(2.0)),120.0).frame(1.9)!!
        fun scene(mode:Int,prev:Int=mode,phase:Double=1.0)=NativeMotionGeometry.scene(
            base.copy(style=mode,previousStyle=prev,phase=phase,entryAge=1.2,exit=0.0),1.0)!!
        val all=(0..6).map{scene(it)}
        assertEquals(7,all.map{it.layers}.toSet().size)
        for((i,scene) in all.withIndex()){
            assertEquals(40,scene.layers.size);assertEquals(16,scene.ribbons.size)
            assertEquals(if(i==6)21 else 0,scene.layers.count{it.face>.01})
            assertTrue(scene.layers.zipWithNext().all { (a,b)->a.depth<=b.depth })
            assertTrue(scene.layers.flatMap{NativeMotionGeometry.vertices(it)}.all{it.x.isFinite()&&it.y.isFinite()})
            assertEquals(scene,scene(i))
            assertGeometry(scene(i),scene((i+1)%7,i,0.0))
            assertGeometry(scene((i+1)%7),scene((i+1)%7,i,1.0))
            assertNotEquals(scene(i),scene((i+1)%7,i,.5))
        }
        val s=NativeMotionGeometry.Shape(10.0,20.0,12.0,16.0,depth=90.0)
        val v=NativeMotionGeometry.vertices(s).first()
        assertEquals(184.8,v.x,1e-10);assertEquals(404.4,v.y,1e-10)
    }
    @Test fun entryAndRetractionAndDensityKeepCorrectLayerIdentity(){
        val f=NativeMotionScore(listOf(hit(1.0),hit(1.5),hit(2.0)),120.0).frame(1.9)!!
        assertNull(NativeMotionGeometry.scene(f,0.0))
        val enter=NativeMotionGeometry.scene(f.copy(entryAge=0.0),1.0)!!
        assertEquals(0,enter.ribbons.size);assertEquals(40,enter.layers.size)
        assertEquals(-544.4,enter.layers.first().y,1e-10)
        val end=NativeMotionGeometry.scene(f.copy(exit=1.0),1.0)!!
        assertEquals(enter.layers.first().y,end.layers.first().y,1e-10)
        val settled=NativeMotionGeometry.scene(f,1.0)!!
        val half=NativeMotionGeometry.scene(f,.5)!!
        assertEquals(16,settled.ribbons.size)
        assertEquals(settled.opacity/2,half.opacity,1e-12);assertEquals(settled.layers,half.layers)
    }
    private fun assertGeometry(a:NativeMotionGeometry.Scene,b:NativeMotionGeometry.Scene){
        for(i in a.layers.indices){
            assertEquals(a.layers[i].x,b.layers[i].x,1e-10)
            assertEquals(a.layers[i].y,b.layers[i].y,1e-10)
            assertEquals(a.layers[i].w,b.layers[i].w,1e-10)
            assertEquals(a.layers[i].h,b.layers[i].h,1e-10)
        }
        assertEquals(a.ribbons.size,b.ribbons.size)
        for(i in a.ribbons.indices){assertEquals(a.ribbons[i].c1.x,b.ribbons[i].c1.x,1e-10);assertEquals(a.ribbons[i].end.y,b.ribbons[i].end.y,1e-10)}
    }
    companion object {private val SEED_AT_ONE=10162635338601209750uL}
}
