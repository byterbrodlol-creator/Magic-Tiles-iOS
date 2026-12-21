package dev.magictiles.android.sources

import android.graphics.Bitmap
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.game.Difficulty
import dev.magictiles.android.game.GameLooks
import dev.magictiles.android.game.VionDocuments
import dev.magictiles.android.library.LibraryStore
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.security.MessageDigest
import java.util.UUID

@RunWith(AndroidJUnit4::class) class SpectrumMigrationDeviceTest {
    private val context get()=InstrumentationRegistry.getInstrumentation().targetContext
    private fun sha(b:ByteArray)=MessageDigest.getInstance("SHA-256").digest(b)
    private fun digest(b:ByteArray)=sha(b).joinToString(""){"%02x".format(it)}
    private fun backup(manifest:JSONObject,vararg files:ByteArray):ByteArray {
        val ascii=manifest.toString().encodeToByteArray()
        return ByteArrayOutputStream().apply {
            DataOutputStream(this).use { it.write("SPECTRUM".encodeToByteArray());it.writeLong(ascii.size.toLong());it.write(sha(ascii));it.write(ascii);files.forEach(it::write) }
        }.toByteArray()
    }
    private fun image(color:Int)=ByteArrayOutputStream().apply {
        val bitmap=Bitmap.createBitmap(2,2,Bitmap.Config.ARGB_8888)
        try {bitmap.eraseColor(color);assertTrue(bitmap.compress(Bitmap.CompressFormat.PNG,100,this))}finally{bitmap.recycle()}
    }.toByteArray()
    private fun map(fp:String,t:Double)=JSONObject("""{"version":1,"mode":"Normal","duration":180,
        "provenance":{"origin":"manual","wasEdited":true,"editCount":3,"imported":false},
        "tempo":[{"time":0,"bpm":120}],
        "notes":[{"id":0,"time":$t,"lane":0,"hold":0,"chord":false,"slide":0,"scrollSpeed":0.55,"bends":[],"height":0.225}]}""").put("fingerprint",fp)
    private fun header(f:File)=DataInputStream(f.inputStream()).use{
        it.skipBytes(8);val n=it.readLong().toInt();it.skipBytes(32);val data=ByteArray(n);it.readFully(data);JSONObject(data.decodeToString())
    }

    @Test fun swiftArchiveRestoresAlbumOriginalArtLyricsAndBothMapsWithoutAccounts()=runBlocking {
        val id=UUID.randomUUID().toString().uppercase();val listId=UUID.randomUUID().toString().uppercase()
        val themeId=UUID.randomUUID().toString().uppercase();val fp=digest(id.encodeToByteArray())
        val albumId=System.nanoTime().coerceAtLeast(1L);val artwork=image(0xFFFF0000.toInt());val custom=image(0xFF00FF00.toInt())
        val timed="[00:11.00]test timed";val plain="test plain";val manual="edited lyrics"
        val song=JSONObject().put("id",id).put("title","Original title").put("userTitle","Edited title").put("userArtist","Fixture artist")
            .put("filename","$id.m4a").put("fingerprint",fp).put("duration",180).put("best",0).put("completions",0).put("favorite",true)
            .put("customCover",true).put("addedAt",790000000).put("userLyrics",manual).put("downloadedTimedLyrics",timed).put("downloadedPlainLyrics",plain)
            .put("metadata",JSONObject().put("title","Tag title").put("artist","Tag Artist").put("artwork",true).put("album","Tag Album"))
        val list=JSONObject().put("id",listId).put("name","Fixture album collection").put("importedAlbumID",albumId).put("fingerprints",JSONArray(listOf(fp)))
        val palette=JSONArray((0..12).map { i->JSONArray(if(i<5)listOf(0x336699AAL) else listOf(0x336699AAL,0xCC7700FFL)) })
        val theme=JSONObject().put("id",themeId).put("name","Fixture look").put("colors",palette)
        val state=JSONObject().put("tracks",JSONArray(listOf(song))).put("playlists",JSONArray(listOf(list))).put("themes",JSONArray(listOf(theme)))
            .put("maps",JSONObject().put("$fp|Normal",map(fp,1.0)).put("$fp|Normal|Phonon",map(fp,2.0)))
            // A private account descriptor in an archive must not create any Android grant or network request.
            .put("accounts",JSONArray(listOf(JSONObject().put("kind","icloud").put("path","private-never-applied"))))
        val resources=JSONArray(listOf("cover" to artwork,"custom" to custom).map{(kind,bytes)->
            JSONObject().put("track",id).put("kind",kind).put("hash",digest(bytes)).put("size",bytes.size)
        })
        val envelope=backup(JSONObject().put("version",2).put("state",state).put("resources",resources),artwork,custom)
        val lib=LibraryStore.get(context);val priorLooks=GameLooks.all(context)
        val out=File.createTempFile("interop-",".spectrum",context.cacheDir)
        try {
            assertEquals(1,SpectrumBackup.restore(context,envelope.inputStream()))
            assertEquals(1,SpectrumBackup.restore(context,envelope.inputStream()))
            val saved=checkNotNull(lib.findTrack(fp));assertEquals("Edited title",saved.title);assertEquals("Tag Album",saved.album)
            val members=lib.observePlaylists().first().filter{it.sourceKey=="album:ios-import:$albumId"}
            assertEquals(1,members.size);assertTrue(members.single().isAlbum);assertEquals(listOf(fp),members.single().trackIds)
            assertEquals(1768307200000L,lib.observeAdded().first().getValue(fp))
            assertEquals(timed,lib.lyrics(fp));assertTrue(fp in lib.observeFavorites().first())
            val stored=lib.storedArt(fp)
            assertArrayEquals(artwork,File(checkNotNull(android.net.Uri.parse(stored.first).path)).readBytes())
            assertArrayEquals(custom,File(checkNotNull(android.net.Uri.parse(stored.second).path)).readBytes())
            assertEquals(1.0,checkNotNull(VionDocuments.load(context,saved,Difficulty.NORMAL,false,"Adaptive")).first.notes.single().time,0.0)
            assertEquals(2.0,checkNotNull(VionDocuments.load(context,saved,Difficulty.NORMAL,false,"Phonon")).first.notes.single().time,0.0)
            SpectrumBackup.export(context,out,false)
            val exported=header(out).getJSONObject("state")
            val restored=(0 until exported.getJSONArray("tracks").length()).map{exported.getJSONArray("tracks").getJSONObject(it)}.single{it.getString("id")==id}
            assertEquals(timed,restored.getString("downloadedTimedLyrics"))
            assertEquals(plain,restored.getString("downloadedPlainLyrics"))
            assertEquals(manual,restored.getString("userLyrics"))
            assertTrue(exported.getJSONObject("maps").has("$fp|Normal|Phonon"));assertFalse(exported.has("accounts"))
            val looks=exported.getJSONArray("themes")
            assertEquals(palette.toString(),(0 until looks.length()).map(looks::getJSONObject).single{it.getString("id")==themeId}.getJSONArray("colors").toString())
        } finally {
            out.delete();GameLooks.save(context,priorLooks)
            lib.observePlaylists().first().filter{it.sourceKey=="album:ios-import:$albumId"}.forEach{lib.deletePlaylist(it.id)}
            lib.deleteTrack(fp)
        }
    }

