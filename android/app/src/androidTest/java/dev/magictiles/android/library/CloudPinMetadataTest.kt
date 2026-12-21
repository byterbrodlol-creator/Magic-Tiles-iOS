package dev.magictiles.android.library

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.model.Track
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.util.UUID

@RunWith(AndroidJUnit4::class) class CloudPinMetadataTest {
    @Test fun changingACloudLocatorDoesNotResetAnyTrackEdits()=runBlocking{
        val ctx=InstrumentationRegistry.getInstrumentation().targetContext
        val store=LibraryStore.get(ctx)
        val id="cloud-"+UUID.randomUUID()
        val remote="content://fixture.invalid/document/"+id
        val app="content://${ctx.packageName}.cloud/track/"+id
        val cover="content://fixture.invalid/cover/"+id
        val original=Track(id,"Edited title","Edited artist","Edited album",remote,4000,cover,"Edited genre",2043)
        var playlist:Long?=null
        try {
            store.upsert(listOf(original))
            store.setLyrics(id,"[00:02.00]Verifiable old lyrics")
            store.setFavorite(id,true)
            store.setOrigin(id,"Cloud","Fixture origin")
            playlist=store.savePlaylist("Synthetic Cloud Pin",listOf(id))
            assertFalse(store.rebindCloudLocator(id,"content://fixture.invalid/stale/"+id,app))
            assertEquals(original,store.findTrack(id))
            assertTrue(store.rebindCloudLocator(id,remote,app))
            assertEquals(original.copy(uri=app),store.findTrack(id))
            assertTrue(store.rebindCloudLocator(id,app,remote))
            assertEquals(original,store.findTrack(id))
            assertEquals("[00:02.00]Verifiable old lyrics",store.lyrics(id))
            assertTrue(id in store.observeFavorites().first())
            assertEquals("Fixture origin",store.origin(id)?.credit)
            assertEquals(listOf(id),store.observePlaylists().first().single{it.id==playlist}.trackIds)
        }finally{playlist?.let{store.deletePlaylist(it)};store.forgetMetadata(id)}
    }
}
