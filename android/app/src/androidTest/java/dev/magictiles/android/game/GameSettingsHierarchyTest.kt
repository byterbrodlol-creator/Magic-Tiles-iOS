package dev.magictiles.android.game

import androidx.compose.foundation.layout.*
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.library.LibraryPlaylist
import dev.magictiles.android.model.Track
import dev.magictiles.android.settings.MagicStrings
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Real Compose hierarchy with synthetic callbacks; no display rate mutation, provider traffic or library writes. */
@RunWith(AndroidJUnit4::class)
class GameSettingsHierarchyTest {
    @get:Rule val compose=createComposeRule()
    private fun l(key:String)=MagicStrings.translate(InstrumentationRegistry.getInstrumentation().targetContext,key)

    @Test fun rootHasNativeCategoriesAndPreservesLegacyNavigationAndScroll(){
        var page by mutableStateOf(GameSettingsPage.Home)
        var spectrum by mutableStateOf(true)
        var opens=0
        compose.setContent {
            GameSettingsNavigation(page,spectrum,Color.Black,Color.Cyan,"Adaptive",open={page=it},openLibrary={opens++},reduced=true){
                Text("fixture "+it.name)
            }
        }
        compose.onNodeWithContentDescription(l("Library")).performScrollTo().performClick()
        compose.runOnIdle{assertEquals(1,opens);assertEquals(GameSettingsPage.Home,page)}
        for(route in listOf(GameSettingsPage.Performance,GameSettingsPage.Cloud,GameSettingsPage.Help)){
            compose.onNodeWithContentDescription(l(route.title)).performScrollTo().performClick()
            compose.onNodeWithText("fixture "+route.name).assertIsDisplayed()
            // Cloud/Help own their production back stack; use the fixture instead of provider data.
            if(route in listOf(GameSettingsPage.Cloud,GameSettingsPage.Help))compose.runOnIdle{page=GameSettingsPage.Home}
            else compose.onNodeWithContentDescription(l("Back")).performClick()
            compose.onNodeWithContentDescription(l(route.title)).assertIsDisplayed()
        }
        compose.runOnIdle{spectrum=false}
        compose.onNodeWithContentDescription(l("Performance")).performScrollTo().performClick()
        compose.onNodeWithText("fixture Performance").assertIsDisplayed()
        compose.onNodeWithContentDescription(l("Back")).performClick()
        compose.onNodeWithTag("game.settings.Home").assertIsDisplayed()
    }

    @Test fun languagePickerAndFpsSelectionUseActualCallbacks(){
        var page by mutableStateOf(GameSettingsPage.Home)
        var language by mutableStateOf("system")
        var frames by mutableIntStateOf(0)
        compose.setContent {
            GameSettingsNavigation(page,true,Color.Black,Color.Cyan,"Adaptive",open={page=it},
                fps=frames,language=language,onLanguage={language=it},reduced=true){
                GameSettingsPerformance(frames,Color.Cyan,true){frames=it}
            }
        }
        compose.onNodeWithTag("game.settings.language").performScrollTo().performClick()
        compose.onNodeWithTag("game.settings.language.system").assertIsSelected()
        compose.onNodeWithTag("game.settings.language.ru").performClick()
        compose.onNodeWithTag("game.settings.language").assert(
            SemanticsMatcher.expectValue(SemanticsProperties.StateDescription,l("Русский")))
        compose.onNodeWithContentDescription(l("Performance")).performScrollTo().performClick()
        compose.onNodeWithText(l("120 FPS")).performClick().assertIsSelected()
        compose.runOnIdle{assertEquals("ru",language);assertEquals(120,frames)}
        compose.onNodeWithContentDescription(l("Back")).performClick()
        compose.onNodeWithText(l("%lld FPS").replace("%lld","120")).assertIsDisplayed()
    }

    @Test fun leadingEdgeDragReturnsButInteriorSwipeDoesNotChangeRoute(){
        var page by mutableStateOf(GameSettingsPage.Home)
        compose.setContent {
            Box(Modifier.fillMaxSize()){
                GameSettingsNavigation(page,true,Color.Black,Color.Cyan,"Adaptive",open={page=it}){Text("fixture "+it.name)}
            }
        }
        compose.onNodeWithContentDescription(l("Appearance")).performClick()
        val destination=compose.onNodeWithTag("game.settings.Appearance")
        destination.performTouchInput{
            swipe(Offset(width*.2f,centerY),Offset(width*.8f,centerY),durationMillis=400L)
        }
        compose.runOnIdle{assertEquals(GameSettingsPage.Appearance,page)}
        destination.performTouchInput{
            swipe(Offset(5f,centerY),Offset(width*.74f,centerY),durationMillis=400L)
        }
        compose.runOnIdle{assertEquals(GameSettingsPage.Home,page)}
        compose.onNodeWithContentDescription(l("Appearance")).assertIsDisplayed()
    }

    @Test fun playlistCreateMembershipAndConfirmedDeleteNeverDeleteTracks(){
        var lists by mutableStateOf(emptyList<LibraryPlaylist>())
        val tracks=listOf(Track("fixture-a","Fixture A","Test Artist","Test album","content://fixture.invalid/a"))
        val palette=GameLooks.resolve("Classic",emptyList())
        var removed=0
        compose.setContent {
            GamePlaylistSheet(lists,tracks,palette,true,add={name->
                lists=listOf(LibraryPlaylist(7L,name,emptyList()));7L
            },setTrack={id,track,include->
                lists=lists.map{if(it.id==id)it.copy(trackIds=if(include)listOf(track) else emptyList())else it}
            },delete={id->removed++;lists=lists.filterNot{it.id==id}},close={},reduced=true)
        }
        compose.onNodeWithContentDescription(l("CREATE PLAYLIST")).assertIsNotEnabled()
        compose.onNodeWithTag("game.playlists.name").performTextInput("Synthetic mix")
        compose.onNodeWithContentDescription(l("CREATE PLAYLIST")).performClick()
        compose.onNodeWithContentDescription("Fixture A").performScrollTo().performClick().assertIsSelected()
        compose.runOnIdle{assertEquals(listOf("fixture-a"),lists.single().trackIds)}
        compose.onNodeWithContentDescription(l("DONE")).performScrollTo().performClick()
        compose.onNodeWithContentDescription(l("Delete")+" Synthetic mix").performScrollTo().performClick()
        compose.onNodeWithContentDescription(l("Cancel")).performClick()
        compose.runOnIdle{assertEquals(0,removed)}
        compose.onNodeWithContentDescription(l("Delete")+" Synthetic mix").performClick()
        compose.onNodeWithContentDescription(l("Delete")).performClick()
        compose.runOnIdle{assertTrue(lists.isEmpty());assertEquals(1,removed);assertEquals("fixture-a",tracks.single().id)}
    }
}
