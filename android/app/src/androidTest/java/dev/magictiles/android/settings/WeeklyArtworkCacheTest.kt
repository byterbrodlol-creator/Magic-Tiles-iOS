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
            assertEquals(track.artworkUri,cache.snapshot(listOf(track))[key])
            val reopened=WeeklyArtworkCache(ctx,cacheDir)
            val fallback=assertNotNullAndGet(reopened.snapshot(emptyList())[key])
            val small=BitmapFactory.decodeFile(Uri.parse(fallback).path)!!
            try{
                assertEquals(512,small.width)
                assertEquals(128,small.height)
                val pixel=small.getPixel(7,7)
                assertTrue(Color.red(pixel)>220&&Color.blue(pixel)<20)
            }finally{small.recycle()}
            assertEquals(fallback,reopened.snapshot(listOf(track.copy(artworkUri=Uri.fromFile(a).toString())))[key])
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
    private fun <T> assertNotNullAndGet(value:T?):T{assertNotNull(value);return requireNotNull(value)}
}
