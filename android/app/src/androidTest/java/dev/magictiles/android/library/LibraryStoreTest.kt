package dev.magictiles.android.library

import android.net.Uri
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.model.Track
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID

@RunWith(AndroidJUnit4::class) class LibraryStoreTest {
    private val context get()=InstrumentationRegistry.getInstrumentation().targetContext
    @Test fun collectionsDeduplicateDoNotStealManualListAndFoldersReparent()=runBlocking{
        val store=LibraryStore.get(context)
        val seed=UUID.randomUUID().toString()
        val a=Track(seed+"a","Flare","Singer","Record","https://example.invalid/a")
        val b=a.copy(id=seed+"b",title="Encore",uri="https://example.invalid/b")
        val local=store.savePlaylist(seed,emptyList())
        val folder=store.newFolder(seed,null); val child=store.newFolder(seed,folder)
        var imported:Long?=null
        try {
            store.upsert(listOf(a,b))
            store.addToPlaylist(local,listOf(a.id))
            imported=store.upsertCollection("telegram:album:"+seed,seed,listOf(b.id,a.id))
            assertEquals(imported,store.upsertCollection("telegram:album:"+seed,seed,listOf(a.id,a.id)).let{it as Long?})
            store.movePlaylist(local,child);store.deleteFolder(folder)
            assertNull(store.observeFolders().first().first{it.id==child}.parentId)
            val snapshot=store.observePlaylists().first()
            assertEquals(listOf(a.id,b.id),snapshot.first{it.id==imported}.trackIds)
            assertEquals(listOf(a.id),snapshot.first{it.id==local}.trackIds)
            assertEquals(child,snapshot.first{it.id==local}.folderId)
            val card=groupedAlbums(listOf(a,b),snapshot,emptyMap())
            assertEquals(1,card.size);assertEquals(imported,card.first().playlistId)
            store.toggleFavorite(a.id);store.edit(a.id,"Edited","Singer","Record","Pop",2025,"My lyrics")
            assertEquals("Edited",store.findTrack(a.id)?.title);assertTrue(a.id in store.observeFavorites().first());assertEquals("My lyrics",store.lyrics(a.id))
            store.deleteTrack(a.id); assertEquals(listOf(b.id),store.observePlaylists().first().first{it.id==imported}.trackIds)
        }finally{store.deletePlaylist(local);imported?.let{store.deletePlaylist(it)};store.deleteFolder(child);store.deleteFolder(folder);store.deleteTrack(a.id);store.deleteTrack(b.id)}
    }
    @Test fun privateCopyOfActualAudioDeduplicatesAndSurvivesSourceLoss()=runBlocking{
        val store=LibraryStore.get(context);val source=File(context.cacheDir,UUID.randomUUID().toString()+".wav")
        val samples=ShortArray(8000){if(it%10==0)1 else 0}
        val buf=ByteBuffer.allocate(44+samples.size*2).order(ByteOrder.LITTLE_ENDIAN)
        fun str(value:String){buf.put(value.toByteArray(Charsets.US_ASCII))}
        str("RIFF");buf.putInt(36+samples.size*2);str("WAVE");str("fmt ");buf.putInt(16);buf.putShort(1);buf.putShort(1);buf.putInt(8000);buf.putInt(16000)
        buf.putShort(2);buf.putShort(16);str("data");buf.putInt(samples.size*2);samples.forEach{buf.putShort(it)}
        source.writeBytes(buf.array())
        var id:String?=null
        try {
            val t=store.importFile(Uri.fromFile(source),"Local fixture.wav");id=t.id;assertEquals("Local fixture",t.title);assertTrue(t.durationMs in 900L..1100L)
            assertEquals(t.id,store.importFile(Uri.fromFile(source)).id)
            val copy=File(Uri.parse(t.uri).path!!);assertNotEquals(source,copy);assertArrayEquals(source.readBytes(),copy.readBytes())
            assertTrue(source.delete());assertTrue(copy.isFile);store.deleteTrack(t.id);assertFalse(copy.exists())
        }finally{source.delete();id?.let{store.deleteTrack(it)}}
    }
}
