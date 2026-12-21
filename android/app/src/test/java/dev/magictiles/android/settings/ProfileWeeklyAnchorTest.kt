package dev.magictiles.android.settings

import org.junit.Assert.assertEquals
import org.junit.Test

class ProfileWeeklyAnchorTest {
    @Test fun anOffsetProfileOverviewDrivesBothPlateAndMaskUntilTheRevealCenters() {
        val pinned=weeklyAnchoredChrome(720f,140f,460f,105f,0f)
        assertEquals(226f,pinned.handleX,0.001f)
        assertEquals(35f,pinned.maskInset,0.001f)
        val between=weeklyAnchoredChrome(720f,140f,460f,105f,.4f)
        assertEquals(250f,between.handleX,0.001f)
        assertEquals(21f,between.maskInset,0.001f)
        val full=weeklyAnchoredChrome(720f,140f,460f,105f,1f)
        assertEquals(286f,full.handleX,0.001f)
        assertEquals(0f,full.maskInset,0.001f)
    }
    @Test fun aWideOverviewNeverMakesTheRecapMaskWiderThanTheReport() {
        val wide=weeklyAnchoredChrome(1040f,20f,1020f,70f,.35f)
        assertEquals(446f,wide.handleX,0.001f)
        assertEquals(0f,wide.maskInset,0.001f)
    }
}
