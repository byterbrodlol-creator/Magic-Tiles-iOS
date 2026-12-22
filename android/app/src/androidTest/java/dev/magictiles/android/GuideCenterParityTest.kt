package dev.magictiles.android
import androidx.compose.runtime.*
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class GuideCenterParityTest{
    @get:Rule val rule=createComposeRule()
    @Test fun disclosuresRememberIndependentCountsAndReplayOnlySelectedModule(){
        val seen=mutableStateOf("audio");val tips=mutableStateOf(false);var replayed=0;var closed=0
        rule.setContent{GuideCenterContent(true,Color.Cyan,true,seen.value,tips.value,{seen.value=it},{tips.value=it},{closed++},{replayed++})}
        fun tag(id:String)=rule.onNodeWithTag("guide."+id,useUnmergedTree=true)
        tag("count.advanced").assertTextEquals("1/5")
        tag("group.profile").performScrollTo().performClick();tag("mark.friends").performScrollTo().performClick().assertIsSelected()
        tag("count.profile").assertTextEquals("1/3")
        tag("group.advanced").performScrollTo().performClick()
        tag("mark.friends").assertExists()
        tag("replay.profile").performScrollTo().performClick()
        tag("count.profile").assertTextEquals("0/3");tag("count.advanced").assertTextEquals("1/5")
        rule.runOnIdle{assertEquals("audio",seen.value);assertTrue(tips.value);assertEquals(0,replayed)}
        tag("replaySetup").performScrollTo().performClick()
        tag("back").performClick();rule.runOnIdle{assertEquals(1,replayed);assertEquals(1,closed)}
    }
}
