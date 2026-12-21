package dev.magictiles.android.library

import dev.magictiles.android.model.Track
import org.junit.Assert.*
import org.junit.Test

class LibraryProjectionTest {
    private val one=Track(id="a",title="Ocean",artist="Blue",album="Dark",uri="file:///one",durationMs=5700)
    private val two=Track(id="b",title="Water",artist="Blue",album="Dark",uri="file:///two",durationMs=4500)
    private val three=Track(id="c",title="New",artist="Other",album="Dark",uri="file:///three",durationMs=8500)
    @Test fun recentGridUsesOrderedImportedAlbumRatherThanLastDownloadedSong(){
        val playlist=LibraryPlaylist(6,"Manually created",listOf("b","c"))
        val album=LibraryPlaylist(9,"Artist record",listOf("a","b"),sourceKey="spotify:album:123")
        val date=mapOf("a" to 3L,"b" to 8L,"c" to 5L)
        val rows=groupedAlbums(listOf(one,two,three),listOf(playlist,album),date)
        assertEquals(listOf("Artist record","Dark"),rows.map{it.title});assertEquals(one,rows.first().representative);assertEquals(9L,rows.first().playlistId)
        assertEquals(three,rows.last().representative)
    }
    @Test fun searchSortReverseAndQueueAreIndependent(){
        val all=listOf(two,three,one)
        assertEquals(listOf(two,one),projectTracks(all," bLue ",TrackSort.Queue,true,emptyMap()))
        assertEquals(listOf(three,one,two),projectTracks(all,"dark",TrackSort.Duration,true,emptyMap()))
        assertEquals(all,projectTracks(all,"",TrackSort.Queue,false,emptyMap()))
        assertEquals(listOf(one,two,three),projectTracks(all,"",TrackSort.Added,false,mapOf("a" to 2L,"b" to 4L,"c" to 6L)))
    }
    @Test fun unknownAlbumIsNotCollapsedAcrossDifferentSingles(){
        val singles=listOf(one.copy(album=""),two.copy(album=""))
        assertEquals(2,groupedAlbums(singles,emptyList(),emptyMap()).size)
    }
    @Test fun promoStoreLinksStayBoundToMatchingRecording(){
        assertNotNull(ArtistCatalog.storeURL("https://music.apple.com/album/1?i=123",123))
        assertNull(ArtistCatalog.storeURL("https://music.apple.com/album/1?i=124",123))
        assertNull(ArtistCatalog.storeURL("https://music.apple.com.evil.example/album/1?i=123",123))
        assertNull(ArtistCatalog.storeURL("https://guest@music.apple.com/album/1?i=123",123))
    }
}
