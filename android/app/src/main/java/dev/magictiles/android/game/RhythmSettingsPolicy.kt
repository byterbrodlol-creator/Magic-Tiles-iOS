package dev.magictiles.android.game

import kotlin.math.pow

/** Numeric presentation policy, also exercised without Android/graphics hardware. */
internal object RhythmSettingsPolicy {
    fun normalizedFps(value:Int)=if(value==60||value==120)value else 0

    /** Mirrors the iOS Auto ceiling and never invents an unsupported mode. A zero is no hint. */
    fun refreshHint(requested:Int,compatibleModes:FloatArray):Float{
        val ceiling=normalizedFps(requested).takeUnless{it==0}?:120
        return compatibleModes.filter{it.isFinite()&&it>0f&&it<=ceiling+.01f}.maxOrNull()?:0f
    }

    /** SpectrumPageSweepModifier.position, normalized over the 0.58s linear Swift timeline. */
    fun playlistLayer(progress:Float,layer:Int):Float{
        val t=((progress*.58-layer*.05)/.43).coerceIn(0.0,1.0)
        return (1-(1-t).pow(2.4)).toFloat()
    }
}
