package dev.magictiles.android.settings
import org.junit.Assert.*
import org.junit.Test

class WeeklyTicketMetricsTest {
    @Test fun minutesFollowFingerAndDoNotResetAtSpringHandoff(){
        assertEquals(27,weeklyVisibleMinutes(100,.2f,3,true,true))
        assertEquals(100,weeklyVisibleMinutes(100,.9f,30,true,true))
        assertEquals(100,weeklyVisibleMinutes(100,1f,35,true,true))
        assertEquals(35,weeklyVisibleMinutes(100,1f,35,false,true))
        assertEquals(100,weeklyVisibleMinutes(100,.2f,2,true,false))
    }
    @Test fun verticalAndDiagonalScrollNeverChangeWeek(){
        assertEquals(0,weeklySwipe(0f,120f));assertEquals(0,weeklySwipe(100f,100f))
        assertEquals(0,weeklySwipe(-45f,0f));assertEquals(0,weeklySwipe(46f,0f))
        assertEquals(0,weeklySwipe(99f,66f));assertEquals(-1,weeklySwipe(99.1f,66f))
    }
    @Test fun directionMatchesPreviousAndNext(){
        assertEquals(1,weeklySwipe(-54f,5f));assertEquals(-1,weeklySwipe(52f,-6f))
    }
    @Test fun portraitDigitsScaleWithWidthAndHours(){
        assertEquals(38f,weeklyNumberSize(288,false,false),.0001f)
        assertEquals(50f,weeklyNumberSize(400,false,false),.0001f)
        assertEquals(38.8f,weeklyNumberSize(400,false,true),.0001f)
        assertEquals(64f,weeklyNumberSize(900,false,false),.0001f)
        assertEquals(55f,weeklyNumberSize(900,false,true),.0001f)
    }
    @Test fun landscapeNumbersStayInsideEachReportColumn(){
        assertEquals(34f,weeklyNumberSize(540,true,false),.0001f)
        assertEquals(44.4f,weeklyNumberSize(800,true,false),.0001f)
        assertEquals(35.2f,weeklyNumberSize(800,true,true),.0001f)
        assertEquals(36f,weeklyNumberSize(1024,true,true),.0001f)
    }
}
