package dev.magictiles.android.settings

/** The drawing position has one source of truth at a time: finger, pending command, or spring. */
internal data class WeeklyRevealCommand(val epoch:Long=0,val open:Boolean=false,val start:Float?=null)
internal data class WeeklyRevealDrag(val wasOpen:Boolean,val value:Float,val movedDp:Float,val spanDp:Float)
internal data class WeeklyRevealState(
    val command:WeeklyRevealCommand,
    val drag:WeeklyRevealDrag?=null,
) {
    constructor(open:Boolean):this(WeeklyRevealCommand(open=open))

    fun presentation(spring:Float,appliedEpoch:Long):Float =
        drag?.value ?: command.start?.takeIf{appliedEpoch!=command.epoch} ?: spring

    fun ownsBack(presentation:Float):Boolean=command.open || drag!=null || presentation>0f

    fun begin(value:Float,spanDp:Float):WeeklyRevealState =
        copy(drag=WeeklyRevealDrag(command.open,value,0f,spanDp.coerceAtLeast(1f)))

    fun move(deltaDp:Float):WeeklyRevealState {
        val active=drag?:return this
        return copy(drag=active.copy(
            value=(active.value+deltaDp/active.spanDp).coerceIn(0f,1f),
            movedDp=active.movedDp+deltaDp,
        ))
    }

    fun release(speedDpPerSecond:Float):WeeklyRevealState {
        val active=drag?:return this
        return settle(weeklyPullTarget(active.wasOpen,active.movedDp,speedDpPerSecond,active.spanDp,active.value),active.value)
    }

    fun settle(open:Boolean,presentation:Float):WeeklyRevealState {
        // Repeated Android Back during the same close must neither restart the
        // spring nor bubble to the tab above it. Clearing a drag makes its
        // outstanding pointer-up/delta callbacks inert after dismissal.
        if(command.open==open && drag==null)return this
        return WeeklyRevealState(WeeklyRevealCommand(command.epoch+1,open,drag?.value?:presentation))
    }
}
