package dev.magictiles.android.settings

import kotlin.math.abs
import kotlin.math.roundToInt

internal fun weeklyNumberSize(width:Int,landscape:Boolean,hours:Boolean):Float = when{
    landscape && hours -> (width*.044f).coerceIn(27f,36f)
    landscape -> (width*.0555f).coerceIn(34f,49f)
    hours -> (width*.097f).coerceIn(32f,55f)
    else -> (width*.125f).coerceIn(38f,64f)
}

/** A vertical scroll over the ticket must not also select another week. Inputs in logical units. */
internal fun weeklySwipe(dx:Float,dy:Float):Int =
    if(abs(dx)>46f && abs(dx)>1.5f*abs(dy)) if(dx<0)1 else -1 else 0


/** Follow the finger, including a reversed slide. Never flash zero when the reveal hands off to the report. */
internal fun weeklyVisibleMinutes(total:Int,reveal:Float,weekClock:Int,openedWithGesture:Boolean,motion:Boolean):Int = when{
    !motion->total
    reveal<1f -> (total.toDouble()*(reveal*1.35f).coerceIn(0f,1f)).roundToInt()
    openedWithGesture -> total
    else -> weekClock
}
