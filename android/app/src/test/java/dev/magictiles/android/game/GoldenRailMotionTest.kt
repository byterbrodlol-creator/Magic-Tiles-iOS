package dev.magictiles.android.game

import org.junit.Assert.*
import org.junit.Test

class GoldenRailMotionTest {
    private data class Mark(val x:Double,val y:Double,val i:Int,val active:Boolean,val sx:Double,
                            val sy:Double,val alpha:Double,val angle:Double,val flash:Double)
    private class Trace:GoldenRailInk {
        val order=mutableListOf<String>()
        val marks=mutableListOf<Mark>()
        val echoes=mutableListOf<List<Double>>()
        val rays=mutableListOf<List<Double>>()
        val trails=mutableListOf<List<Double>>()
        val glints=mutableListOf<List<Double>>()
        val falls=mutableListOf<List<Double>>()
        val wash=mutableListOf<List<Double>>()
        override fun medal(x:Double,y:Double,index:Int,active:Boolean,sx:Double,sy:Double,alpha:Double,angle:Double,flash:Double){
            order+="mark";marks+=Mark(x,y,index,active,sx,sy,alpha,angle,flash)
        }
        override fun glow(x:Double,y:Double,radius:Double,alpha:Double){
            order+="glow";wash+=listOf(x,y,radius,alpha)
        }
        override fun ray(x:Double,y:Double,angle:Double,reach:Double,halfWidth:Double,alpha:Double){
            order+="ray";rays+=listOf(x,y,angle,reach,halfWidth,alpha)
        }
        override fun sweep(x:Double,y:Double,alpha:Double){
            order+="sweep";echoes+=listOf(x,y,alpha)
        }
        override fun tail(x:Double,y:Double,startX:Double,startY:Double,radius:Double,alpha:Double,ink:Int){
            order+="tail";trails+=listOf(x,y,startX,startY,radius,alpha,ink.toDouble())
        }
        override fun sparkle(x:Double,y:Double,radius:Double,alpha:Double,angle:Double,ink:Int){
            order+="sparkle";glints+=listOf(x,y,radius,alpha,angle,ink.toDouble())
        }
        override fun fall(x:Double,y:Double,alpha:Double){
            order+="fall";falls+=listOf(x,y,alpha)
        }
    }

    private fun eq(expected:Double,actual:Double)=assertEquals(expected,actual,1e-8)
    private fun expect(actual:List<Double>,vararg expected:Double)=assertArrayEquals(expected,actual.toDoubleArray(),1e-8)

    @Test fun fallingCrownUsesSourceAnglesAndThreeTaperedTrails(){
        val d=Trace()
        GoldenRailMotion.medal(d,10.0,13.0,4,true,.05)
        assertEquals(listOf("mark","fall","fall","fall","mark"),d.order)
        eq(1-.05/.09,d.marks.first().alpha)
        assertFalse(d.marks.first().active)
        val active=d.marks.last()
        eq(-75.94346356123216,active.y)
        eq(.7836363636363636,active.sx);eq(.8795454545454546,active.sy)
        eq(-.12363636363636364,active.angle);eq(1.0,active.alpha)
        expect(d.falls[0],3.0,active.y,.16363636363636364)
        expect(d.falls[1],10.0,active.y,.16363636363636364)
        expect(d.falls[2],17.0,active.y,.16363636363636364)
        val replaced=Trace()
        GoldenRailMotion.medal(replaced,10.0,13.0,4,true,.09)
        assertEquals(1,replaced.marks.size)
    }

    @Test fun landingRotationBounceFlashAndGlintMatchReference(){
        val land=Trace()
        GoldenRailMotion.medal(land,10.0,13.0,4,true,.27)
        val m=land.marks.single()
        eq(3.62700374124125,m.y)
        eq(1.0228108990849032,m.sx);eq(.9800404633007097,m.sy)
        eq(.03817090518311925,m.angle);eq(.2995839753282715,m.flash)
        assertTrue(land.glints.isEmpty())
        val crown6=Trace()
        GoldenRailMotion.medal(crown6,10.0,13.0,6,true,.39)
        eq(-.010649582894619385,crown6.marks.single().angle)
        val g=crown6.glints.single()
        eq(22.0,g[0]);eq(1.0,g[1]);eq(.1,g[4])
        val still=Trace()
        GoldenRailMotion.medal(still,10.0,13.0,6,true,1.15)
        assertEquals(Mark(10.0,13.0,6,true,1.0,1.0,1.0,0.0,0.0),still.marks.single())
        assertTrue(still.glints.isEmpty())
    }

