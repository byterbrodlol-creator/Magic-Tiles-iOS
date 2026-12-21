package dev.magictiles.android.settings

import org.junit.Assert.*
import org.junit.Test

class WeeklyRevealStateTest {
    @Test fun rapidRetargetUsesDisplayedFrameNotOldSpringOrigin(){
        val initial=WeeklyRevealState(false)
        val opening=initial.settle(true,0f)
        assertEquals(0f,opening.presentation(.2f,0),0f)
        assertEquals(.45f,opening.presentation(.45f,opening.command.epoch),0f)
        val closing=opening.settle(false,.45f)
        assertEquals(.45f,closing.presentation(.20f,opening.command.epoch),0f)
        val stillClosing=closing.presentation(.24f,closing.command.epoch)
        val reopening=closing.settle(true,stillClosing)
        assertEquals(.24f,reopening.presentation(.08f,closing.command.epoch),0f)
        assertTrue(reopening.command.open)
    }

    @Test fun backOwnsTheEntireCloseAndDoesNotRestartItsSpring(){
        val closing=WeeklyRevealState(true).settle(false,1f)
        val frame=closing.presentation(.25f,closing.command.epoch)
        assertTrue(closing.ownsBack(frame))
        assertSame(closing,closing.settle(false,frame))
        assertTrue(closing.ownsBack(.001f))
        assertFalse(closing.ownsBack(0f))
    }

    @Test fun backDismissalMakesOldPointerEventsInert(){
        val drag=WeeklyRevealState(false).begin(0f,350f).move(110f)
        assertTrue(drag.ownsBack(drag.presentation(0f,0)))
        val close=drag.settle(false,drag.presentation(0f,0))
        assertEquals(110f/350f,close.command.start!!,.001f)
        assertNull(close.drag)
        assertSame(close,close.move(80f))
        assertSame(close,close.release(650f))
        assertFalse(close.command.open)
    }

    @Test fun reversedDragStartsFromCurrentMotionFrameAndUsesLatchedTarget(){
        val opening=WeeklyRevealState(false).settle(true,0f)
        val drag=opening.begin(opening.presentation(.55f,opening.command.epoch),300f)
            .move(-94f)
        assertEquals(.55f-94f/300f,drag.presentation(.62f,opening.command.epoch),.001f)
        val close=drag.release(-350f)
        assertFalse(close.command.open)
        assertEquals(drag.drag!!.value,close.command.start!!,.001f)
    }
}
