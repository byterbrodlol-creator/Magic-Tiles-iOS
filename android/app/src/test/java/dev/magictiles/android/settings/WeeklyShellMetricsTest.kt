package dev.magictiles.android.settings

import org.junit.Assert.*
import org.junit.Test
import kotlin.math.exp

class WeeklyShellMetricsTest {
    @Test fun handleEndpointsMatchSwiftInAllThreeLooks(){
        val spectrum=weeklyTabMetrics(0f,false,false)
        val classic=weeklyTabMetrics(0f,true,false)
        val glass=weeklyTabMetrics(0f,true,true)
        assertEquals(148f,spectrum.width,0f)
        assertEquals(17.76f,spectrum.taper,.0001f)
        assertEquals(132f,classic.width,0f)
        assertEquals(20f,classic.bottomRadius,0f)
        assertEquals(26f,glass.bottomRadius,0f)
        assertEquals(.94f,glass.shade,.0001f)
        for((apple,isGlass) in listOf(false to false,true to false,true to true)){
            val closed=weeklyTabMetrics(1f,apple,isGlass)
            assertEquals(if(apple)96f else 74f,closed.width,0f)
            assertEquals(22f,closed.height,0f)
            assertEquals(17f,closed.y,0f)
            assertEquals(11f,closed.topRadius,0f)
            assertEquals(11f,closed.bottomRadius,0f)
            assertEquals(26f,closed.gripY,0f)
            assertEquals(33f,closed.gripWidth,0f)
            assertEquals(0f,closed.titleAlpha,0f)
        }
    }

    @Test fun fixedReportMaskMovesFromBannerToSixtyFourPointHeader(){
        val start=weeklyShellGeometry(390f,780f,240f,0f,true)
        val open=weeklyShellGeometry(390f,780f,240f,1f,true)
        assertEquals(239f,start.handleY,0f)
        assertEquals(0f,start.reportClip,0f)
        assertEquals(735f,open.handleY,0f)
        assertEquals(64f,open.reportY,0f)
        assertEquals(716f,open.reportClip,0f)
        assertEquals(1f,open.headerFade,0f)
        assertEquals(18f,open.padding,0f)
        val wide=weeklyShellGeometry(1040f,490f,220f,1f,true)
        assertTrue(wide.landscape)
        assertEquals(900f,wide.width,0f)
        assertEquals(70f,wide.inset,0f)
        assertEquals(14f,wide.padding,0f)
    }

    @Test fun springMatchesTheNativeClosedFormAtHalfDurationAndClampsLongFrames(){
        val classic=WeeklyShellSpring(0f,true,false)
        val glass=WeeklyShellSpring(0f,true,true)
        val close=WeeklyShellSpring(1f,false,true)
        assertEquals(.38,classic.nominalSeconds,0.0)
        assertEquals(.46,glass.nominalSeconds,0.0)
        assertEquals(.25,close.nominalSeconds,0.0)
        fun advance(s:WeeklyShellSpring,elapsed:Double):Float {
            var value=0f
            repeat(10){value=s.frame(elapsed/10)}
            return value
        }
        val half=(1.0-4.8*exp(-3.8)).toFloat()
        assertEquals(half,advance(classic,.19),.0001f)
        assertEquals(half,advance(glass,.23),.0001f)
        assertEquals(1f-half,advance(close,.125),.0001f)
        assertEquals(WeeklyShellSpring(0f,true,false).frame(.06),WeeklyShellSpring(0f,true,false).frame(1.0),0f)
        val partial=WeeklyShellSpring(.30f,true,true)
        assertEquals(.30f,partial.frame(0.0),0f)
        var settled=0f
        repeat(150){settled=partial.frame(1.0/60)}
        assertEquals(1f,settled,0f)
    }
}
