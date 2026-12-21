package dev.magictiles.android.library

import org.junit.Assert.*
import org.junit.Test

class ArtistActionsTest{
    @Test fun matchingLocalSongPlaysWithoutRequestingAnotherImport(){
        assertEquals(ArtistActions(true,false,false,true),artistActions(hasLocal=true,hasPreview=true,hasStore=true,album=false))
    }
    @Test fun unavailableRecordingHasOnlyActuallyAvailablePreviewAndOfficialLink(){
        assertEquals(ArtistActions(false,false,true,false),artistActions(hasLocal=false,hasPreview=false,hasStore=false,album=false))
        assertEquals(ArtistActions(false,true,true,true),artistActions(hasLocal=false,hasPreview=true,hasStore=true,album=false))
    }
    @Test fun albumShowsSeparatePreviewAndDownloadButNoExternalStoreLink(){
        assertEquals(ArtistActions(false,true,true,false),artistActions(hasLocal=true,hasPreview=true,hasStore=true,album=true))
        assertEquals(ArtistActions(false,false,true,false),artistActions(hasLocal=false,hasPreview=false,hasStore=true,album=true))
    }
}
