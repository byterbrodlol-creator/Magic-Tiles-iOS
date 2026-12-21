package dev.magictiles.android.player

import kotlin.math.abs
import kotlin.math.min
import kotlin.math.sign

/** A 1.8 s revolution, 250 ms ramp and 320 ms brake. The angle is never reset on pause. */
internal class VinylPhase {
    private var angle=0.0
    private var speed=0.0
    val isMoving get()=speed>0.0
    fun hold(){speed=0.0}
    fun advance(seconds:Double,drive:Boolean):Float{
        // A dropped frame or foreground change must not jump the visual phase.
        val dt=if(seconds.isFinite())seconds.coerceIn(0.0,.06)else 0.0
        val top=360.0/1.8
        val goal=if(drive)top else 0.0
        val acceleration=top/(if(drive).25 else .32)
        val change=min(dt,abs(goal-speed)/acceleration)
        val next=if(change==abs(goal-speed)/acceleration)goal else speed+sign(goal-speed)*acceleration*change
        angle=(angle+(speed+next)*change*.5+next*(dt-change))%360.0
        speed=next
        return angle.toFloat()
    }
}
