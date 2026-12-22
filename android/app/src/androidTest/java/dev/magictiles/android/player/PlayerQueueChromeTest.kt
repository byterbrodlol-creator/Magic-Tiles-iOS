package dev.magictiles.android.player

import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class PlayerQueueChromeTest {
    @get:Rule val compose=createComposeRule()

    @Test fun reducedSheetHasNativeHeightAndTheAddControlInvokesItsRealCallbackOnce() {
        val open=mutableStateOf(true)
        var added=0
        compose.setContent {
            Box(Modifier.size(280.dp,400.dp)){
                SpectrumQueueOverlay(open.value,true,{open.value=false}){SpectrumQueueAdd{added++}}
            }
        }
        compose.onNodeWithTag("spectrum-queue-sheet").assertHeightIsEqualTo(320.dp)
        compose.onNodeWithTag("spectrum-queue-add").assertWidthIsEqualTo(280.dp).performClick()
        compose.runOnIdle{assertEquals(1,added);open.value=false}
        compose.onNodeWithTag("spectrum-queue-sheet").assertDoesNotExist()
    }

    @Test fun appleSelectedStateMovesWithoutMovingOrResizingTransportTargets() {
        val shuffle=mutableIntStateOf(0);val repeat=mutableIntStateOf(0);val enabled=mutableStateOf(true)
        compose.setContent{Box(Modifier.width(320.dp)){
            AppleQueueHeader(shuffle.intValue,repeat.intValue,enabled.value,true,
                {shuffle.intValue=(shuffle.intValue+1)%3},{repeat.intValue=1},{})
        }}
        val sh=compose.onNodeWithTag("queue-shuffle");val rep=compose.onNodeWithTag("queue-repeat")
        val initial=sh.fetchSemanticsNode().boundsInRoot
        sh.assertWidthIsEqualTo(44.dp).assertHeightIsEqualTo(44.dp).performClick().assertIsSelected()
        sh.performClick().assertIsSelected()
        assertEquals(initial,sh.fetchSemanticsNode().boundsInRoot)
        rep.performClick().assertIsSelected()
        compose.runOnIdle{assertEquals(2,shuffle.intValue);assertEquals(1,repeat.intValue);enabled.value=false}
        sh.assertIsNotEnabled();rep.assertIsNotEnabled()
    }
}
