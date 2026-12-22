package dev.magictiles.android.player

import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.IntSize
import org.junit.Assert.*
import org.junit.Test

class PlayerQueueGeometryTest {
    @Test fun panelMatchesSwiftForTallCompactAndLandscape() {
        assertEquals(560f,queueSheetHeight(800f),.001f)
        assertEquals(320f,queueSheetHeight(400f),.001f)
        assertEquals(280f,queueSheetHeight(280f),.001f)
        assertEquals(0f,queueSheetHeight(0f),.001f)
    }
    @Test fun onlyTwoOrMoreUpcomingCanShuffleAndArchiveCannotCycle() {
        for(n in listOf(0,1))assertFalse(canShuffleQueue(n))
        assertTrue(canShuffleQueue(2))
        assertFalse(canCycleQueue(null))
        assertFalse(canCycleQueue("catalog-temp:archive:123"))
        assertTrue(canCycleQueue("wave-temp:123"));assertTrue(canCycleQueue("private-local-track"))
    }
    @Test fun shuffleKeepsIdentityWithoutCollisionsAcrossReordersAndRepeatedIds(){
        val a=queueRowKeys(listOf("x","y","x","0:x"))
        val b=queueRowKeys(listOf("y","x","0:x","x"))
        assertEquals(4,a.toSet().size)
        assertEquals(listOf(a[1],a[0],a[3],a[2]),b)
    }
    @Test fun optionsOpenAtTheRowAndStayWithinBothCompactWindowEdges() {
        val window=IntSize(360,640)
        assertEquals(IntOffset(150,144),queuePopupOffset(IntRect(300,100,350,144),window,IntSize(200,88),8,false))
        assertEquals(IntOffset(8,460),queuePopupOffset(IntRect(10,600,54,644),window,IntSize(200,140),8,false))
        assertEquals(IntOffset(10,460),queuePopupOffset(IntRect(10,600,54,644),window,IntSize(200,140),8,true))
        assertEquals(IntOffset.Zero,queuePopupOffset(IntRect(0,80,40,120),IntSize(160,160),IntSize(180,170),8,false))
    }
}
