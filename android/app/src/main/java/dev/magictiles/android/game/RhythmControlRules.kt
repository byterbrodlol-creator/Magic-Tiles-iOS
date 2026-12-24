package dev.magictiles.android.game

import kotlin.math.abs
import kotlin.math.roundToInt

internal object RhythmControlRules {
    const val VIBRATION_LEVEL = "vibrationLevel"
    const val LEGACY_HAPTICS = "haptics"
    const val SHOW_TIMING = "showTiming"
    const val ROLLING_SCORE = "rollingScore"
    const val FLOATING_POINTS = "floatingPoints"

    /** Absent/corrupt values retain the corresponding legacy preference; opening settings never migrates. */
    fun vibrationLevel(stored: Any?, legacyEnabled: Boolean) =
        (stored as? Int)?.takeIf { it in 0..10 } ?: if (legacyEnabled) 10 else 0

    fun quantize(raw: Float, minimum: Float, maximum: Float, step: Float?): Float {
        val safe = if (raw.isFinite()) raw.coerceIn(minimum, maximum) else minimum
        return if (step == null) safe else (minimum + ((safe - minimum) / step).roundToInt() * step)
            .coerceIn(minimum, maximum)
    }

    /** -1 means the historical platform haptic, 0 means no feedback; 1..10 are exact tenths. */
    fun pulse(level: Int, intensitySupported: Boolean, explicitlySet: Boolean): Int = when {
        level <= 0 -> 0
        !intensitySupported || !explicitlySet -> -1
        else -> level.coerceAtMost(10)
    }

    fun timingLabel(milliseconds: Double): String =
        if (abs(milliseconds) < 45) "ON BEAT" else if (milliseconds < 0) "EARLY" else "LATE"

    fun nextDigitPosition(position: Int, digit: Int): Int {
        val current = Math.floorMod(position, 10)
        val delta = digit - current
        return position + when {
            delta > 5 -> delta - 10
            delta < -5 -> delta + 10
            else -> delta
        }
    }
}

/** Existing score and judgment values, packaged only for the HUD. */
internal data class RhythmJudgmentCue(val milliseconds: Double, val points: Int, val contactTime: Double, val rate: Double) {
    fun age(clock: Double) = ((clock - contactTime) / rate.coerceAtLeast(.01)).coerceAtLeast(0.0)
}
