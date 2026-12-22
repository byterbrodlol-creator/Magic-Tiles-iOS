package dev.magictiles.android.player

import org.junit.Assert.*
import org.junit.Test

class AppleDockScrollRuleTest {
    @Test fun eightPointQuantizationKeepsFiftySixDownAndFortyEightUp(){
        val rule=AppleDockScrollRule(0.0)
        assertNull(rule.observe(55.99,55.99))
        assertEquals(true,rule.observe(.01,56.0))
        assertNull(rule.observe(96.0,null))
        assertNull(rule.observe(-40.0,null)) // 152 -> 112, bucket delta 40
        assertEquals(false,rule.observe(-.01,null)) // immediately below 112, floor bucket 104
    }

    @Test fun oppositeDirectionUsesTheMostRecentPeak(){
        val rule=AppleDockScrollRule(0.0)
        assertEquals(true,rule.observe(56.0,56.0))
        assertNull(rule.observe(40.0,null)) // 96
        assertNull(rule.observe(-40.0,null)) // 56: 40 above
        assertEquals(false,rule.observe(-8.0,null)) // 48: 48 above
        assertNull(rule.observe(-16.0,32.0))
        assertNull(rule.observe(55.0,null)) // 87 bucket 80: travel 48
        assertEquals(true,rule.observe(1.0,null)) // 88 bucket 88: travel 56
    }

    @Test fun restoreNearTopWinsAfterAnAbsoluteReanchorEvenWithoutFortyEightOfTravel(){
        val rule=AppleDockScrollRule()
        assertEquals(true,rule.observe(56.0,null))
        assertNull(rule.observe(-28.0,24.0))
        assertNull(rule.observe(-8.0,16.0))
        assertEquals(false,rule.observe(-.01,15.99)) // 15.99 is bucket 8 as on iOS
        assertFalse(rule.compact)
    }

    @Test fun aRestoredDeepPositionDoesNotInventAbsoluteTravel(){
        val rule=AppleDockScrollRule()
        assertNull(rule.observe(48.0,null))
        assertEquals(true,rule.observe(8.0,null))
        assertNull(rule.observe(-24.0,48.0)) // starts a real absolute anchor
        assertEquals(false,rule.observe(-34.0,14.0))
        assertFalse(rule.compact)
    }

    @Test fun upwardDirectionClampsToTrueTopAndInvalidReportsAreIgnored(){
        val rule=AppleDockScrollRule(0.0)
        assertNull(rule.observe(-130.0,0.0))
        assertNull(rule.observe(Double.NaN,0.0))
        assertNull(rule.observe(10.0,Double.NaN))
        assertEquals(true,rule.observe(56.0,null))
        assertEquals(false,rule.observe(-150.0,0.0))
    }
}
