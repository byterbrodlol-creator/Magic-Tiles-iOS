package dev.magictiles.android.player

import java.io.File
import java.nio.file.Files
import org.junit.Assert.*
import org.junit.Test

class OfflinePinTest {
    @Test fun onlyExactOwnedIndexUriCanFindAPin(){
        val pkg="dev.magictiles.android";val id="cloud-fixture"
        val valid="content://$pkg.cloud/track/$id"
        assertTrue(indexedPinCandidate(valid,id,pkg))
        assertFalse(indexedPinCandidate(valid,"cloud-other",pkg))
        assertFalse(indexedPinCandidate(valid,"wave-temp:$id",pkg))
        assertFalse(indexedPinCandidate("$valid?x=1",id,pkg))
        assertFalse(indexedPinCandidate(valid.replace(".cloud",".other"),id,pkg))
        assertFalse(indexedPinCandidate(valid.replace("content://","https://"),id,pkg))
        assertFalse(supportsLocalCrossfade("content://0@$pkg.cloud/track/$id","another-track",pkg))
        assertFalse(supportsLocalCrossfade("content://$pkg%2ecloud/track/$id","another-track",pkg))
        // In particular, a Files-backed index with no pin cannot bypass verification.
        assertFalse(supportsLocalCrossfade("content://com.android.documents/entry",id,pkg))
    }
    @Test fun completeFileIsNotATruncatedOrCachedBlock(){
        val dir=Files.createTempDirectory("offline-pin-verification").toFile()
        try{
            val root=File(dir,"cloud-pins").apply{mkdirs()}
            val block=File(dir,"range-cache").apply{writeBytes(ByteArray(128))}
            val pin=File(root,"offline").apply{writeBytes(ByteArray(128))}
            assertEquals(pin.canonicalFile,completeOfflinePin(root,pin,128))
            assertNull(completeOfflinePin(root,block,128))
            assertNull(completeOfflinePin(root,pin,-1))
            val alias=File(root,"alias")
            Files.createSymbolicLink(alias.toPath(),block.toPath())
            assertNull(completeOfflinePin(root,alias,128))
            pin.writeBytes(ByteArray(64))
            assertNull(completeOfflinePin(root,pin,128))
            pin.delete()
            assertNull(completeOfflinePin(root,pin,128))
        }finally{dir.deleteRecursively()}
    }
}
