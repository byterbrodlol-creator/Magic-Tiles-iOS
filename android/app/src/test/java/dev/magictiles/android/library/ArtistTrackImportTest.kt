package dev.magictiles.android.library

import org.junit.Assert.*
import org.junit.Test

class ArtistTrackImportTest {
    private val source=ArtistSong(1L,42L,"Blue Night","Café Noir","A Record",null,null,200_000L)
    @Test fun exactAudioIsMatchedWithoutDroppingVersionOrArtist() {
        assertTrue(artistAudioMatches(source,"blue night","Cafe Noir",201_000))
        assertTrue(artistAudioMatches(source,"blue night","Cafe Noir",null)) // suggestion only; incoming audio must supply duration
        assertFalse(artistAudioMatches(source,"blue night (live)","Cafe Noir",201_000))
        assertFalse(artistAudioMatches(source,"blue night","Another Artist",201_000))
        assertFalse(artistAudioMatches(source,"blue night","Cafe Noir",213_000))
        assertFalse(artistAudioMatches(source,"blue night","Cafe Noir",0))
    }
}
