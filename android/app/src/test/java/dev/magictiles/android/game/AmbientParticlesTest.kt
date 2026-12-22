package dev.magictiles.android.game

import org.junit.Assert.*
import org.junit.Test
import kotlin.math.*

class AmbientParticlesTest {
    data class Dot(val k:Int,val x:Double,val y:Double,val r:Double,val a:Double,val spin:Double,val accent:Boolean)
    private fun draw(s:AmbientSeed,p:String,t:Double,d:Double=1.0,minimal:Boolean=false,w:Double=390.0)=buildList{
        s.paint(p,minimal,w,844.0,t,d,0.0,AmbientSink {k,x,y,r,a,spin,c->add(Dot(k,x,y,r,a,spin,c))})
    }
    @Test fun publishedVisualSeedUsesUnsignedOverflowUTF8AndNotEventCount(){
        assertEquals(71281,AmbientSeed.fromFingerprint(""));assertEquals(49809,AmbientSeed.fromFingerprint("é"))
        val s=AmbientSeed(AmbientSeed.fromFingerprint("a".repeat(64)));assertEquals(24907,s.value);assertEquals("Mixed",s.preset("Auto"));assertEquals("Classic",s.preset("unknown"))
    }
    @Test fun presetsHaveExactEmitterCountsAndShapes(){
        val s=AmbientSeed(21)
        assertEquals(listOf(44,38,38,52,25,38),AmbientSeed.presets.map{draw(s,it,0.0).size})
        assertEquals(36,draw(s,"Classic",0.0,minimal=true).size)
        val classic=draw(s,"Classic",0.0);assertEquals(4,classic.take(18).count{it.k==2});assertEquals(7,classic.count{it.k==6})
        assertEquals(13,draw(s,"Sparkles",0.0).count{it.k==1})
        assertEquals(25,draw(s,"Orbits",0.0).count{it.k==5})
        assertEquals(22,draw(s,"Classic",0.0,.5).size)
        for(p in AmbientSeed.presets){assertTrue(draw(s,p,0.0,0.0).isEmpty());assertTrue(draw(s,p,0.0,w=0.0).isEmpty())}
        assertTrue(draw(s,"Off",0.0).isEmpty());assertTrue(draw(s,"Motion Mix",0.0).isEmpty())
    }
    @Test fun nativeSeedsFreezeOnReducedClockAndClassicIsSongIndependent(){
        val a=AmbientSeed(123);val b=AmbientSeed(987)
        for(p in AmbientSeed.presets){
            val a0=draw(a,p,0.0);val b0=draw(b,p,0.0)
            if(p=="Classic")assertEquals(a0,b0)else assertNotEquals(a0,b0)
            assertNotEquals(a0,draw(a,p,1.0));assertEquals(a0,draw(a,p,0.0))
        }
    }
    @Test fun swiftClassicConfettiAndDustFirstParticleAtOneSecond(){
        val s=AmbientSeed(91)
        fun rand(j:Int,seed:Int):Double{val v=sin((j*271+19+seed)*12.9898)*43758.5453;return v-floor(v)}
        val classic=draw(s,"Classic",1.0).first()
        val r=390.0*(.007+rand(11,0)*.019)
        assertEquals(r,classic.r,1e-10)
        assertEquals(390*rand(9,0)+sin(.6+rand(10,0))*390*.042,classic.x,1e-10)
        val dust=draw(s,"Dust",1.0).first()
        assertEquals(1+rand(74,91)*2.4,dust.r,1e-10)
        assertTrue(dust.a in 0.0..1.0 && dust.accent)
        assertFalse(draw(s,"Dust",1.0,minimal=true).first().accent)
    }
}
