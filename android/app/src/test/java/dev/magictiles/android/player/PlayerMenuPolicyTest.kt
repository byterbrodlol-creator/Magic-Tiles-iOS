package dev.magictiles.android.player

import org.junit.Assert.*
import org.junit.Test

class PlayerMenuPolicyTest {
    @Test fun appleLocalMenusUseNativeOrderAndShuffleOnlyWhenTwoTracksRemain(){
        val expected=listOf(PlayerMenuItem.Mix,PlayerMenuItem.Fade,PlayerMenuItem.Playlist,PlayerMenuItem.Favorite,
            PlayerMenuItem.Edit,PlayerMenuItem.Library,PlayerMenuItem.Settings)
        val one=applePlayerActions(1,true,true,false,true,true)
        val two=applePlayerActions(2,true,true,false,true,true)
        assertEquals(expected,one.map{it.action})
        assertEquals(expected,two.map{it.action})
        assertFalse(one.single{it.action==PlayerMenuItem.Mix}.enabled)
        assertTrue(two.all{it.enabled})
    }
    @Test fun temporaryAudioDoesNotOfferPersistentMutationOrLocalCrossfade(){
        assertEquals(listOf(PlayerMenuItem.Library,PlayerMenuItem.Settings),
            applePlayerActions(3,canEdit=true,canFade=true,temporary=true,hasLibrary=true,hasSettings=true).map{it.action})
    }
    @Test fun onlyVerifiedWavePreviewAddsFavoriteWithoutPermittingOtherMutations(){
        val entries=applePlayerActions(4,canEdit=true,canFade=true,temporary=true,
            hasLibrary=true,hasSettings=true,verifiedWave=true)
        assertEquals(listOf(PlayerMenuItem.Favorite,PlayerMenuItem.Library,PlayerMenuItem.Settings),entries.map{it.action})
    }
    @Test fun missingLibraryEntryCannotAdvertiseEditPlaylistOrFavorite(){
        val result=applePlayerActions(1,canEdit=false,canFade=false,temporary=false,hasLibrary=true,hasSettings=false)
        assertEquals(listOf(PlayerMenuItem.Mix,PlayerMenuItem.Library),result.map{it.action})
    }
}
