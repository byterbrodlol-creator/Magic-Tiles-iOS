package dev.magictiles.android.sources

import org.drinkless.tdlib.TdApi as T
import org.junit.Assert.*
import org.junit.Test
import okhttp3.HttpUrl.Companion.toHttpUrl

class SourcePolicyTest {
    @Test fun collectionsSendOnlyCanonicalIdentity(){
        val id="123456789012345678901A"
        assertEquals("https://open.spotify.com/album/$id",TgRules.collection("https://open.spotify.com/intl-de/album/$id?si=discard#fragment"))
        assertEquals("https://open.spotify.com/playlist/$id",TgRules.collection("spotify:playlist:$id"))
        assertNull(TgRules.collection("https://open.spotify.com.evil.example/album/$id"))
        assertNull(TgRules.collection("https://open.spotify.com/artist/$id"))
    }
    @Test fun onlyNewIncomingFromTheRequestedBotIsEligible(){
        val m=T.Message().apply{chatId=8;id=101;senderId=T.MessageSenderUser(40);isOutgoing=false}
        assertTrue(TgRules.accepts(8,40,100,m));assertFalse(TgRules.accepts(8,40,101,m))
        assertFalse(TgRules.accepts(7,40,0,m));assertFalse(TgRules.accepts(8,41,0,m))
        m.isOutgoing=true;assertFalse(TgRules.accepts(8,40,100,m))
    }
    @Test fun savingRequiresTypedAudioAllowedByTelegramAndUnderCap(){
        val m=T.Message().apply{chatId=3;id=10;canBeSaved=false;content=T.MessageAudio().apply{audio=T.Audio().apply{
            title="A";performer="B";fileName="a.ogg";duration=200;audio=T.File().apply{id=1;expectedSize=2500}}}}
        assertNull(TgRules.audio(m));m.canBeSaved=true;assertEquals(200,TgRules.audio(m)?.duration);assertEquals(3L,TgRules.audio(m)?.chatId)
        (m.content as T.MessageAudio).audio.audio.expectedSize=TgRules.maxAudio+1;assertNull(TgRules.audio(m))
        m.content=T.MessageText();assertNull(TgRules.audio(m))
    }
    @Test fun webdavNeverForwardsAccountOutsideSelectedHttpsTree(){
        val root=CloudTransport.endpoint("https://cloud.example/dav/music/")
        assertNotNull(CloudTransport.within(root,"album/track%201.m4a"))
        for(s in listOf("https://other.example/dav/music/a.mp3","https://cloud.example:444/dav/music/a","https://cloud.example/dav/out","../private","%2e%2e/private","https://me:password@cloud.example/dav/music/"))assertNull(s,CloudTransport.within(root,s))
        for(s in listOf("http://cloud.example/a","https://cloud.example/?token=s","https://u:p@cloud.example/a")) assertTrue(runCatching{CloudTransport.endpoint(s)}.isFailure)
    }
}