    @Test fun invalidChartCannotPartiallyApplyArchive()=runBlocking {
        val id=UUID.randomUUID().toString().uppercase();val fp=digest(id.encodeToByteArray())
        val tracks=JSONArray(listOf(JSONObject().put("id",id).put("title","Fixture").put("fingerprint",fp).put("filename","$id.wav").put("duration",180)))
        val state=JSONObject().put("tracks",tracks).put("playlists",JSONArray()).put("maps",JSONObject().put("$fp|Normal|Other",map(fp,1.0)))
        val archive=backup(JSONObject().put("version",2).put("state",state).put("resources",JSONArray()))
        assertTrue(runCatching{SpectrumBackup.restore(context,archive.inputStream())}.isFailure)
        assertNull(LibraryStore.get(context).findTrack(fp))
    }
    @Test fun previewDoesNotWriteAndCanBeDiscarded()=runBlocking {
        val id=UUID.randomUUID().toString().uppercase();val fp=digest(id.encodeToByteArray())
        val row=JSONObject().put("id",id).put("title","Preview only").put("fingerprint",fp).put("filename","$id.wav").put("duration",180)
        val state=JSONObject().put("tracks",JSONArray(listOf(row))).put("playlists",JSONArray())
        val archive=backup(JSONObject().put("version",2).put("state",state).put("resources",JSONArray()))
        val ready=SpectrumBackup.prepare(context,archive.inputStream())
        assertEquals(1,ready.preview.newTracks);assertEquals(1,ready.preview.metadataOnly);assertEquals(0,ready.preview.audio)
        val lib=LibraryStore.get(context)
        assertNull(lib.findTrack(fp));ready.close()
        assertTrue(runCatching{ready.apply(context)}.isFailure)
        assertNull(lib.findTrack(fp))
    }

    @Test fun writeFailureRollsBackReplicaMetadataAndDeletesNothing()=runBlocking {
        val lib=LibraryStore.get(context)
        val id=digest(UUID.randomUUID().toString().encodeToByteArray())
        val fp=digest(UUID.randomUUID().toString().encodeToByteArray())
        val original=dev.magictiles.android.model.Track(id,"Old title","Local",uri="file:///not-an-import-replica-test")
        lib.upsert(listOf(original))
        val oldList=lib.savePlaylist("Keep if invalid",listOf(id))
        try {
            val existing=LibraryStore.ReplicaTrack(original.copy(title="New title"),123L,true,"unchecked",null,null)
            val added=existing.copy(track=original.copy(id=fp,title="New row"))
            val invalid=LibraryStore.ReplicaList("spectrum:test-bad",null,"",listOf(id,fp))
            assertTrue(runCatching{lib.applyReplica(listOf(existing,added),listOf(invalid),setOf(id),setOf(oldList))}.isFailure)
            assertEquals("Old title",lib.findTrack(id)?.title)
            assertNull(lib.findTrack(fp))
            assertTrue(lib.observePlaylists().first().any{it.id==oldList})
        } finally {lib.deletePlaylist(oldList);lib.deleteTrack(id);lib.deleteTrack(fp)}
    }

}
