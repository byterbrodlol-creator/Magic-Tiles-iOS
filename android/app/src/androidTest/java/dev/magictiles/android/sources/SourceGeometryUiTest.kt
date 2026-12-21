package dev.magictiles.android.sources

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance
import dev.magictiles.android.sources.online.*
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Rule
import org.junit.Test

class SourceGeometryUiTest {
    @get:Rule val rule=createComposeRule()
    private val never="https://unused.invalid/".toHttpUrl()
    private val release=ArchiveRelease("fixture","Fixture album","Fixture artist",never,never)
    @Test fun providerAndArchiveUseNativeSizesAndOnlyOfferPermittedActions(){
        rule.setContent{
            MaterialTheme {
                CompositionLocalProvider(LocalAppearance provides Appearance.Spectrum){
                    Column {
                        OnlineProviderTile("Archive","Catalog",SourceGlyph.RECORD,true,Color.Cyan,
                            Modifier.fillMaxWidth().testTag("fixture.provider")){}
                        ArchiveReleaseRow(release,true,loadArtwork=false){}
                        OnlineRecordingRow(CatalogTrack(PublicCatalog.ARCHIVE,"a","Allowed track","Artist","Fixture album",81.0,
                            CatalogRights(true,true),never,"allowed.mp3"),
                            Color.Cyan,false,{},{},{})
                        OnlineRecordingRow(CatalogTrack(PublicCatalog.ARCHIVE,"b","Unverified track","Artist","Fixture album",81.0,
                            CatalogRights(false,false),null,"restricted.mp3"),
                            Color.Cyan,false,{},{},{})
                    }
                }
            }
        }
        rule.onNodeWithTag("fixture.provider").assertHeightIsEqualTo(55.dp)
        rule.onNodeWithTag("sources.archive.release",true).assertHeightIsEqualTo(56.dp)
        rule.onNodeWithTag("sources.archive.art",true).assertHeightIsEqualTo(37.dp).assertWidthIsEqualTo(37.dp)
        rule.onAllNodesWithTag("sources.archive.recording",true).assertCountEquals(2)
        rule.onNodeWithTag("sources.archive.play",true).assertHeightIsEqualTo(44.dp).assertWidthIsEqualTo(44.dp)
        rule.onNodeWithTag("sources.archive.save",true).assertHeightIsEqualTo(44.dp).assertWidthIsEqualTo(44.dp)
    }

    @Test fun telegramArtworkDoesNotGrowOrShrinkBetweenAuthorizationPhases(){
        rule.setContent{
            MaterialTheme {Column { TelegramConnectionArt("Setup");TelegramConnectionArt("Password") }}
        }
        val arts=rule.onAllNodesWithTag("telegram.connection.art",true).assertCountEquals(2)
        arts[0].assertHeightIsEqualTo(124.dp)
        arts[1].assertHeightIsEqualTo(124.dp)
    }
    @Test fun nativeArchiveImportShowsDistinctActionsAndReturnsTheChosenDestination(){
        val selected=java.util.concurrent.atomic.AtomicReference<CatalogImportPlacement>()
        rule.setContent{
            MaterialTheme {
                CatalogImportChoices(CatalogTrack(PublicCatalog.ARCHIVE,"a","Allowed track","Artist","Album",81.0,
                    CatalogRights(true,true),never,"allowed.mp3"),canQueue=true,onOpen={},onDismiss={},onChoice=selected::set)
            }
        }
        rule.onNodeWithTag("sources.import.Library").assertExists()
        rule.onNodeWithTag("sources.import.Queue").assertExists()
        rule.onNodeWithTag("sources.import.Next").performClick()
        org.junit.Assert.assertEquals(CatalogImportPlacement.Next,selected.get())
    }

}
