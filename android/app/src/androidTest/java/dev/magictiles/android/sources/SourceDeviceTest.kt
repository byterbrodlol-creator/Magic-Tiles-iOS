package dev.magictiles.android.sources

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.library.LibraryStore
import android.net.Uri
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.flow.first
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.*
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID

@RunWith(AndroidJUnit4::class) class SourceDeviceTest {
    private val c get()=InstrumentationRegistry.getInstrumentation().targetContext
    @Test fun keystoreRoundTripAndWipe() {
        val vault=DeviceVault(c);val id="fixture-"+UUID.randomUUID()
        try{vault.put(id,"test-only-token");assertEquals("test-only-token",vault.get(id))
            val raw=File(File(c.noBackupFilesDir,"source-credentials"),id).readBytes()
            assertFalse(String(raw).contains("test-only-token"));vault.remove(id);assertNull(vault.get(id))
        }finally{vault.remove(id)}
    }
    @Test fun davFixtureOnlyIndexesAudioInsideSelectedTree(){
        val root="https://music.example/dav/home/".toHttpUrl()
        val body="""<d:multistatus xmlns:d="DAV:"><d:response><d:href>/dav/home/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response><d:response><d:href>/dav/home/Track%201.ogg</d:href><d:propstat><d:prop><d:displayname>Track 1.ogg</d:displayname><d:getcontentlength>3245</d:getcontentlength><d:getetag>r1</d:getetag></d:prop></d:propstat></d:response><d:response><d:href>https://unrelated.example/file</d:href></d:response></d:multistatus>"""
        val entries=CloudTransport.davRows(body.byteInputStream(),root,root)
        assertEquals(1,entries.size);assertEquals("Track 1.ogg",entries.single().name);assertEquals(3245L,entries.single().size)
    }
    @Test fun verifiesThenRestoresActualSpectrumContainer()=runBlocking{
        val lib=LibraryStore.get(c);val file=File.createTempFile("source-fixture-",".wav",c.cacheDir);val arch=File.createTempFile("spectrum-fixture-",".spectrum",c.cacheDir)
        val pcm=ByteArray(16000)
        // Add per-test audio identity; this file is never downloaded or uploaded.
        val salt=UUID.randomUUID().toString().toByteArray();salt.copyInto(pcm)
        val wav=ByteBuffer.allocate(44+pcm.size).order(ByteOrder.LITTLE_ENDIAN).apply{
            put("RIFF".toByteArray());putInt(36+pcm.size);put("WAVEfmt ".toByteArray());putInt(16);putShort(1);putShort(1)
            putInt(8000);putInt(16000);putShort(2);putShort(16);put("data".toByteArray());putInt(pcm.size);put(pcm)
        }.array();file.writeBytes(wav)
        var id=""
        try{
            val song=lib.importFile(Uri.fromFile(file));id=song.id;lib.setLyrics(id,"fixture lyric");lib.toggleFavorite(id)
            SpectrumBackup.export(c,arch,true)
            val bytes=arch.readBytes();assertEquals("SPECTRUM",String(bytes.copyOfRange(0,8)))
            bytes[16]=(bytes[16].toInt() xor 1).toByte();assertTrue(runCatching{SpectrumBackup.restore(c,bytes.inputStream())}.isFailure)
            assertNotNull(lib.findTrack(id));lib.deleteTrack(id)
            arch.inputStream().use{SpectrumBackup.restore(c,it)}
            assertNotNull(lib.findTrack(id));assertEquals("fixture lyric",lib.lyrics(id));assertTrue(id in lib.observeFavorites().first())
        }finally{if(id.isNotBlank())lib.deleteTrack(id);file.delete();arch.delete()}
    }
}
