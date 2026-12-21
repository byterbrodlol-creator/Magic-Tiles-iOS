package dev.magictiles.android.library

import android.content.ContextWrapper
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.settings.HistoryStore
import dev.magictiles.android.settings.ListenTimeline
import dev.magictiles.android.settings.Slice
import dev.magictiles.android.settings.SongSnapshot
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.UUID

@RunWith(AndroidJUnit4::class) class LibraryRecentHistoryTest{
    @Test fun onlyActualPlayedStartsAndResumesBecomeRecent()=runBlocking{
        val context=InstrumentationRegistry.getInstrumentation().targetContext
        val directory=File(context.cacheDir,"listening-fixture-"+UUID.randomUUID()).also{check(it.mkdirs())}
        val isolated=object:ContextWrapper(context){override fun getNoBackupFilesDir():File=directory}
        val store=HistoryStore(isolated)
        val start=1_800_000_000_000L
        fun timeline(id:String,label:String)=ListenTimeline(SongSnapshot(id,label,"Synthetic Artist","Record",60.0),start)
        fun event(kind:String,offset:Long,sequence:Int=0)=Slice(sequence,kind,start+offset,(start/86_400_000),8,"UTC",0,0.0,0.0,0.0,0.0)
        suspend fun append(t:ListenTimeline,vararg values:Slice){
            val before=store.version.value
            store.write(t,values.toList(),store.generation.get())
            withTimeout(5_000){store.version.first{it>before}}
        }
        try{
            val a=timeline("private:fixture-a","Original title")
            val b=timeline("private:fixture-b","Second title")
            val ignored=timeline("private:ignored","Only selected")
            append(a,event("start",100))
            append(b,event("start",200))
            append(ignored,event("selection",250),event("seek",260,1))
            assertEquals(listOf("private:fixture-b","private:fixture-a"),store.recentLibraryFingerprints())
            val before=store.recentRevision.value
            append(a,event("resume",300,1))
            assertTrue(store.recentRevision.value>before)
            assertEquals(listOf("private:fixture-a","private:fixture-b"),store.recentLibraryFingerprints())
            append(timeline("private:fixture-a","Renamed title"),event("start",400))
            assertEquals(listOf("private:fixture-a","private:fixture-b"),store.recentLibraryFingerprints())
        }finally{
            // The archive API closes the temporary SQLite DB before the scratch files are removed.
            store.export(ByteArrayOutputStream())
            directory.deleteRecursively()
        }
    }
}
