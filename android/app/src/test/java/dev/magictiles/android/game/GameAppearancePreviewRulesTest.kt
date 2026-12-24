package dev.magictiles.android.game

import org.junit.Assert.*
import org.junit.Test
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.runBlocking

class GameAppearancePreviewRulesTest {
    private val r=GameAppearancePreviewRules

    @Test fun tilesUseNativeGridAndStableChoiceGeometry(){
        assertEquals(1,r.columns(191f,91f));assertEquals(2,r.columns(192f,91f))
        assertEquals(3,r.columns(319f,91f));assertEquals(2,r.columns(319f,102f))
        assertEquals(3,r.columns(326f,102f));assertEquals(28,r.captionHeight)
        assertEquals(500,r.shineMs);assertEquals(510,r.shineRestMs);assertEquals(16L,r.kickDelayMs)
        assertEquals(-.95f,r.chooseShine(0f,false)!!,.0001f)
        assertEquals(0f,r.chooseShine(.5f,false)!!,0f)
        assertEquals(.95f,r.chooseShine(1f,false)!!,.0001f)
        assertNull(r.chooseShine(-1f,false));assertNull(r.chooseShine(.5f,true))
    }
    @Test fun allEightPreviewPresetsAndAutoSeed(){
        assertEquals(listOf("Auto","Classic","Mixed","Sparkles","Dust","Confetti","Orbits","Motion Mix"),r.presets)
        assertEquals(11,r.seed("Auto"))
        assertTrue(r.presets.drop(1).all{r.seed(it)==0})
        assertEquals(9.4,r.thumbnailSeconds,0.0)
    }
    @Test fun bothPreviewClocksUseSwiftReferenceDateAndAspect(){
        val origin=978307200000L
        assertEquals(0.0,r.time(origin,26.0),0.0)
        assertEquals(25.0,r.time(origin+25_000,26.0),0.0)
        assertEquals(1.0,r.time(origin+27_000,26.0),0.0)
        assertEquals(1.0,r.time(origin+19_000,18.0),0.0)
        assertEquals(5.0,r.time(origin+23_000,18.0),0.0)
        assertEquals(9f/19.5f,r.ratio,0f)
        assertEquals(33L,r.intervalMs)
    }
    @Test fun exactSyntheticScoreUsesAllFourBands(){
        assertEquals(48,r.score.size)
        assertEquals(25.85,r.score.last().time,.0000001)
        assertEquals(listOf(.9,.22,.22,.22),r.score.take(4).map{it.bass})
        assertEquals(listOf(.18,.8,.18,.18),r.score.take(4).map{it.high})
        assertEquals(listOf(.2,.2,.8,.2),r.score.take(4).map{it.layered})
        assertEquals(listOf(.15,.15,.15,.7),r.score.take(4).map{it.sustain})
        assertEquals(listOf(220.0,310.0,400.0,490.0,580.0,220.0),r.score.take(6).map{it.pitch})
    }
    @Test fun exactPreviewScoreActuallyVisitsSevenCompositions(){
        val timeline=NativeMotionScore(r.score.map{
            Attack(it.time,.85,it.bass,it.high,it.layered,it.sustain,it.pitch,emptyList(),.8)
        },109.0)
        val frames=(0..780).mapNotNull{timeline.frame(it/30.0)}
        assertEquals((0..6).toSet(),frames.map{it.style}.toSet())
        assertNotNull(timeline.frame(r.thumbnailSeconds))
        assertTrue(frames.all{it.phase in 0.0..1.0&&it.visibility in 0.0..1.0})
    }
    @Test fun sensitivityMakesAccentPreviewSeekableAndSelectsStrongest(){
        assertEquals(listOf(1.0,9.4,17.8),r.cues(r.motionColorTimes,0f))
        assertEquals(r.motionColorTimes,r.cues(r.motionColorTimes,1f))
        val all=r.cues(r.colorTimes,1f)
        assertEquals(r.colorTimes,all)
        assertEquals(GameAppearancePreviewRules.Frame(0,0,1.0),r.frame(.99,all))
        assertEquals(GameAppearancePreviewRules.Frame(0,1,0.0),r.frame(1.0,all))
        assertEquals(GameAppearancePreviewRules.Frame(0,1,.5),r.frame(1.4375,all))
        assertEquals(GameAppearancePreviewRules.Frame(0,1,1.0),r.frame(2.0,all))
        assertEquals(GameAppearancePreviewRules.Frame(1,2,0.0),r.frame(2.4,all))
        assertEquals(GameAppearancePreviewRules.Frame(0,0,1.0),r.frame(Double.NaN,all))
        assertEquals(GameAppearancePreviewRules.Frame(0,0,1.0),r.frame(.2,emptyList()))
    }
    @Test fun viewportNeedsActualClippedPixelsAndAnUncoveredStartedWindow(){
        assertFalse(r.viewportContainsPixels(64f,0f))
        assertFalse(r.viewportContainsPixels(0f,20f))
        assertFalse(r.viewportContainsPixels(Float.NaN,20f))
        assertFalse(r.viewportContainsPixels(64f,Float.POSITIVE_INFINITY))
        assertTrue(r.viewportContainsPixels(64f,.001f))
        for(host in listOf(false,true))for(started in listOf(false,true))for(viewport in listOf(false,true)){
            assertEquals(host&&started&&viewport,r.runsFrames(host,started,viewport))
        }
    }
    @Test fun clippedOrCoveredTickerDoesNotReadClockOrScheduleAnyWork()=runBlocking{
        r.tick(26.0,false,{error("inactive preview read the wall clock")},{error("inactive preview emitted")},
            {error("inactive preview scheduled a timer")})
    }
    @Test fun resumeKeepsAbsolutePhaseAfterManyCyclesAtTheSameCadence()=runBlocking{
        val origin=978307200000L
        var fakeTime=origin+9_400L
        val samples=mutableListOf<Double>()
        val delays=mutableListOf<Long>()
        suspend fun drawThree(period:Double){
            var calls=0
            try {
                r.tick(period,true,{fakeTime},{samples+=it}){step->
                    if(calls++==3)throw CancellationException("end of deterministic fixture")
                    fakeTime+=step;delays+=step
                }
            }catch(_:CancellationException){}
        }
        drawThree(26.0)
        fakeTime=origin+81_227L
        assertEquals(3.227,r.time(fakeTime,26.0),.0000002)
        drawThree(26.0)
        assertEquals(listOf(33L,33L,33L,33L,33L,33L),delays)
        assertEquals(9.433,samples.first(),.0000002)
        assertEquals(3.260,samples[3],.0000002)
        assertEquals(3.326,samples.last(),.0000002)
        assertEquals(9.326,r.time(fakeTime,18.0),.0000002)
    }
    @Test fun slidersQuantizeAndSanitize(){
        assertEquals(.3f,r.slider(Float.NaN),.00001f)
        assertEquals(1f,r.slider(Float.POSITIVE_INFINITY,1f),.00001f)
        assertEquals(.7f,r.slider(.74f),.00001f)
        assertEquals(.8f,r.slider(.78f),.00001f)
        assertEquals(0f,r.slider(-1f),0f);assertEquals(1f,r.slider(2f),0f)
    }
}
