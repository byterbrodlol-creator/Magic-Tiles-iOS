package dev.magictiles.android.sources

import android.content.ContentValues
import android.net.Uri
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID

@RunWith(AndroidJUnit4::class) class CloudSlotRenewalDeviceTest {
    private val context get()=InstrumentationRegistry.getInstrumentation().targetContext
    private fun token(id:String,label:String,write:Boolean=false)=JSONObject().put("principal",id)
        .put("token",label).put("write",write).put("expires",0L)
    private fun wav(seed:Int):ByteArray {
        val n=320
        return ByteBuffer.allocate(44+n*2).order(ByteOrder.LITTLE_ENDIAN).apply{
            put("RIFF".toByteArray());putInt(36+n*2);put("WAVEfmt ".toByteArray());putInt(16)
            putShort(1);putShort(1);putInt(8000);putInt(16000);putShort(2);putShort(16)
            put("data".toByteArray());putInt(n*2);repeat(n){putShort(((it%32)*seed).toShort())}
        }.array()
    }
    private fun index(store:CloudStore,s:CloudSlot,bytes:ByteArray):IndexedAudio{
        val key="same-item-key";val id=stableId(s.id,key)
        store.writableDatabase.insertOrThrow("audio",null,ContentValues().apply{
            put("id",id);put("slot",s.id);put("locator",key);put("name","Fixture.wav")
            put("size",bytes.size);put("revision","same-rev");put("scan","fixture")
        })
        return requireNotNull(store.byId(id))
    }
    private fun read(a:IndexedAudio):ByteArray =
        requireNotNull(context.contentResolver.openInputStream(Uri.parse(a.uri))).use{it.readBytes()}

    @Test fun twoLocalSlotsKeepTheirPinsAndCacheWithoutVaultAndAcceptOnlySameIdentity()=runBlocking{
        val store=CloudStore.get(context)
        val idA="fixture-a-"+UUID.randomUUID();val idB="fixture-b-"+UUID.randomUUID()
        val a=store.connect("Synthetic A","Google Drive",idA,secret=token(idA,"old-a",true))
        val b=store.connect("Synthetic B","Google Drive",idB,secret=token(idB,"old-b"))
        val wavA=wav(17);val wavB=wav(31)
        val rowA=index(store,a,wavA);val rowB=index(store,b,wavB)
        val pinnedA=store.pinPath(rowA)
        val blockName=UUID.nameUUIDFromBytes("${rowB.id}|${rowB.entry.rev}|${rowB.entry.size}|0".toByteArray()).toString()
        val block=File(File(context.cacheDir,"source-blocks"),blockName)
        try{
            store.setRoots(a,setOf("fixture-a-folder"));store.setRoots(b,setOf("fixture-b-folder"))
            store.setFlag(a,"write",true);store.setFlag(a,"autoBackup",true);store.setFlag(a,"sync",true)
            pinnedA.parentFile!!.mkdirs();pinnedA.writeBytes(wavA)
            CloudCache(context).block(rowB,0){wavB}
            assertNotEquals(rowA.id,rowB.id)
            assertArrayEquals(wavA,read(rowA))
            // Removing the local token records proves neither cached read can even construct a remote reader.
            store.vault.remove(a.id);store.vault.remove(b.id)
            assertArrayEquals(wavA,read(rowA));assertArrayEquals(wavB,read(rowB))
            assertTrue(runCatching{store.releaseOffline(a,rowA.id)}.isFailure)
            assertTrue(pinnedA.isFile);assertArrayEquals(wavA,read(rowA))
            assertTrue(runCatching{
                OAuthCloud.acceptRenewal(store,a.id,a.kind,token(idB,"wrong-account",true),null,OAuthIntent.RECONNECT_READ)
            }.isFailure)
            assertNull(store.vault.get(a.id));assertNull(store.vault.get(b.id));assertTrue(store.flag(a,"write"))
            val same=OAuthCloud.acceptRenewal(store,a.id,a.kind,token(idA,"new-a",true),null,OAuthIntent.RECONNECT_READ)
            assertEquals(a,same);assertEquals(setOf("fixture-a-folder"),store.roots(a));assertEquals(setOf("fixture-b-folder"),store.roots(b))
            assertArrayEquals(wavA,read(rowA));assertArrayEquals(wavB,read(rowB))
            assertEquals("new-a",JSONObject(requireNotNull(store.vault.get(a.id))).getString("token"))
            assertNull(store.vault.get(b.id))
            assertFalse(store.flag(a,"write"));assertFalse(store.flag(a,"autoBackup"));assertFalse(store.flag(a,"sync"))
            val previous=store.vault.get(a.id)
            store.forget(a)
            assertTrue(runCatching{store.replaceOAuthSecret(a,previous,token(idA,"late-refresh").toString())}.isFailure)
            assertNull(store.vault.get(a.id));assertNotNull(store.slot(b.id));assertArrayEquals(wavB,read(rowB))
        }finally{
            store.forget(a);store.forget(b)
            pinnedA.delete();block.delete()
            val prefs=context.getSharedPreferences("cloud-options",0)
            prefs.edit().apply{prefs.all.keys.filter{it.startsWith(a.id+".")||it.startsWith(b.id+".")}.forEach(::remove)}.apply()
        }
        Unit
    }
}
