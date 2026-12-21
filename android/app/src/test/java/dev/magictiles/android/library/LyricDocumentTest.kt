package dev.magictiles.android.library

import dev.magictiles.android.player.EmbeddedLyricTags
import dev.magictiles.android.player.LyricTimeline
import org.junit.Assert.*
import org.junit.Test
import java.io.File

class LyricDocumentTest {
    private val fixture=File(requireNotNull(System.getProperty("magictiles.fixture.library")){"Generate the synthetic library fixture before running this test."})
    @Test fun strictUtf8AndBomUtf16KeepWordAndLineTiming(){
        val edited=decodeLyricDocument(File(fixture,"edited.lyrics.lrc").readBytes())
        assertEquals("[00:00.10]Новая\n[00:00.90]Sound",edited)
        val lines=LyricTimeline.parse(edited)
        assertEquals(listOf(100L,900L),lines.map{it.at})
        assertEquals(listOf("Новая","Sound"),lines.map{it.text})
        assertEquals(edited,decodeLyricDocument(byteArrayOf(-17,-69,-65)+edited.toByteArray(Charsets.UTF_8)))
        assertEquals(edited,decodeLyricDocument(byteArrayOf(-2,-1)+edited.toByteArray(Charsets.UTF_16BE)))
    }
    @Test fun malformedBinaryAndOversizeSelectionsAreRejected(){
        listOf(byteArrayOf(-61,40),byteArrayOf(-1,-2,42),"text\u0000binary".toByteArray(),ByteArray(1_048_577),byteArrayOf())
            .forEach {bad->
                assertTrue(runCatching{decodeLyricDocument(bad)}.exceptionOrNull() is IllegalArgumentException)
            }
    }
    @Test fun taggedFixtureHasRealBoundedUnicodeLyrics(){
        val source=File(fixture,"tagged-signal.mp3")
        val lyrics=source.inputStream().use{EmbeddedLyricTags.read(it,true)}
        assertEquals("[00:00.15]Первый\n[00:00.75]Lumière",lyrics)
        assertEquals(listOf(150L,750L),LyricTimeline.parse(lyrics).map{it.at})
    }
}
