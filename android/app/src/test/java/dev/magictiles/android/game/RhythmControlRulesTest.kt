package dev.magictiles.android.game

import org.junit.Assert.*
import org.junit.Test

class RhythmControlRulesTest {
    @Test fun legacyAndInvalidIntensityNeverSilentlyBecomeACustomPulse() {
        for (invalid in listOf(null, "4", .4f, -1, 11)) {
            assertEquals(10, RhythmControlRules.vibrationLevel(invalid, true))
            assertEquals(0, RhythmControlRules.vibrationLevel(invalid, false))
        }
        assertEquals(-1, RhythmControlRules.pulse(10, intensitySupported = true, explicitlySet = false))
        assertEquals(-1, RhythmControlRules.pulse(6, intensitySupported = false, explicitlySet = true))
        assertEquals(0, RhythmControlRules.pulse(0, intensitySupported = true, explicitlySet = true))
        assertEquals(0, RhythmControlRules.pulse(0, intensitySupported = false, explicitlySet = false))
        for (i in 0..10) {
            assertEquals(i, RhythmControlRules.vibrationLevel(i, true))
            assertEquals(i, RhythmControlRules.vibrationLevel(i, false))
            assertEquals(i, RhythmControlRules.pulse(i, intensitySupported = true, explicitlySet = true))
        }
    }

    @Test fun levelsAndAudioOffsetShareExactBoundsButNotUnits() {
        for (i in 0..10) assertEquals(i / 10f, RhythmControlRules.quantize(i / 10f, 0f, 1f, .1f), 1e-6f)
        for (i in 0..120) {
            val value = -250f + i * 5
            assertEquals(value, RhythmControlRules.quantize(value + 2.4f, -250f, 350f, 5f), 0f)
        }
        assertEquals(-250f, RhythmControlRules.quantize(-520f, -250f, 350f, 5f), 0f)
        assertEquals(350f, RhythmControlRules.quantize(520f, -250f, 350f, 5f), 0f)
        assertEquals(.333f, RhythmControlRules.quantize(.333f, 0f, 1f, null), 0f)
        assertEquals(.3f, RhythmControlRules.quantize(.32f, 0f, 1f, .1f), 1e-6f)
    }

    @Test fun timingLabelsRemainSeparateFromScoreJudgment() {
        assertEquals("EARLY", RhythmControlRules.timingLabel(-45.0))
        assertEquals("ON BEAT", RhythmControlRules.timingLabel(-44.999))
        assertEquals("ON BEAT", RhythmControlRules.timingLabel(44.999))
        assertEquals("LATE", RhythmControlRules.timingLabel(45.0))
        val run = GameRun(listOf(Tile(0, 1.0, 0, 0.0, .55)), 2.0)
        run.step(1.05, 0.0)
        run.down(2, .125, .72, 0.0)
        assertEquals(3, run.score)
        assertEquals("PERFECT", run.feedback)
        assertEquals(1, run.timingCount)
        assertEquals(50.0, run.timingSum, .00001)
        val cue = checkNotNull(run.judgmentCue)
        assertEquals(3, cue.points)
        assertEquals("LATE", RhythmControlRules.timingLabel(cue.milliseconds))
        assertEquals(.74, cue.age(1.79), .00001)
        run.nextLap()
        assertNull(run.judgmentCue)
        assertEquals(3, run.score)
    }

    @Test fun holdCueShowsOnsetThenActualAwardWithoutChangingHeldPoints() {
        val run = GameRun(listOf(Tile(0, 1.0, 0, .8, .55)), 4.0)
        run.step(1.0, 0.0)
        run.down(1, .125, .72, 0.0)
        assertEquals(0, run.judgmentCue?.points)
        assertEquals(0, run.score)
        run.suspendSoloHolds()
        run.step(1.05, 0.0)
        run.down(2, .125, .72, 0.0)
        assertNull(run.judgmentCue)
        run.step(1.9, .05)
        run.up(2)
        assertEquals(run.score, run.judgmentCue?.points)
        assertEquals(0, run.misses)
        assertEquals(1, run.timingCount)
        assertEquals(0.0, run.judgmentCue!!.milliseconds, .00001)
    }

    @Test fun rollingDigitsUseShortestPathAndStayAlignedWhenCarrying() {
        assertEquals(10, RhythmControlRules.nextDigitPosition(9, 0))
        assertEquals(-1, RhythmControlRules.nextDigitPosition(0, 9))
        assertEquals(-2, RhythmControlRules.nextDigitPosition(-1, 8))
        assertEquals(21, RhythmControlRules.nextDigitPosition(19, 1))
        assertEquals(15, RhythmControlRules.nextDigitPosition(10, 5))
        for (position in -100..100) for (digit in 0..9) {
            val target = RhythmControlRules.nextDigitPosition(position, digit)
            assertEquals(digit, Math.floorMod(target, 10))
            assertTrue(kotlin.math.abs(target - position) <= 5)
        }
    }
}
