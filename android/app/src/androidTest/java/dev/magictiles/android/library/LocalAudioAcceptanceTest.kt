package dev.magictiles.android.library

import android.graphics.BitmapFactory
import android.net.Uri
import androidx.core.content.FileProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.player.LyricTimeline
import dev.magictiles.android.player.readLyrics
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.UUID

/** Uses the same ContentResolver boundary as the SAF picker; no network or private media. */
@RunWith(AndroidJUnit4::class) class LocalAudioAcceptanceTest{
    private val instrumentation get()=InstrumentationRegistry.getInstrumentation()
    private val context get()=instrumentation.targetContext
    private fun asset(name:String)=instrumentation.context.assets.open("library/"+name).use{it.readBytes()}
    private fun sourceDir()=File(context.cacheDir,"weekly-posters/library-fixture-"+UUID.randomUUID()).also{check(it.mkdirs())}
    private fun uri(file:File)=FileProvider.getUriForFile(context,context.packageName+".weeklyposters",file)

    @Test fun taggedPrivateCopyRetainsEmbeddedCoverLyricsAndEditedTimelineWhenRepaired()=runBlocking{
        val dir=sourceDir()
        val mp3=asset("tagged-signal.mp3")
        val source=File(dir,"not-the-tagged-title.mp3").apply{writeBytes(mp3)}
        val duplicate=File(dir,"identical-second-copy.mp3").apply{writeBytes(mp3)}
        val lrc=File(dir,"chosen.lyrics.lrc").apply{writeBytes(asset("edited.lyrics.lrc"))}
        val store=LibraryStore.get(context)
        var id:String?=null
        var playlist:Long?=null
        try{
            val imported=store.importFile(uri(source))
            id=imported.id
            assertEquals("Blue Signal",imported.title)
            assertEquals("Fixture Artist",imported.artist)
            assertEquals("Fixture Record",imported.album)
            assertTrue("Unexpected duration: ${imported.durationMs}",imported.durationMs in 1100L..1400L)
            val copy=File(requireNotNull(Uri.parse(imported.uri).path))
            assertEquals(mediaFolder(context).canonicalFile,copy.canonicalFile.parentFile)
            assertArrayEquals(mp3,copy.readBytes())
            val cover=File(requireNotNull(Uri.parse(requireNotNull(imported.artworkUri)).path))
            assertEquals(mediaFolder(context).canonicalFile,cover.canonicalFile.parentFile)
            val bitmap=requireNotNull(BitmapFactory.decodeFile(cover.path))
            try{assertEquals(24,bitmap.width);assertEquals(24,bitmap.height)}finally{bitmap.recycle()}
            val embedded="[00:00.15]Первый\n[00:00.75]Lumière"
            assertEquals(embedded,store.lyrics(imported.id))
            assertEquals(embedded,readLyrics(context,imported))
            assertEquals(listOf(150L,750L),LyricTimeline.parse(embedded).map{it.at})
            assertEquals(embedded,localLyricFallback(context,imported))
            val userLyrics=MetadataLookup.importText(context,uri(lrc))
            assertEquals("[00:00.10]Новая\n[00:00.90]Sound",userLyrics)
            store.edit(imported.id,"Edited title","Edited artist","Edited album","Edited genre",2043,userLyrics)
            store.setFavorite(imported.id,true)
            playlist=store.savePlaylist("Fixture "+UUID.randomUUID(),listOf(imported.id))
            assertTrue(source.delete())
            assertArrayEquals(mp3,copy.readBytes())
            assertEquals("Edited title",store.importFile(uri(duplicate)).title)
            assertEquals(1,store.observeTracks().first().count{it.id==imported.id})
            // Simulate the app-owned copy going missing. Retry identical bytes without losing user data.
            assertTrue(copy.delete())
            assertTrue(cover.delete())
            val repaired=store.importFile(uri(duplicate))
            assertEquals(imported.id,repaired.id)
            assertEquals("Edited title",repaired.title)
            assertEquals("Edited artist",repaired.artist)
            assertEquals("Edited album",repaired.album)
            assertEquals(2043,repaired.year)
            assertArrayEquals(mp3,File(requireNotNull(Uri.parse(repaired.uri).path)).readBytes())
            assertTrue(File(requireNotNull(Uri.parse(requireNotNull(repaired.artworkUri)).path)).isFile)
            assertEquals(userLyrics,store.observeLyrics(repaired.id).first())
            assertEquals(userLyrics,readLyrics(context,repaired))
            assertEquals(listOf(100L,900L),LyricTimeline.parse(userLyrics).map{it.at})
            assertTrue(repaired.id in store.observeFavorites().first())
            assertEquals(listOf(repaired.id),store.observePlaylists().first().single{it.id==playlist}.trackIds)
            store.deleteTrack(repaired.id)
            assertTrue("An external copy must not be deleted with the library item",duplicate.isFile)
            assertFalse(copy.exists())
            assertFalse(cover.exists())
        }finally{
            playlist?.let{store.deletePlaylist(it)}
            id?.let{store.deleteTrack(it)}
            dir.deleteRecursively()
        }
    }

    @Test fun unreadableEmptyAndCorruptDocumentsLeaveNoRowsOrStagedBytes()=runBlocking{
        val dir=sourceDir()
        try{
            val missing=File(dir,"no-document.mp3")
            val empty=File(dir,"empty.mp3").apply{createNewFile()}
            val corrupt=File(dir,"not-music.mp3").apply{writeText("This is an original fixture, not an audio container.")}
            val store=LibraryStore.get(context)
            val beforeTracks=store.observeTracks().first()
            val beforeFiles=mediaFolder(context).list()?.toSet().orEmpty()
            for(bad in listOf(missing,empty,corrupt)){
                val result=runCatching{store.importFile(uri(bad))}
                assertTrue("Unexpectedly imported ${bad.name}",result.isFailure)
                assertEquals(beforeTracks,store.observeTracks().first())
                assertEquals(beforeFiles,mediaFolder(context).list()?.toSet().orEmpty())
            }
            assertEquals("This is an original fixture, not an audio container.",corrupt.readText())
            assertTrue(empty.isFile)
        }finally{dir.deleteRecursively()}
    }
}
