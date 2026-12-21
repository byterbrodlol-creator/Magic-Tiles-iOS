package dev.magictiles.android

import org.junit.Assert.*
import org.junit.Test

class SpectrumShellTimingTest {
    @Test fun exactHoldAndDriftBoundaries() {
        val contract=SpectrumShellMotion
        assertFalse(contract.eligibleHold(649,true))
        assertTrue(contract.eligibleHold(650,true))
        assertFalse(contract.eligibleHold(750,false))
        assertFalse(contract.driftCancelled(24f,0f,24f))
        assertTrue(contract.driftCancelled(24.1f,0f,24f))
        assertTrue(contract.driftCancelled(18f,18f,24f))
    }

    @Test fun nativeFrameAndModeDurations() {
        val contract=SpectrumShellMotion
        assertEquals(66,contract.dockHeight+contract.dockVertical*2)
        assertEquals(50,contract.markerHeight)
        assertEquals(460,contract.travelMs)
        assertEquals(440,contract.morphMs)
        assertEquals(.27f,contract.gameLift,0f)
    }
}
