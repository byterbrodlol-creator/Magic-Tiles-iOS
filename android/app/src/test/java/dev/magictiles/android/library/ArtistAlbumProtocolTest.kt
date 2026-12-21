package dev.magictiles.android.library

import org.junit.Assert.*
import org.junit.Test

class ArtistAlbumProtocolTest {
    private val direct=AlbumReply(50,5,111,parent=AlbumReplyParent(50,110))
    private val files=listOf(
        AlbumRecording(1,"The One","Band",167),
        AlbumRecording(2,"The Two","Band",280),
        AlbumRecording(3,"Encore","Band",310)
    )
    private val ref=ArtistAlbumReference(71,"A Record","Band",files)
    private fun button(label:String="Get All")=AlbumCallback(label, byteArrayOf(3,4,5))
    private fun audio(id:Int,i:Int,saveable:Boolean=true,stable:String="id:$id"):AlbumAudio =
        files[i].let{AlbumAudio(id,stable,it.title,it.artist,it.seconds,saveable)}

    @Test fun canonicalEditionRequiresExactIdentityCountAndDateDisambiguation(){
        val original=AlbumCandidate(71,"A Record","Band",3,"2021-10-12")
        val alternate=AlbumCandidate(72,"A Record","Band",3,"2021-10-18")
        assertNull(AlbumProtocol.chooseRelease(listOf(original,alternate),"A Record","Band",3,"2021"))
        assertEquals(original,AlbumProtocol.chooseRelease(listOf(original,alternate),"A Record","Band",3,"2021-10-12"))
        assertNull(AlbumProtocol.chooseRelease(listOf(original.copy(count=4),alternate.copy(title="A Record Live")),"A Record","Band",3,""))
        assertNull(AlbumProtocol.chooseRelease(listOf(original.copy(artist="Another Band")),"A Record","Band",3,""))
        assertTrue(ref.valid)
        assertFalse(ref.copy(tracks=files+files.last()).valid)
        assertEquals("https://www.deezer.com/album/71",ref.link)
        assertEquals("album:deezer:71",ref.collectionKey)
    }

    @Test fun freeAlbumActionRequiresUniqueAllowlistedLabelAndCorrelation(){
        val card=direct.copy(text="Album: A Record\nArtist: Band\nTracks: 3", buttons=listOf(button("⬇️ Get All")))
        assertTrue(AlbumProtocol.fresh(card,50,5,110,setOf(110L)))
        assertTrue(AlbumProtocol.exactCard(card,ref))
        assertNotNull(AlbumProtocol.getAll(card))
        assertNull(AlbumProtocol.getAll(card.copy(buttons=listOf(button("Get All ZIP"),button("💎 Get All")))))
        assertNull(AlbumProtocol.getAll(card.copy(buttons=listOf(button(),button()))))
        assertTrue(AlbumProtocol.ambiguousGetAll(card.copy(buttons=listOf(button(),button()))))
        assertFalse(AlbumProtocol.exactCard(card.copy(text=card.text+"\nTracks: 4"),ref))
        assertFalse(AlbumProtocol.fresh(card.copy(sender=6),50,5,110,setOf(110L)))
        assertFalse(AlbumProtocol.fresh(card.copy(unsafe=true),50,5,110,setOf(110L)))
        assertFalse(AlbumProtocol.fresh(card.copy(parent=AlbumReplyParent(99,110)),50,5,110,setOf(110L)))
        assertFalse(AlbumProtocol.fresh(card.copy(parent=AlbumReplyParent(50,110,true)),50,5,110,setOf(110L)))
        val detached=direct.copy(message=112,parent=null,text="All files",buttons=listOf(button()))
        assertFalse(AlbumProtocol.provesAlbum(detached,ref,111))
        assertTrue(AlbumProtocol.provesAlbum(detached.copy(parent=AlbumReplyParent(50,111)),ref,111))
    }

    @Test fun unthreadedListNeedsEnoughExactCatalogTracksAndDuration(){
        val rows=direct.copy(message=113,parent=null,text="02:47 | Band - The One\n04:40 | Band - The Two\n05:10 | Band - Encore")
        assertTrue(AlbumProtocol.trackList(rows,ref))
        assertFalse(AlbumProtocol.trackList(rows.copy(text=rows.text.replace("04:40","04:05")),ref))
        assertFalse(AlbumProtocol.trackList(rows.copy(text=rows.text.replace("The Two","The Two Remastered")),ref))
        assertFalse(AlbumProtocol.trackList(rows.copy(text="02:47 | Band - The One"),ref))
    }

    @Test fun partialAlbumRespectsKnownSlotsDuplicatesProtectionAndExactReplyThread(){
        val near=direct.copy(message=119,audio=audio(10,0))
        val one=direct.copy(message=124,parent=AlbumReplyParent(50,121),audio=audio(11,0))
        val duplicate=one.copy(message=125,audio=audio(17,0,stable="id:11"))
        val two=direct.copy(message=127,parent=AlbumReplyParent(50,121),audio=audio(12,1,saveable=false))
        val wrongThread=direct.copy(message=128,parent=AlbumReplyParent(50,99),audio=audio(19,1))
        val third=direct.copy(message=129,parent=AlbumReplyParent(50,121),audio=audio(13,2))
        val rows=listOf(near,one,duplicate,two,wrongThread,third)
        val accepted=AlbumProtocol.audioMatches(rows,50,5,120,setOf(121L,110L),ref,setOf(0,1,2))
        assertEquals(listOf(0,2),accepted.map{it.index})
        assertEquals(listOf(125L,129L),accepted.map{it.message})
        assertEquals(listOf(2),AlbumProtocol.audioMatches(rows+one.copy(message=130,audio=audio(50,0)),50,5,120,
            setOf(121L,110L),ref,setOf(0,1,2)).map{it.index})
        assertEquals(listOf(0),AlbumProtocol.audioMatches(rows,50,5,120,setOf(121L,110L),ref,setOf(0,1)).map{it.index})
    }

    @Test fun twoCanonicalSlotsWithSameRecordingMetadataCannotBothClaimTheSameReply(){
        val ambiguous=ref.copy(tracks=listOf(files.first(),files.first().copy(id=9)))
        val reply=direct.copy(message=124,parent=AlbumReplyParent(50,121),audio=audio(11,0))
        assertTrue(AlbumProtocol.audioMatches(listOf(reply),50,5,120,setOf(121L),ambiguous,setOf(0)).isEmpty())
        val guest=AlbumRecording(8,"Title (feat. J)","Band",100)
        assertTrue(AlbumProtocol.matches("Title","Band",104,guest))
        assertFalse(AlbumProtocol.matches("Title (feat. K)","Band",104,guest))
        assertFalse(AlbumProtocol.matches("Title (Live)","Band",104,guest))
    }
}
