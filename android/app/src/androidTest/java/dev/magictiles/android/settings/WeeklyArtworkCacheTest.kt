package dev.magictiles.android.settings

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.net.Uri
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.model.Track
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.UUID

/** Nothing is read from existing playback records, real users, or the internet. */
@RunWith(AndroidJUnit4::class)
class WeeklyArtworkCacheTest {
    private val ctx=InstrumentationRegistry.getInstrumentation().targetContext
    private fun generated(color:Int):ByteArray {
        val bitmap=Bitmap.createBitmap(1024,256,Bitmap.Config.ARGB_8888)
        return try{
            bitmap.eraseColor(color)
            ByteArrayOutputStream().use{assertTrue(bitmap.compress(Bitmap.CompressFormat.PNG,100,it));it.toByteArray()}
        }finally{bitmap.recycle()}
    }

    @Test fun coverSurvivesItsSourceAndAValidLibraryCoverStillTakesPrecedence() {
        val dir=File(ctx.cacheDir,"weekly-fixture-${UUID.randomUUID()}").apply{mkdirs()}
        try{
            val cacheDir=File(dir,"copies")
            val cache=WeeklyArtworkCache(ctx,cacheDir)
            val a=File(dir,"a.png").apply{writeBytes(generated(Color.RED))}
            val b=File(dir,"b.png").apply{writeBytes(generated(Color.BLUE))}
            val id="generated-tone"
            val key=coverKey(id)
            assertFalse(cache.retainTrack(id,"https://media.example.invalid/unrequested.jpg"))
            assertTrue(cache.retainTrack(id,Uri.fromFile(a).toString()))
            assertTrue(a.delete())
            val track=Track(id,"Synthetic tone","Fixture artist",uri="content://fixture/audio",artworkUri=Uri.fromFile(b).toString())
            // Android may expose the same file via /data/user/0 and /data/data.
            // Compare physical lookup targets and image content, not URI spelling.
            val live=coverFile(cache.snapshot(listOf(track))[key])
            assertEquals(b.canonicalFile,live)
            assertCover(live,1024,256,red=false)

            val reopened=WeeklyArtworkCache(ctx,cacheDir)
            val fallback=coverFile(reopened.snapshot(emptyList())[key])
            assertEquals(File(cacheDir,"$key.jpg").canonicalFile,fallback)
            assertCover(fallback,512,128,red=true)

            val afterMissing=coverFile(reopened.snapshot(listOf(track.copy(artworkUri=Uri.fromFile(a).toString())))[key])
            assertEquals(fallback,afterMissing)
            assertCover(afterMissing,512,128,red=true)
        }finally{dir.deleteRecursively()}
    }

    @Test fun normalizedPortraitKeysAndBoundedCacheKeepJustDownsampledFiles() {
        val dir=File(ctx.cacheDir,"weekly-fixture-${UUID.randomUUID()}").apply{mkdirs()}
        try {
            val cache=WeeklyArtworkCache(ctx,File(dir,"copies"),maxEntries=1)
            assertTrue(cache.retainPortrait("Generated Ensemble",generated(Color.GREEN)))
            assertTrue(cache.hasPortrait(" generated ENSEMBLE "))
            assertEquals(artistArtKey("El Nin\u0303o"),artistArtKey("El Niño"))
            val photo=cache.snapshot(emptyList())[artistArtKey("generated ensemble")]
            assertNotNull(photo)
            val source=File(dir,"other.png").apply{writeBytes(generated(Color.BLUE))}
            assertTrue(cache.retainTrack("other-tone",Uri.fromFile(source).toString()))
            val snapshot=cache.snapshot(emptyList())
            assertEquals(setOf(coverKey("other-tone")),snapshot.keys)
            assertFalse(cache.hasPortrait("Generated Ensemble"))
        }finally{dir.deleteRecursively()}
    }
    private fun coverFile(value:String?):File {
        assertNotNull("Artwork lookup did not return a local file",value)
        val uri=Uri.parse(requireNotNull(value))
        assertEquals("file",uri.scheme)
        return File(requireNotNull(uri.path)).canonicalFile
    }

    private fun assertCover(file:File,width:Int,height:Int,red:Boolean){
        val bitmap=BitmapFactory.decodeFile(file.path)?:error("Artwork lookup did not return a decodable cover")
        try{
            assertEquals(width,bitmap.width)
            assertEquals(height,bitmap.height)
            val pixel=bitmap.getPixel(7,7)
            assertTrue(
                if(red)"Expected the retained red cover" else "Expected the live blue cover",
                if(red)Color.red(pixel)>220&&Color.blue(pixel)<20
                else Color.blue(pixel)>220&&Color.red(pixel)<20,
            )
        }finally{bitmap.recycle()}
    }
}
