package dev.magictiles.android.settings

import org.junit.Assert.*
import org.junit.Test

class ProfilePortalMetricsTest {
    private val source=ProfileAnchor(267f,126f,93f)
    private val destination=ProfileAnchor(258f,99f,112f)

    @Test fun signedInPortalUsesMeasuredOvalAndEndsAsExactViewport(){
        val zero=profilePortalFrame(source,402f,874f,0f)
        assertEquals(source,zero.bounds)
        assertEquals(46.5f,zero.corner,0f)
        assertEquals(0f,zero.opacity,0f)
        val one=profilePortalFrame(source,402f,874f,1f)
        assertEquals(ProfileAnchor(0f,0f,402f,874f),one.bounds)
        assertEquals(0f,one.corner,0f)
        assertEquals(1f,one.opacity,0f)
        assertEquals(380,PROFILE_OPEN_MILLIS)
        assertEquals(320,PROFILE_CLOSE_MILLIS)
    }

    @Test fun movingCropIsCircularAndUsesActualDestinationCenter(){
        val flight=profileAvatarFlight(source,destination,1f,0f)
        assertEquals(destination.cx,flight.cx,0f)
        assertEquals(destination.cy,flight.cy,0f)
        assertEquals(112f,flight.side,0f)
        val start=profileAvatarFlight(source,destination,0f,0f)
        assertEquals(source.cx,start.cx,0f)
        assertEquals(source.cy,start.cy,0f)
        assertEquals(93f,start.side,0f)
    }

    @Test fun reversingAtCurrentPoseDoesNotJumpBackToUneasedTimeline(){
        val time=.37f
        val current=profileOpenPosition(time)
        val impulse=profileElasticImpulse(time)
        assertTrue(current>time)
        val before=profileAvatarFlight(source,destination,current,impulse)
        val after=profileAvatarFlight(source,destination,current,impulse*(current/current))
        assertEquals(before,after)
        assertNotEquals(before,profileAvatarFlight(source,destination,time,0f))
        assertEquals(.028f,profileElasticImpulse(.5f),.0001f)
    }

    @Test fun hiddenDestinationIsRejectedButAnEdgeVisibleAvatarCanFly(){
        assertFalse(ProfileAnchor(15f,-115f,112f).visibleIn(402f,874f))
        assertTrue(ProfileAnchor(15f,-111f,112f).visibleIn(402f,874f))
        assertFalse(ProfileAnchor(402f,160f,112f).visibleIn(402f,874f))
    }
}
