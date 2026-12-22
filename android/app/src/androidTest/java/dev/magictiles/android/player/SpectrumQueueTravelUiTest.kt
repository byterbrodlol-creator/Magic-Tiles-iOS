package dev.magictiles.android.player

import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class SpectrumQueueTravelUiTest {
    @get:Rule val compose=createComposeRule()
    @Test fun firstOpenShelfMovesDuringTheEntranceInsteadOfAppearingAtItsEndpoint(){
        val open=mutableStateOf(false)
        compose.setContent {
            Box(Modifier.size(280.dp,400.dp)){
                SpectrumQueueOverlay(open.value,false,{open.value=false}){Box(Modifier.matchParentSize())}
            }
        }
        val panel=compose.onNodeWithTag("spectrum-queue-sheet")
        panel.assertDoesNotExist()
        compose.mainClock.autoAdvance=false
        try{
            compose.runOnIdle{open.value=true}
            compose.mainClock.advanceTimeBy(64)
            val early=panel.getUnclippedBoundsInRoot().top
            compose.mainClock.advanceTimeBy(128)
            val midway=panel.getUnclippedBoundsInRoot().top
            compose.mainClock.advanceTimeBy(256)
            val settled=panel.getUnclippedBoundsInRoot().top
            assertTrue("sheet's top travels on first open: $early > $midway > $settled",early>midway && midway>settled)
            panel.assertHeightIsEqualTo(320.dp)
        }finally{compose.mainClock.autoAdvance=true}
    }
}
