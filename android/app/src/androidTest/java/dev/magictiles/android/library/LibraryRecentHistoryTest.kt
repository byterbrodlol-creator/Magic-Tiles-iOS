package dev.magictiles.android.library

import android.content.ContextWrapper
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.settings.HistoryStore
import dev.magictiles.android.settings.ListenTimeline
import dev.magictiles.android.settings.Moment
import dev.magictiles.android.settings.SongSnapshot
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.ByteArrayOutputStream
import java.io.File
import java.time.ZoneOffset
import java.util.UUID

@RunWith(AndroidJUnit4::class) class LibraryRecentHistoryTest{
    @Test fun onlyActualPlayedStartsAndResumesBecomeRecent()=runBlocking{
        val context=InstrumentationRegistry.getInstrumentation().targetContext
        val directory=File(context.cacheDir,"listening-fixture-"+UUID.randomUUID()).also{check(it.mkdirs())}
        val isolated=object:ContextWrapper(context){override fun getNoBackupFilesDir():File=directory}
        val store=HistoryStore(isolated)
        val start=1_800_000_000_000L
        fun timeline(id:String,label:String)=ListenTimeline(SongSnapshot(id,label,"Synthetic Artist","Record",60.0),start)
        suspend fun append(t:ListenTimeline,kind:String,offset:Long){
            // Use the real playback timeline: an event starts at sequence 1 (the SQLite schema rejects 0).
            val rows=t.observe(kind,Moment(0,start+offset,offset,ZoneOffset.UTC))
            check(rows.isNotEmpty()) { "Timeline did not emit $kind" }
            val before=store.version.value
            store.write(t,rows,store.generation.get())
            assertNotNull("History did not commit $kind for ${t.media.title}",
                withTimeoutOrNull(5_000){store.version.first{it>before}})
        }
        try{
            val a=timeline("private:fixture-a","Original title")
            val b=timeline("private:fixture-b","Second title")
            val ignored=timeline("private:ignored","Only selected")
            append(a,"start",100)
            append(b,"start",200)
            append(ignored,"selection",250)
            append(ignored,"seek",260)
            append(a,"pause",280)
            assertEquals(listOf("private:fixture-b","private:fixture-a"),store.recentLibraryFingerprints())
            val before=store.recentRevision.value
            append(a,"resume",300)
            assertTrue(store.recentRevision.value>before)
            assertEquals(listOf("private:fixture-a","private:fixture-b"),store.recentLibraryFingerprints())
            append(timeline("private:fixture-a","Renamed title"),"start",400)
            assertEquals(listOf("private:fixture-a","private:fixture-b"),store.recentLibraryFingerprints())
        }finally{
            // The archive API closes the temporary SQLite DB before the scratch files are removed.
            store.export(ByteArrayOutputStream())
            directory.deleteRecursively()
        }
    }
}
