package dev.magictiles.android.game

import org.junit.Assert.*
import org.junit.Test

class RhythmLyricSettingsModelTest {
    private val m=RhythmLyricSettingsModel
    @Test fun legacyKineticValuesMigrateAndInvalidPreferencesDoNotExposeBogusCards(){
        for(old in listOf("Rise In","Scatter Assemble","Scramble Resolve"))assertEquals("Spring Type-In",m.transition(old))
        assertEquals("Wave",m.style("new-unknown"));assertEquals("Auto",m.effect("new-unknown"))
        for(k in m.transitions)assertEquals(k,m.transition(k))
        for(k in m.effects)assertEquals(k,m.effect(k))
        assertEquals(listOf(false,false,true,true),m.styles.map(m::timedWords))
    }
    @Test fun opacitySnapsToHundredthsAcrossTheFullUsableRail(){
        assertEquals(.05f,m.opacityFromKnob(-1f,220f,20f));assertEquals(.22f,m.opacityFromKnob(240f,220f,20f))
        assertEquals(.14f,m.opacityFromKnob(110f,220f,20f))
        assertEquals(22,m.opacityPercent(.05f));assertEquals(54,m.opacityPercent(.12f));assertEquals(100,m.opacityPercent(.22f))
        assertEquals(.12f,m.opacityAt(m.opacityIndex(Float.NaN)))
        for(i in 0..m.opacitySteps)assertEquals(i,m.opacityIndex(m.opacityAt(i)))
    }
    @Test fun selectedTileSettlesAndReducedMotionNeverFlashes(){
        assertEquals(.960f,m.selection(0f,false).scale,.0001f)
        assertEquals(.960f,m.selection(16f,false).scale,.0001f)
        assertEquals(1.055f,m.selection(116f,false).scale,.0001f)
        assertTrue(m.selection(116f,false).shine in 0f..1f)
        assertEquals(RhythmLyricSettingsModel.PickFrame(1f,1f,false),m.selection(526f,false))
        for(t in 0..526)assertEquals(RhythmLyricSettingsModel.PickFrame(1f,1f,false),m.selection(t.toFloat(),true))
    }
    @Test fun letterLimitDoesNotAffectSingleGlyphOrShortWords(){
        val words=listOf("I","DESIGN","BEYOND","THE","OBVIOUS")
        assertEquals(emptySet<Int>(),m.letterIndices(words,0))
        assertEquals(setOf(4),m.letterIndices(words,1))
        assertEquals(setOf(1,4),m.letterIndices(words,2))
    }
    @Test fun springBudgetRespectsCueTimeAndFinishesExactly(){
        val tooShort=m.cueBudget(1000.0,1060.0,1.0)
        assertEquals(0.0,m.springDuration(5,tooShort,1.0),.00001)
        val budget=m.cueBudget(1000.0,1440.0,1.0)
        assertEquals(422.0,budget,.0001)
        assertEquals(budget,m.springDuration(5,budget,1.0),.0001)
        assertEquals(0.0,m.letterPhase(.05,3,5),.0001)
        assertEquals(1.0,m.letterPhase(1.0,4,5),.0001)
        assertEquals(1.0,m.letterMotion(1.0),.0001)
    }
    @Test fun nativeKineticFixtureBalancesRowsAndAutoBagsNeverRepeatAcrossBoundary(){
        assertEquals(listOf(listOf(0,1),listOf(2,3)),m.kineticRows(listOf("DESIGN","BEYOND","THE","OBVIOUS")))
        val series=m.automaticKinetic(24,527)
        assertEquals(series,m.automaticKinetic(24,527))
        assertTrue(series.chunked(4).all{it.toSet()==m.transitions.drop(1).toSet()})
        assertTrue(series.zipWithNext().none{it.first==it.second})
        assertEquals(setOf(3),m.letterIndices(listOf("DESIGN","BEYOND","THE","OBVIOUS"),2))
    }
}
