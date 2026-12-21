package dev.magictiles.android.sources

import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import dev.magictiles.android.settings.tr
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import java.util.concurrent.atomic.AtomicReference

class CloudRestoreMenuUiTest {
    @get:Rule val rule=createComposeRule()
    @Test fun aRestoreSourceIsChosenWithoutGrantingWritesOrLookingUpAnAccount(){
        val fixture=CloudSlot("fake-id","Offline fixture source","Files","content://unused.invalid/tree/0","")
        val chosen=AtomicReference<CloudSlot>()
        val exportText=AtomicReference<String>()
        val importText=AtomicReference<String>()
        rule.setContent{
            MaterialTheme{
                exportText.set(tr("Cloud export"))
                importText.set(tr("Cloud import"))
                BackupPanel(restoreOnly=true,sources=listOf(fixture),onRemote=chosen::set)
            }
        }
        rule.onNodeWithText(exportText.get()).assertDoesNotExist()
        rule.onNodeWithText(importText.get()).assertExists()
        rule.onNodeWithText(fixture.name).performScrollTo().performClick()
        assertEquals(fixture,chosen.get())
    }
}
