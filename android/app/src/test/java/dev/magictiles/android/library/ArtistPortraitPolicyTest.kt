package dev.magictiles.android.library

import org.junit.Assert.*
import org.junit.Test

class ArtistPortraitPolicyTest {
    @Test fun onlyPermitsWikimediaThumbnailsWithNoCredentialsOrRedirection() {
        val prefix="https://upload.wikimedia.org"
        val file="/wikipedia/commons/thumb/a/a0/Generated_Example.jpg/450px-Generated_Example.jpg"
        assertEquals(prefix+file,ArtistCatalog.trustedArtistPortrait(prefix+file)?.toASCIIString())
        assertNull(ArtistCatalog.trustedArtistPortrait("http://upload.wikimedia.org"+file))
        assertNull(ArtistCatalog.trustedArtistPortrait("https://uploads.example.invalid"+file))
        assertNull(ArtistCatalog.trustedArtistPortrait("https://upload.wikimedia.org.example.invalid"+file))
        assertNull(ArtistCatalog.trustedArtistPortrait("https://user@upload.wikimedia.org"+file))
        assertNull(ArtistCatalog.trustedArtistPortrait("https://upload.wikimedia.org:8443"+file))
        assertNull(ArtistCatalog.trustedArtistPortrait(prefix+"/redirect.jpg"))
        assertNull(ArtistCatalog.trustedArtistPortrait(prefix+file+"?download=1"))
    }
}
