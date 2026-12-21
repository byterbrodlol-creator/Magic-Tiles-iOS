package dev.magictiles.android.player

import kotlin.math.*
import org.junit.Assert.*
import org.junit.Test

class FadePlanTest {
    private val def=FadeOptions(true,5000,"equalPower","end",false,-55.0)
    private fun plan(o:FadeOptions=def,edit:FadeEdit?=null,src:Long=60_000,dst:Long=70_000,out:FadeEvidence=FadeEvidence(),into:FadeEvidence=FadeEvidence(),at:Long=4000)=FadePlan.make(o,edit,src,dst,out,into,at)
    @Test fun locationsAreBounded(){
        assertEquals(55_000,plan()!!.startMs)
        assertEquals(4000,plan(def.copy(point="start"))!!.startMs)
        assertEquals(30_000,plan(def.copy(point="middle"))!!.startMs)
        assertNull(plan(def.copy(enabled=false)));assertNull(plan(dst=200))
        assertEquals(59_800,plan(dst=300)!!.startMs)
        assertNull(plan(out=FadeEvidence(tailDb= -60.0)))
        assertNotNull(plan(out=FadeEvidence(tailDb=null)))
    }
    @Test fun overridesAreExactAndSilenceIndependent(){
        val e=FadeEdit("manual",1500,3000,"linear")
        val p=plan(edit=e,out=FadeEvidence(tailDb= -70.0))!!
        assertEquals(1500,p.startMs);assertEquals(3000,p.endMs);assertEquals(.5f to .5f,p.gains(2250))
        assertNull(plan(edit=e.copy(mode="off")));assertNull(plan(edit=e.copy(end=1520)))
        assertNull(plan(edit=e.copy(start=0,end=20_000)))
    }
    @Test fun powerAndBeatSync(){
        val p=plan()!!;val g=p.gains(57500)
        assertEquals(1.0,(g.first*g.first+g.second*g.second).toDouble(),.00001)
        val beats=DoubleArray(700){if(it%50==12)1.0 else 0.0}
        assertEquals(120.0,FadePlan.phase(beats,120.0)!!,0.0)
        val beat=plan(def.copy(point="beats"),out=FadeEvidence(firstBeatMs=120.0,bpm=120.0),into=FadeEvidence(firstBeatMs=20.0))!!
        assertEquals(54_600,beat.startMs)
    }
}
