package dev.magictiles.android.library

import androidx.compose.foundation.layout.Column
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import dev.magictiles.android.model.Track
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class) class ArtistActionsUiTest{
    @get:Rule val compose=createComposeRule()
    @Test fun localPlayAndPromotionalPreviewUseSeparateCallbacksWithoutProviders(){
        val selected=ArtistSong(1,2,"Fixture song","Fixture artist","Record",null,null)
        var plays=0; var downloads=0; var previews=0
        compose.setContent {
            Column{
                ArtistCatalogActionRow(selected,Track("local","Fixture song","Fixture artist",uri="file:///not-opened"),
                    play={plays++},download={downloads++},preview={previews++},openStore={error("No store link")})
                ArtistCatalogActionRow(selected.copy(sample="https://example.invalid/not-opened"),null,album=true,
                    transferInProgress=true,play={error("No local recording")},download={downloads++},
                    preview={previews++},openStore={error("No store link")})
            }
        }
        compose.onNodeWithTag("artist-local-play").performClick()
        compose.onNodeWithTag("artist-preview").performClick()
        compose.onNodeWithTag("artist-song-download").assertIsNotEnabled()
        compose.runOnIdle{assertEquals(1,plays);assertEquals(1,previews);assertEquals(0,downloads)}
    }
}
