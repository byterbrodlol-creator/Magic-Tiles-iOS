package dev.magictiles.android.settings

import android.graphics.Bitmap
import android.graphics.Color
import android.util.Base64
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest

@RunWith(AndroidJUnit4::class)
class ProfileAvatarDisplayDecoderTest {
    private fun encode(bytes:ByteArray)=Base64.encodeToString(bytes,Base64.NO_WRAP)
    private fun jpeg(width:Int,height:Int):ByteArray {
        val image=Bitmap.createBitmap(width,height,Bitmap.Config.ARGB_8888)
        return try{
            image.eraseColor(Color.rgb(38,113,179))
            ByteArrayOutputStream().use{out->
                assertTrue(image.compress(Bitmap.CompressFormat.JPEG,90,out))
                out.toByteArray()
            }
        }finally{image.recycle()}
    }

    @Test fun receivedLargeJpegDisplaysAtOriginalDimensionsButAllocationStaysBounded(){
        for(side in listOf(256,480,512)){
            val photo=requireNotNull(decodeProfileAvatarForDisplay(encode(jpeg(side,side))))
            try{
                assertEquals(side,photo.width)
                assertEquals(side,photo.height)
                assertTrue(photo.allocationByteCount<=1_048_576)
                assertTrue(Color.blue(photo.getPixel(side/2,side/2))>100)
            }finally{photo.recycle()}
        }
    }

    @Test fun dimensionsEncodedBytesAndMalformedInputsFallBackSafely(){
        assertNull(decodeProfileAvatarForDisplay(encode(jpeg(513,8))))
        assertNull(decodeProfileAvatarForDisplay(encode(jpeg(8,513))))
        // This padding still fits the encoded character cap; check raw length separately.
        val oversized=ByteArray(PROFILE_AVATAR_DISPLAY_MAX_JPEG_BYTES+1)
        assertNull(decodeProfileAvatarForDisplay(encode(oversized)))
        assertNull(decodeProfileAvatarForDisplay(encode(oversized+byteArrayOf(0,0,0))))
        val valid=jpeg(32,32)
        assertNull(decodeProfileAvatarForDisplay(encode(valid.copyOf(valid.size-2))))
        assertNull(decodeProfileAvatarForDisplay(encode(valid.copyOf().apply{this[1]=0x20})))
        assertNull(decodeProfileAvatarForDisplay(encode(byteArrayOf(0xff.toByte(),0xd8.toByte(),1,0xff.toByte(),0xd9.toByte()))))
        assertNull(decodeProfileAvatarForDisplay("a===abcdefgh"))
        assertNull(decodeProfileAvatarForDisplay(encode(valid).replaceRange(8,9,"!")))
        assertNull(decodeProfileAvatarForDisplay(""))
    }

    @Test fun untouchedPinnedNativeAvatarDecodesInsteadOfShowingInitials(){
        val runtime=InstrumentationRegistry.getInstrumentation()
        assumeTrue("Requires the approved native JPEG staged by the paired Settings lane",
            InstrumentationRegistry.getArguments().getString("pairedWeeklyAvatar")=="1")
        val file=File(runtime.targetContext.filesDir,"parity-weekly/input/weekly-native-art/weekly-art-50.jpg")
        assertTrue(file.isFile)
        val bytes=file.readBytes()
        assertEquals(86_965,bytes.size)
        val digest=MessageDigest.getInstance("SHA-256").digest(bytes).joinToString(""){"%02x".format(it)}
        assertEquals("edcae65f31606f65430cd2022ba6159e16a90b2a1651b48c2b24b19f3e489527",digest)
        val photo=requireNotNull(decodeProfileAvatarForDisplay(encode(bytes)))
        try {
            assertEquals(480,photo.width)
            assertEquals(480,photo.height)
            assertTrue(photo.allocationByteCount<=1_048_576)
            assertNotEquals(photo.getPixel(110,110),photo.getPixel(370,370))
        }finally{photo.recycle()}
    }
}
