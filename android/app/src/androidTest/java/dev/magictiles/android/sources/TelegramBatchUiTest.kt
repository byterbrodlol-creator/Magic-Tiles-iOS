package dev.magictiles.android.sources

import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.*
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import java.util.concurrent.atomic.AtomicInteger

class TelegramBatchUiTest {
    @get:Rule val rule=createComposeRule()
    @Test fun cancelTurnsIntoExplicitRetryInTheSameSizedSlot(){
        val a=TgAudio(22,9,"Offline fixture","Artist","fixture",0,"fixture.mp3",64,1)
        val count=AtomicInteger()
        rule.setContent{
            var active by remember{mutableStateOf(true)}
            val row=TelegramBatchRow(a,if(active)TelegramBatchRowState.Downloading else TelegramBatchRowState.Failed)
            val snapshot=TelegramBatchSnapshot(listOf(row),5,if(active)TelegramBatchPhase.Running else TelegramBatchPhase.Cancelled)
            MaterialTheme{
                TelegramBatchControls(snapshot,null,Color.Cyan,canRetry=true,
                    onCancel={active=false},onRetry={count.incrementAndGet();active=true})
            }
        }
        val controls=rule.onNodeWithTag("telegram.batch.controls")
        val initial=controls.getUnclippedBoundsInRoot()
        rule.onNodeWithTag("telegram.batch.cancel").performClick()
        rule.onNodeWithTag("telegram.batch.cancel").assertDoesNotExist()
        rule.onNodeWithTag("telegram.batch.retry").performClick()
        rule.onNodeWithTag("telegram.batch.cancel").assertExists()
        assertEquals(initial,controls.getUnclippedBoundsInRoot())
        assertEquals(1,count.get())
    }
}
