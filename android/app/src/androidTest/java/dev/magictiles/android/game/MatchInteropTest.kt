package dev.magictiles.android.game

import android.net.Uri
import android.util.Base64
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.model.Track
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class MatchInteropTest {
    @Test fun roomSharesVerifiedAudioAndDistinctRoleMaps(){
        val context=InstrumentationRegistry.getInstrumentation().targetContext
        val source=File.createTempFile("mt-generated-",".wav",context.cacheDir)
        try {
            val samples=16000
            val b=ByteBuffer.allocate(44+samples*2).order(ByteOrder.LITTLE_ENDIAN)
            b.put("RIFF".toByteArray()).putInt(samples*2+36).put("WAVEfmt ".toByteArray()).putInt(16)
                .putShort(1).putShort(1).putInt(8000).putInt(16000).putShort(2).putShort(16)
                .put("data".toByteArray()).putInt(samples*2)
            repeat(samples){b.putShort(0)}
            source.writeBytes(b.array())
            val track=Track("fixture","Generated silence","Android tests",uri=Uri.fromFile(source).toString())
            val player=UUID.randomUUID().toString();val second=UUID.randomUUID().toString()
            val one=listOf(Tile(0,.35,0,0.0,.55))
            val two=listOf(Tile(0,.85,3,0.0,.55))
            val assigned=listOf(AssignedChart(MatchRole(player,listOf("drums"),1),one),AssignedChart(MatchRole(second,listOf("bass"),1),two))
            val owner=MatchFiles.host(context,track,Difficulty.NORMAL,MatchMode.ENSEMBLE,TrackAnalysis(2.0,emptyList(),null),
                one,"[00:00.35]Fixture",engine="Phonon",assigned=assigned)
            val guest=MatchFiles.guest(context,MatchOffer.decode(owner.offer.json()))
            try {
                assertEquals(one,owner.material(context,player).notes)
                var window=guest.next()!!
                val first=owner.packets(window).first()
                val corrupted=Base64.decode(first,Base64.NO_WRAP)
                corrupted[corrupted.lastIndex]=(corrupted.last()+1).toByte()
                assertTrue(guest.accept(Base64.encodeToString(corrupted,Base64.NO_WRAP),window))
                assertEquals(0.0,guest.fraction(),0.0)
                while(guest.next()!=null){
                    window=guest.next()!!
                    owner.packets(window).forEach{guest.accept(it,window)}
                }
                val material=guest.material(context,second)
                assertEquals(two,material.notes)
                assertEquals("[00:00.35]Fixture",material.lyrics)
                assertArrayEquals(source.readBytes(),File(Uri.parse(material.track.uri).path!!).readBytes())
            } finally {guest.close();owner.close()}
        } finally {source.delete()}
    }
}
