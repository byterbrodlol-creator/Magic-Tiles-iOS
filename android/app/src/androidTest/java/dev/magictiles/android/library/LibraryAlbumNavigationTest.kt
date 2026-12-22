package dev.magictiles.android.library

import android.content.res.Configuration
import android.os.LocaleList
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasScrollAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance
import dev.magictiles.android.model.Track
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.util.Locale
import java.util.UUID

@RunWith(AndroidJUnit4::class) class LibraryAlbumNavigationTest {
    @get:Rule val compose=createComposeRule()

    @Test fun classicHomeAlbumBackRefreshesEqualAndDifferentMembership(){
        val context=InstrumentationRegistry.getInstrumentation().targetContext
        val store=LibraryStore.get(context)
        // A real source filter isolates only this test's rows, even after the paired fixture
        // imported its own Archive album. Changing a filter does not open its online connector.
        val source=runBlocking{
            val occupied=store.observeOrigins().first().values.map{it.origin}.toSet()
            listOf("Archive","Telegram","Online").first{it !in occupied}
        }
        val seed=UUID.randomUUID().toString().take(8)
        val albumA="Full group $seed";val albumB="Other group $seed"
        val prefs=context.getSharedPreferences("library-ui",0)
        val oldSort=prefs.getString("sort",null)
        var requested:Pair<List<String>,Int>?=null
        fun fixture(n:Int,album:String)=Track("$seed-$n","Fixture track $n $seed","Fixture artist $seed",album,
            "file:///not-opened-library-fixture-$seed-$n.wav",15_000)
        val a=listOf(fixture(1,albumA),fixture(2,albumA),fixture(3,albumA))
        val b=listOf(fixture(4,albumB),fixture(5,albumB))
        fun insert(tracks:List<Track>)=runBlocking {
            store.upsert(tracks);tracks.forEach{store.setOrigin(it.id,source)}
        }
        fun waitText(label:String)=compose.waitUntil(timeoutMillis=5_000){
            compose.onAllNodesWithText(label).fetchSemanticsNodes().isNotEmpty()
        }
        fun openAlbum(label:String){
            compose.onNode(hasScrollAction()).performScrollToNode(hasText(label))
            compose.onNodeWithText(label).performClick()
        }
        fun backToHome(){
            compose.onNodeWithContentDescription("Back").performClick()
            waitText("Music library")
        }
        fun assertMembers(expected:List<Track>,excluded:List<Track> = emptyList()){
            waitText(expected.first().title)
            expected.forEach{track->
                compose.onNode(hasScrollAction()).performScrollToNode(hasText(track.title))
                compose.onNodeWithText(track.title).assertIsDisplayed()
            }
            excluded.forEach{compose.onNodeWithText(it.title).assertDoesNotExist()}
            // The real album Play action exposes every projected row, even an offscreen
            // stale row. Capture that callback here; don't start a media session.
            compose.runOnIdle{requested=null}
            compose.onNode(hasScrollAction()).performScrollToNode(hasText("Play"))
            compose.onNodeWithText("Play").performClick()
            compose.runOnIdle{assertEquals(expected.map{it.id} to 0,requested)}
        }
        try {
            insert(a)
            compose.setContent{
                val english=remember{Configuration(context.resources.configuration).apply{setLocales(LocaleList(Locale.US))}}
                CompositionLocalProvider(LocalAppearance provides Appearance.IOS18,LocalConfiguration provides english){
                    MaterialTheme{
                        LibraryScreen(onPlay={tracks,index->requested=tracks.map{it.id} to index},
                            onSources={error("Projection test must not connect a provider")},onEnqueue={_,_->},
                            currentTrackId=null,classicDockInset=116.dp)
                    }
                }
            }
            waitText("Songs")
            compose.onNodeWithText("Songs").performClick()
            compose.onNodeWithContentDescription("Sort").performClick()
            compose.onNodeWithText("Queue").performClick()
            compose.onNodeWithContentDescription("Filter by source").performClick()
            compose.onNodeWithText(source).performClick()
            waitText(a.first().title)
            backToHome()
            // Every track in this Home scope belongs to the album. The old effect keys
            // never changed across this navigation and left the album projection empty.
            openAlbum(albumA)
            assertMembers(a)
            backToHome()
            insert(b)
            // Both the return to Home and the later changed membership must publish
            // their own projection; no row from the other album may leak through.
            openAlbum(albumB)
            assertMembers(b,a)
            backToHome()
            openAlbum(albumA)
            assertMembers(a,b)
        } finally {
            runBlocking{(a+b).forEach{store.forgetMetadata(it.id)}}
            prefs.edit().apply{if(oldSort==null)remove("sort") else putString("sort",oldSort)}.apply()
        }
    }
}
