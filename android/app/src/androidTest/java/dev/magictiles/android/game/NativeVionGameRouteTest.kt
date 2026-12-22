package dev.magictiles.android.game

import android.net.Uri
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isEnabled
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.MainActivity
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.model.Track
import dev.magictiles.android.settings.AccountClient
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Fresh offline emulator only; exercises real menu, drill-down, note playback and guest score store. */
@RunWith(AndroidJUnit4::class)
class NativeVionGameRouteTest {
    @get:Rule val ui=createEmptyComposeRule()
    private val context get()=InstrumentationRegistry.getInstrumentation().targetContext
    private val fixture get()=File(context.filesDir,"vion-game-qa")
    private val history get()=GameProgress.get(context).history(null)
    private fun setup() {
        org.junit.Assume.assumeTrue(InstrumentationRegistry.getArguments().getString("vionGameRoute")=="1")
        assertNull("Only an offline guest fixture may run",AccountClient.get(context).profile.value)
        assertTrue(context.getSharedPreferences("interface",0).edit().putBoolean("intro.v1",true)
            .putString("language","en").putString("style","Legacy").putString("engine","Adaptive").commit())
        assertTrue(context.getSharedPreferences("magic.settings",0).edit().putBoolean("startupMusic",false).commit())
        assertTrue(context.getSharedPreferences("rhythm-game",0).edit().putString("difficulty","NORMAL")
            .putBoolean("haptics",false).commit())
    }
    private fun notes(a:JSONArray)=List(a.length()){ index->
        val n=a.getJSONObject(index)
        val bends=n.getJSONArray("bends")
        Tile(n.getInt("id"),n.getDouble("time"),n.getInt("lane"),n.getDouble("hold"),n.getDouble("scrollSpeed"),
            List(bends.length()){bends.getDouble(it)},n.getBoolean("chord"))
    }
    private fun waitText(text:String, count:Int=1) {
        ui.waitUntil(45_000){ui.onAllNodesWithText(text).fetchSemanticsNodes().size==count}
    }
    private fun choose(track:Track) {
        waitText("Choose your song")
        ui.onNodeWithText("Choose your song").performClick()
        waitText(track.title)
        ui.onNodeWithText(track.title).performClick()
        waitSong(track)
    }
    private fun waitSong(track:Track) {
        ui.waitUntil(45_000){
            ui.onAllNodesWithText(track.title).fetchSemanticsNodes().size==1 &&
                ui.onAllNodes(hasText("Play") and isEnabled()).fetchSemanticsNodes().size==1 &&
                ui.onAllNodesWithText("Analyzing ${track.title}").fetchSemanticsNodes().isEmpty()
        }
    }
    private fun engine(track:Track,label:String) {
        ui.onNodeWithContentDescription("Open game settings").performClick()
        waitText(label)
        ui.onNodeWithText(label).performClick().assertIsSelected()
        ui.onNodeWithContentDescription("Open play").performClick()
        waitSong(track)
    }
    private fun difficulty(track:Track,label:String) {
        waitText(label)
        ui.onNodeWithText(label).performClick()
        waitSong(track)
        ui.onNodeWithText(label).assertIsSelected()
    }
    private fun attempts()=runBlocking { history.first() }
    private fun startAndMiss(track:Track,level:Difficulty,bank:String,revision:String,
                             nativeNotes:JSONArray,custom:Boolean,role:String):JSONObject {
        val known=attempts().map{it.id}.toSet()
        waitSong(track)
        assertEquals(0,ui.onAllNodesWithText("Phonon DSP analysis (neural model unavailable).")
            .fetchSemanticsNodes().size)
        ui.onNodeWithText("Play").performClick()
        ui.waitUntil(20_000) {
            ui.onAllNodes(androidx.compose.ui.test.hasContentDescription("Start") and isEnabled())
                .fetchSemanticsNodes().size==1
        }
        // Real UI start; no fake clock/score or track URI. No touches until first natural miss.
        ui.onNodeWithContentDescription("Start").assertIsEnabled().performClick()
        val attempt=runBlocking { withTimeout(30_000) {
            history.first{rows->rows.any{it.id !in known && it.fingerprint==track.id}}
                .first{it.id !in known && it.fingerprint==track.id}
        }}
        waitText("MISS")
        assertEquals("selected bank",bank,attempt.engine)
        assertEquals("selected level",level.title,attempt.difficulty)
        assertEquals("custom score category",custom,attempt.custom)
        assertNull(attempt.owner)
        assertTrue(attempt.misses>=1)
        assertFalse(attempt.completed)
        val expected=ProgressRules.chartKey(notes(nativeNotes),level,bank,revision)
        assertEquals("all note fields/order/timing are compared by production score identity",expected,attempt.chartKey)
        ui.onNodeWithText("Exit").performClick()
        waitSong(track)
        return JSONObject().put("role",role).put("expectedNoteCount",nativeNotes.length())
            .put("expectedChartKey",expected).put("observed",attempt.serialized())
    }
    @Test fun realSoloRouteKeepsSignedVionPrecedenceAndScoreIdentityScoped() {
        setup()
        val golden=JSONObject(File(fixture,"selection-goldens.json").readText())
        val authored=golden.getJSONObject("authored")
        val track=runBlocking{
            val doc=VionDocuments.inspect(context,Uri.fromFile(File(fixture,"ios-export.vion")))
            try{
                assertEquals(authored.getString("author"),doc.signer)
                assertEquals(listOf(Difficulty.NORMAL),doc.maps.map{it.mode})
                VionDocuments.install(context,doc)
            }finally{doc.clean()}
        }
        assertEquals(authored.getString("audioSha256"),track.id)
        val out=JSONArray()
        fun record(row:JSONObject) {
            out.put(row)
            File(fixture,"game-selection.json").writeText(
                JSONObject().put("referenceCommit",golden.getString("referenceCommit"))
                    .put("nativeVionSha256",authored.getString("artifactFileSha256"))
                    .put("nativeAuthor",authored.getString("author"))
                    .put("audioSha256",track.id).put("observedRoutes",out).toString())
        }
        ActivityScenario.launch(MainActivity::class.java).use {
            choose(track)
            record(startAndMiss(track,Difficulty.NORMAL,"Adaptive","2",authored.getJSONArray("notes"),
                true,"adaptive-normal-authored"))

            difficulty(track,"Hard")
            val adaptive=golden.getJSONObject("adaptiveHard")
            record(startAndMiss(track,Difficulty.HARD,"Adaptive","2",adaptive.getJSONArray("notes"),
                false,"adaptive-hard-generated-wrong-difficulty"))

            difficulty(track,"Normal")
            engine(track,"Phonon")
            record(startAndMiss(track,Difficulty.NORMAL,"Phonon","p1",authored.getJSONArray("notes"),
                true,"phonon-normal-authored"))

            // Remove only this bank through the normal chart API. Keep other bank as decoy.
            VionDocuments.clear(context,track,Difficulty.NORMAL,false,"Phonon")
            assertNotNull(VionDocuments.savedForGame(context,track,Difficulty.NORMAL,"Adaptive"))
            assertNull(VionDocuments.savedForGame(context,track,Difficulty.NORMAL,"Phonon"))
            engine(track,"Adaptive")
            engine(track,"Phonon")
            val phonon=golden.getJSONObject("phononNormal")
            assertEquals("Hybrid",phonon.getString("actualBackend"))
            record(startAndMiss(track,Difficulty.NORMAL,"Phonon","p2",phonon.getJSONArray("notes"),
                false,"phonon-normal-generated-wrong-bank"))
        }
        assertEquals(4,out.length())
        assertEquals(4,(0 until out.length()).map{out.getJSONObject(it).getString("expectedChartKey")}.distinct().size)
    }
    @Test fun missingChartAndUnplayableFallbackCannotStartOldNormalTiles() {
        setup()
        val silence=File(fixture,"silent-test.wav")
        val rate=22050
        val frames=8*rate
        val bytes=ByteBuffer.allocate(44+2*frames).order(ByteOrder.LITTLE_ENDIAN)
        bytes.put("RIFF".toByteArray()).putInt(36+2*frames).put("WAVEfmt ".toByteArray())
            .putInt(16).putShort(1).putShort(1).putInt(rate).putInt(2*rate).putShort(2).putShort(16)
            .put("data".toByteArray()).putInt(2*frames)
        silence.writeBytes(bytes.array())
        val track=runBlocking{ LibraryStore.get(context).importVerifiedFile(Uri.fromFile(silence),
            silence.name,"Silent scoped fixture","QA",8000L) }
        val n=Difficulty.NORMAL
        VionDocuments.save(context,track,StudioMap(n,listOf(Tile(0,.60,0,0.0,n.speed))),"",false,"Adaptive")
        val ids=attempts().map{it.id}.toSet()
        ActivityScenario.launch(MainActivity::class.java).use {
            choose(track)
            ui.onNodeWithText("Play").performClick()
            ui.waitUntil(15_000){ui.onAllNodes(androidx.compose.ui.test.hasContentDescription("Start") and isEnabled())
                .fetchSemanticsNodes().size==1}
            ui.onNodeWithContentDescription("Exit").performClick()
            waitSong(track)

            ui.onNodeWithText("Hard").performClick()
            waitText("No playable attacks were detected in this audio.")
            waitText("Choose your song")
            ui.onNodeWithText("Hard").assertIsSelected()
            ui.onNodeWithText("Play").performClick()
            ui.onNodeWithText("Import audio").assertIsEnabled()
            ui.onNodeWithContentDescription("Start").assertDoesNotExist()
            ui.onAllNodesWithText("MISS").assertCountEquals(0)
            assertEquals(ids,attempts().map{it.id}.toSet())
        }
        File(fixture,"no-stale-tiles.json").writeText(JSONObject().put("audioSha256",track.id)
            .put("savedNormalReachedReady",true).put("hardMissingRemainedInSongChooser",true)
            .put("noNewScoreRow",true).toString())
    }
}
