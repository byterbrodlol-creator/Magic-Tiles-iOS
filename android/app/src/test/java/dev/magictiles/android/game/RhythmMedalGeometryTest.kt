package dev.magictiles.android.game

import org.junit.Assert.*
import org.junit.Test

class RhythmMedalGeometryTest {
    @Test fun staticCrownIsNativeAndHasSeparateBase(){
        val g=RhythmMedalGeometry.OUTLINE_CROWN
        assertEquals(7,RhythmMedalGeometry.corners(g))
        assertEquals(.06f,RhythmMedalGeometry.x(g,0),0f)
        assertEquals(.02f,RhythmMedalGeometry.y(g,2),0f)
        assertEquals(.91f,RhythmMedalGeometry.baseY(g),0f)
        assertEquals(.78f,RhythmMedalGeometry.y(g,5),0f)
        assertEquals(1.3f,RhythmMedalGeometry.outlineWidth(10f),1e-6f)
        assertEquals(2.25f,RhythmMedalGeometry.outlineWidth(30f),1e-6f)
    }
    @Test fun keepsRailCrownDistinctAndOnlyFillsEarnedSlots(){
        val g=RhythmMedalGeometry.RAIL_CROWN
        assertEquals(-16f,RhythmMedalGeometry.y(g,2),0f)
        assertEquals(16f,RhythmMedalGeometry.baseY(g),0f)
        assertEquals(listOf(true,true,true,false,false,false),(0..5).map{RhythmMedalGeometry.visibleEarned(it,3,0)})
        assertEquals(listOf(true,true,true,true,true,true),(0..5).map{RhythmMedalGeometry.visibleEarned(it,3,3)})
        assertEquals(listOf(false,false,false,true,true,true),(0..5).map{RhythmMedalGeometry.visibleEarned(it,-1,7)})
    }
}
