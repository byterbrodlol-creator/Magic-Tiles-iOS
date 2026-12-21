package dev.magictiles.android.settings
import android.content.ContextWrapper
import android.database.sqlite.SQLiteDatabase
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.*
import java.security.MessageDigest
import java.time.*
import java.util.UUID
import java.util.zip.CRC32
import java.util.zip.ZipInputStream
import kotlinx.coroutines.runBlocking
import org.junit.*
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class) class HistoryInteropTest {
    /**
     * Create an EMPTY iOS-format v3 snapshot at runtime. No file or listening data is
     * bundled in this test APK. The reference ZIP framing is written independently of
     * HistoryArchive.write; the numbers and DOS date are the v3 Swift STORE contract.
     */
    private fun emptySwiftFixture(dir:File):ByteArray {
        val file=File(dir,"blank-reference.sqlite")
        SQLiteDatabase.openDatabase(file.path,null,SQLiteDatabase.CREATE_IF_NECESSARY or SQLiteDatabase.NO_LOCALIZED_COLLATORS).use{db->
            HistorySchema.all.forEach{db.execSQL(it)}
            db.version=3
            db.rawQuery("SELECT count(*) FROM plays",null).use{it.moveToFirst();check(it.getInt(0)==0)}
        }
        val payload=file.readBytes()
        fun crc(bytes:ByteArray)=CRC32().apply{update(bytes)}.value
        val digest=MessageDigest.getInstance("SHA-256").digest(payload).joinToString(""){b->"%02x".format(b)}
        val manifest="""{"created":"2000-01-01T00:00:00Z","crc32":${crc(payload)},"database":"SpectrumStatistics.sqlite","schema":3,"sha256":"$digest","size":${payload.size},"version":1}""".toByteArray()
        val content=ByteArrayOutputStream();val directory=ByteArrayOutputStream()
        fun ByteArrayOutputStream.word(n:Long){write(n.toInt());write((n ushr 8).toInt())}
        fun ByteArrayOutputStream.dword(n:Long){word(n);word(n ushr 16)}
        for((name,body) in listOf("metadata.json" to manifest,"SpectrumStatistics.sqlite" to payload)){
            val n=name.toByteArray();val start=content.size().toLong()
            val common=ByteArrayOutputStream().apply{word(20);word(0);word(0);word(0);word(33);dword(crc(body));dword(body.size.toLong());dword(body.size.toLong());word(n.size.toLong());word(0)}.toByteArray()
            content.dword(0x04034b50);content.write(common);content.write(n);content.write(body)
            directory.dword(0x02014b50);directory.word(20);directory.write(common);directory.write(ByteArray(10));directory.dword(start);directory.write(n)
        }
        val offset=content.size().toLong();content.write(directory.toByteArray())
        content.dword(0x06054b50);content.dword(0);content.word(2);content.word(2);content.dword(directory.size().toLong());content.dword(offset);content.word(0)
        return content.toByteArray()
    }
    @Test fun mergeReplaceAndCorruptionAreAtomic() = runBlocking {
        val target=InstrumentationRegistry.getInstrumentation().targetContext
        val folder=File(target.cacheDir,"week-"+UUID.randomUUID()).apply{mkdirs()}
        val ctx=object:ContextWrapper(target){ override fun getNoBackupFilesDir()=folder }
        val store=HistoryStore(ctx)
        val week=LocalDate.of(2000,1,3)
        try{
            val empty=emptySwiftFixture(folder)
            store.restore(empty.inputStream(),true)
            Assert.assertEquals(0,store.report(week).plays)
            // Invented purely in memory; no device catalog, files, profiles, or user records.
            val start=week.atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()
            val t=ListenTimeline(SongSnapshot(UUID.randomUUID().toString(),"generated test tone","","",120.0),start)
            val a=t.observe("start",Moment(0,start,0,ZoneOffset.UTC))
            val b=t.observe("natural",Moment(95000,start+95000,95000,ZoneOffset.UTC))
            store.write(t,a+b,store.generation.get())
            fun match(w:WeekReport){Assert.assertEquals(1,w.plays);Assert.assertEquals(2,w.minutes);Assert.assertEquals("generated test tone",w.tracks.single().title);Assert.assertEquals(95.0,w.grid[0][0],.001)}
            match(store.report(week))
            val saved=ByteArrayOutputStream().also{store.export(it)}.toByteArray()
            ZipInputStream(saved.inputStream()).use{z->Assert.assertEquals("metadata.json",z.nextEntry.name);z.closeEntry();Assert.assertEquals("SpectrumStatistics.sqlite",z.nextEntry.name);z.closeEntry();Assert.assertNull(z.nextEntry)}
            store.restore(empty.inputStream(),true);Assert.assertEquals(0,store.report(week).plays)
            store.restore(saved.inputStream(),false);store.restore(saved.inputStream(),false);match(store.report(week))
            val damaged=saved.clone().also{it[it.size/2]=(it[it.size/2].toInt() xor 1).toByte()}
            Assert.assertTrue(runCatching{store.restore(damaged.inputStream(),true)}.isFailure);match(store.report(week))
        }finally{folder.deleteRecursively()}
    }
}