    @Test fun exactSourceCountsSeedsPaletteAndScaleForThirdSixthAndRegularCrowns(){
        for(i in 1..6){
            val d=Trace()
            GoldenRailMotion.bloom(d,10.0,13.0,i,.1)
            assertEquals(1,d.wash.size)
            assertEquals(10,d.rays.size)
            assertEquals(2,d.echoes.size)
            assertEquals(if(i>3)38 else 29,d.trails.size)
            assertEquals(7,d.glints.size)
            assertEquals((0 until d.trails.size).map{(it%4).toDouble()},d.trails.map{it.last()})
        }
        val c4=Trace()
        GoldenRailMotion.bloom(c4,10.0,13.0,4,.1)
        expect(c4.trails.first(),35.395694490480636,14.95831100556764,20.15855733295983,
            13.284559168595038,1.4011254048454722,1.0,0.0)
        expect(c4.glints.first(),18.74529335595664,13.144236567198245,8.506158284409654,1.0,.305,2.0)
        val c6=Trace()
        GoldenRailMotion.bloom(c6,10.0,13.0,6,.1)
        expect(c6.trails.first(),39.5491546861535,16.49511242503733,19.97272155798775,
            13.618237119261583,1.7835581757358363,1.0,0.0)
        assertTrue(c6.rays.first()[3]>c4.rays.first()[3])
        assertTrue(c6.wash.single()[2]>c4.wash.single()[2])
    }

    @Test fun emittersRespectAllSourceCutoffsAndExpire(){
        fun q(t:Double)=Trace().also{GoldenRailMotion.bloom(it,10.0,13.0,6,t)}
        assertTrue(q(-.0001).order.isEmpty())
        assertTrue(q(.28999).wash.isNotEmpty())
        assertTrue(q(.29).wash.isEmpty())
        assertTrue(q(.37999).echoes.isNotEmpty())
        assertTrue(q(.38).echoes.isEmpty())
        assertTrue(q(.47999).rays.isNotEmpty())
        assertTrue(q(.48).rays.isEmpty())
        val late=q(.62)
        assertEquals(27,late.trails.size)
        assertEquals(7,late.glints.size)
        expect(late.glints.first(),47.99187911037819,31.955972185279546,2.7029211100794805,
            .5693810813724944,.643,2.0)
        assertTrue(q(.92).order.isEmpty())
    }

    @Test fun liveBloomsAreBehindAllSixMedalsAndQuietBypassesCallbacks(){
        val d=Trace()
        GoldenRailMotion.frame(d,12.0,360.0,13.0,6,false){if(it>=4).32 else GoldenRailMotion.SETTLED}
        val firstMark=d.order.indexOf("mark")
        assertTrue(firstMark>0)
        assertEquals(3,d.order.take(firstMark).count{it=="glow"})
        assertEquals(6,d.marks.size)
        expect(d.marks.map{it.x},72.0,132.0,192.0,252.0,312.0,372.0)
        val reduced=Trace()
        GoldenRailMotion.frame(reduced,12.0,360.0,13.0,5,true){error("quiet never consults a live event")}
        assertEquals(List(6){"mark"},reduced.order)
        assertEquals(5,reduced.marks.count{it.active})
        assertTrue(reduced.marks.all{it.y==13.0&&it.angle==0.0&&it.flash==0.0})
    }

    @Test fun uiTimelineSupportsSameFrameGroupedAwardsAndOverlappingNewEventsWithoutReplay(){
        val m=GoldenRailTimeline(2)
        assertFalse(m.requiresFrame(2,false))
        assertTrue(m.requiresFrame(4,false))
        eq(0.0,m.age(4,0,4))
        m.update(4,0,false) // zero is legitimate first test-clock time
        m.update(6,250_000_000,false)
        eq(.35,m.age(3,350_000_000));eq(.35,m.age(4,350_000_000))
        eq(.10,m.age(5,350_000_000));eq(.10,m.age(6,350_000_000))
        assertTrue(m.hasMotion(1_399_999_999))
        assertFalse(m.hasMotion(1_400_000_000))
        val t1=Trace();val t2=Trace()
        GoldenRailMotion.frame(t1,12.0,360.0,13.0,6,false){m.age(it,350_000_000)}
        GoldenRailMotion.frame(t2,12.0,360.0,13.0,6,false){m.age(it,350_000_000)}
        assertEquals(t1.trails,t2.trails)
        assertEquals(t1.glints,t2.glints);assertEquals(t1.marks,t2.marks)
    }

    @Test fun quieterDisplayAndRestartNeverReplayOrReferencePastHosts(){
        val m=GoldenRailTimeline(3)
        m.update(4,0,false)
        assertFalse(m.requiresFrame(5,true))
        m.update(5,50_000_000,true)
        assertFalse(m.hasMotion(50_000_000))
        eq(GoldenRailMotion.SETTLED,m.age(4,70_000_000))
        m.update(5,70_000_000,false)
        eq(GoldenRailMotion.SETTLED,m.age(5,70_000_000))
        m.update(6,100_000_000,false)
        eq(.02,m.age(6,120_000_000))
        eq(GoldenRailMotion.SETTLED,m.age(6,121_000_000,0))
        m.update(0,121_000_000,false)
        assertFalse(m.hasMotion(121_000_000))
        eq(GoldenRailMotion.SETTLED,m.age(6,121_000_000))
    }
}
