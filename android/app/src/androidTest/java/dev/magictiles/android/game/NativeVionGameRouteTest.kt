package dev.magictiles.android.game

import android.graphics.Rect
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.Window
import android.view.WindowInsets
import android.view.accessibility.AccessibilityNodeInfo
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
import java.util.concurrent.ConcurrentLinkedQueue
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

/** Fresh offline emulator only; exercises real menu, drill-down, note playback and guest score store. */
@RunWith(AndroidJUnit4::class)
class NativeVionGameRouteTest {
    // The production board continuously owns the Android frame clock. Avoid Espresso/Compose idle
    // synchronization here, including when a rendered Ready tile is waiting for its first touch.
    private val instrumentation get()=InstrumentationRegistry.getInstrumentation()
    private val context get()=instrumentation.targetContext
    private val automation get()=instrumentation.uiAutomation
    private val fixture get()=File(context.filesDir,"vion-game-qa")
    private val history get()=GameProgress.get(context).history(null)
    private fun setup(case:String?=null) {
        val args=InstrumentationRegistry.getArguments()
        org.junit.Assume.assumeTrue(if(case==null)args.getString("vionGameRoute")=="1"
            else args.getString("vionRemainingCase")==case)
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
    private fun observed(line:String) {
        File(fixture,"board-observer.log").appendText("${SystemClock.uptimeMillis()} $line\n")
    }

    @Suppress("DEPRECATION")
    private fun snapshot():List<RouteBoardObserver.Node> {
        val root=automation.rootInActiveWindow ?: return emptyList()
        val nodes=mutableListOf<RouteBoardObserver.Node>()
        var count=0
        fun visit(node:AccessibilityNodeInfo) {
            try {
                check(++count<=2048){"Unexpectedly large accessibility tree"}
                val bounds=Rect().also(node::getBoundsInScreen)
                RouteBoardObserver.node(context.packageName,node.packageName?.toString().orEmpty(),node.isVisibleToUser,
                    node.text?.toString().orEmpty(),node.contentDescription?.toString().orEmpty(),node.isEnabled,node.isSelected,node.isChecked,
                    bounds.left,bounds.top,bounds.right,bounds.bottom)?.let(nodes::add)
                for(i in 0 until node.childCount)node.getChild(i)?.let(::visit)
            }finally{node.recycle()}
        }
        visit(root)
        return nodes
    }

    private fun until(label:String,timeoutMs:Long=45_000,condition:(List<RouteBoardObserver.Node>)->Boolean):List<RouteBoardObserver.Node> {
        val deadline=SystemClock.uptimeMillis()+timeoutMs
        var nodes:List<RouteBoardObserver.Node>
        do {
            nodes=snapshot()
            if(condition(nodes))return nodes
            SystemClock.sleep(40)
        }while(SystemClock.uptimeMillis()<deadline)
        val current=nodes.filter{it.text.isNotEmpty()||it.description.isNotEmpty()}
            .joinToString(limit=48){ "${it.text}/${it.description}(enabled=${it.enabled},selected=${it.selected},checked=${it.checked})" }
        observed("missing $label current=$current")
        error("Timed out waiting for $label. Actual visible app labels: $current")
    }

    private fun requireText(label:String,merged:Boolean=false,enabled:Boolean=false):RouteBoardObserver.Node {
        val nodes=until("text $label"){RouteBoardObserver.target(it,label,false,merged,enabled)!=null}
        return checkNotNull(RouteBoardObserver.target(nodes,label,false,merged,enabled))
    }

    private fun requireDescription(label:String,timeoutMs:Long=20_000):RouteBoardObserver.Node {
        val nodes=until("enabled control $label",timeoutMs){RouteBoardObserver.target(it,label,true,false,true)!=null}
        return checkNotNull(RouteBoardObserver.target(nodes,label,true,false,true))
    }

    private fun tap(node:RouteBoardObserver.Node) {
        check(node.enabled)
        val now=SystemClock.uptimeMillis()
        for(action in listOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP)) {
            val event=MotionEvent.obtain(now,SystemClock.uptimeMillis(),action,node.x,node.y,0)
            try {
                event.source=InputDevice.SOURCE_TOUCHSCREEN
                check(automation.injectInputEvent(event,true)){"Actual touch failed for ${node.text}/${node.description}"}
            }finally{event.recycle()}
        }
        observed("touch ${node.text}/${node.description} bounds=[${node.left},${node.top},${node.right},${node.bottom}] center=[${node.x},${node.y}]")
    }

    private fun choose(track:Track) {
        tap(requireText("Choose your song",merged=true,enabled=true))
        tap(requireText(track.title,merged=true,enabled=true))
        waitSong(track)
    }
    private fun waitSong(track:Track) {
        until("playable ${track.title}"){nodes->
            nodes.count{it.textIs(track.title,true)}==1 &&
                nodes.count{it.textIs("Play",false)&&it.enabled}==1 &&
                nodes.none{it.textIs("Analyzing ${track.title}",true)}
        }
    }
    private fun engine(track:Track,label:String) {
        tap(requireDescription("Open game settings"))
        tap(requireText(label,enabled=true))
        until("selected $label engine"){nodes->nodes.any{it.textIs(label,false)&&it.activeChoice()}}
        tap(requireDescription("Open play"))
        waitSong(track)
    }
    private fun difficulty(track:Track,label:String) {
        tap(requireText(label,enabled=true))
        waitSong(track)
        until("selected $label difficulty"){nodes->nodes.any{it.textIs(label,false)&&it.activeChoice()}}
    }
    private fun attempts()=runBlocking { history.first() }
    private fun startAndMiss(track:Track,level:Difficulty,bank:String,revision:String,
                             nativeNotes:JSONArray,custom:Boolean,role:String,exitToMenu:Boolean=true):JSONObject {
        val known=attempts().map{it.id}.toSet()
        waitSong(track)
        assertFalse(snapshot().any{it.textIs("Phonon DSP analysis (neural model unavailable).",false)})
        tap(requireText("Play",enabled=true))
        // Real UI start; no fake clock/score or track URI. No touches until first natural miss.
        tap(requireDescription("Start"))
        val attempt=runBlocking { withTimeout(30_000) {
            history.first{rows->rows.any{it.id !in known && it.fingerprint==track.id}}
                .first{it.id !in known && it.fingerprint==track.id}
        }}
        requireText("MISS")
        observed("natural MISS $role")
        assertEquals("selected bank",bank,attempt.engine)
        assertEquals("selected level",level.title,attempt.difficulty)
        assertEquals("custom score category",custom,attempt.custom)
        assertNull(attempt.owner)
        assertTrue(attempt.misses>=1)
        assertFalse(attempt.completed)
        val expected=ProgressRules.chartKey(notes(nativeNotes),level,bank,revision)
        assertEquals("all note fields/order/timing are compared by production score identity",expected,attempt.chartKey)
        if(exitToMenu){
            tap(requireText("Exit",enabled=true))
            waitSong(track)
        }
        return JSONObject().put("role",role).put("expectedNoteCount",nativeNotes.length())
            .put("expectedChartKey",expected).put("observed",attempt.serialized())
    }

    private fun selection()=context.getSharedPreferences("rhythm-game",0).getString("difficulty",null)
    private fun bankSetting()=context.getSharedPreferences("interface",0).getString("engine",null)

    private fun physicalHard() {
        assertEquals("NORMAL",selection())
        tap(requireText("Hard",enabled=true))
        // App-owned mode written by setDifficulty after the real tap. Android's passive text label
        // does not inherit the select/check state of the enclosing Material FilterChip.
        until("production Hard preference"){selection()=="HARD"}
        observed("production selection HARD")
    }

    private fun physicalPhonon() {
        assertEquals("Adaptive",bankSetting())
        tap(requireDescription("Open game settings"))
        tap(requireText("Phonon",enabled=true))
        until("production Phonon preference"){bankSetting()=="Phonon"}
        observed("production engine Phonon")
        tap(requireDescription("Open play"))
    }

    private fun saveScopedReceipt(case:String,row:JSONObject) {
        File(fixture,"remaining-$case.json").writeText(row.put("case",case).toString())
    }

    private fun verifyRemainingSignedRoute(case:String,level:Difficulty,bank:String,
                                           revision:String,source:String,custom:Boolean) {
        setup(case)
        assertTrue("Use one fresh guest app for one remaining case",attempts().isEmpty())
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
        val authoredNotes=notes(authored.getJSONArray("notes"))
        assertEquals(authoredNotes,VionDocuments.savedForGame(context,track,Difficulty.NORMAL,"Adaptive"))
        assertEquals(authoredNotes,VionDocuments.savedForGame(context,track,Difficulty.NORMAL,"Phonon"))
        val reference=golden.getJSONObject(source)
        val nativeNotes=reference.getJSONArray("notes")
        var dspControl:String?=null
        if(case=="adaptive-hard"){
            assertNull(VionDocuments.savedForGame(context,track,Difficulty.HARD,"Adaptive"))
        }else if(case=="phonon-hybrid"){
            // Ordinary bank removal, fixture-only. The other bank's signed map must remain intact.
            VionDocuments.clear(context,track,Difficulty.NORMAL,false,"Phonon")
            assertEquals(authoredNotes,VionDocuments.savedForGame(context,track,Difficulty.NORMAL,"Adaptive"))
            assertNull(VionDocuments.savedForGame(context,track,Difficulty.NORMAL,"Phonon"))
            assertEquals("Hybrid",reference.getString("actualBackend"))
            val dsp=golden.getJSONObject("phononNormalDsp")
            assertEquals("DSP fallback",dsp.getString("actualBackend"))
            dspControl=ProgressRules.chartKey(notes(dsp.getJSONArray("notes")),level,bank,revision)
            assertNotEquals("Even equal-length DSP notes must not masquerade as Hybrid",dspControl,
                ProgressRules.chartKey(notes(nativeNotes),level,bank,revision))
        }
        ActivityScenario.launch(MainActivity::class.java).use {
            choose(track)
            if(level==Difficulty.HARD)physicalHard()
            if(bank=="Phonon")physicalPhonon()
            waitSong(track)
            assertEquals(level.name,selection())
            assertEquals(bank,bankSetting())
            val row=startAndMiss(track,level,bank,revision,nativeNotes,custom,case,exitToMenu=false)
            assertTrue(row.getJSONObject("observed").getDouble("wall")>0.0)
            assertEquals(level.name,selection())
            assertEquals(bank,bankSetting())
            saveScopedReceipt(case,row
                .put("referenceCommit",golden.getString("referenceCommit"))
                .put("nativeVionSha256",authored.getString("artifactFileSha256"))
                .put("nativeAuthor",authored.getString("author"))
                .put("audioSha256",track.id)
                .put("nativeBackend",if(custom)"Signed authored" else reference.getString("actualBackend"))
                .put("excludedNativeDspKey",dspControl)
                .put("observedDifficulty",selection()).put("observedEngine",bankSetting()))
        }
    }

    @Test fun adaptiveHardGeneratedAfterPhysicalDifficultyChange() =
        verifyRemainingSignedRoute("adaptive-hard",Difficulty.HARD,"Adaptive","2","adaptiveHard",false)

    @Test fun phononNormalUsesSavedSignedChartAfterPhysicalEngineChange() =
        verifyRemainingSignedRoute("phonon-saved",Difficulty.NORMAL,"Phonon","p1","authored",true)

    @Test fun phononNormalUsesNativeHybridWithOnlyWrongBankSaved() =
        verifyRemainingSignedRoute("phonon-hybrid",Difficulty.NORMAL,"Phonon","p2","phononNormal",false)

    @Test fun silentHardClearsSelectionAndReturnsFromRealChooserWithoutScore() {
        val case="silent-hard"
        setup(case)
        val track=silentFixture("Silent isolated fixture",8)
        val before=attempts()
        assertTrue("Use one fresh guest app for one remaining case",before.isEmpty())
        assertNotNull(VionDocuments.savedForGame(context,track,Difficulty.NORMAL,"Adaptive"))
        assertNull(VionDocuments.savedForGame(context,track,Difficulty.HARD,"Adaptive"))
        ActivityScenario.launch(MainActivity::class.java).use {
            choose(track)
            tap(requireText("Play",enabled=true))
            requireDescription("Start")
            observed("Saved Silent Normal reached actual Ready")
            // Separate independent receipt already covers physical on-screen Exit; no claim about it here.
            val down=SystemClock.uptimeMillis()
            for(action in listOf(KeyEvent.ACTION_DOWN,KeyEvent.ACTION_UP))
                check(automation.injectInputEvent(KeyEvent(down,SystemClock.uptimeMillis(),action,KeyEvent.KEYCODE_BACK,0),true))
            waitSong(track)
            physicalHard()
            requireText("No playable attacks were detected in this audio.")
            fun emptyMenu():List<RouteBoardObserver.Node> =
                until("Hard menu with no selected track or Start"){nodes->
                    nodes.any{it.textIs("Choose your song",true)} &&
                        nodes.any{it.textIs("Play",false)&&it.enabled} &&
                        nodes.none{it.textIs(track.title,true)||it.description=="Start"||it.textIs("MISS",false)||
                            it.textIs("Import audio",false)}
                }
            emptyMenu()
            tap(requireText("Play",enabled=true))
            requireText("Import audio",enabled=true)
            requireText(track.title,merged=true,enabled=true)
            val actual=snapshot()
            assertFalse("Chooser must not open the Ready button",actual.any{it.description=="Start"})
            assertFalse(actual.any{it.textIs("MISS",false)})
            tap(requireText("Close",enabled=true))
            emptyMenu()
            val after=attempts()
            assertEquals("No added or mutated score row",before,after)
            assertEquals("HARD",selection())
            saveScopedReceipt(case,JSONObject().put("audioSha256",track.id)
                .put("observedDifficulty",selection()).put("observedEngine",bankSetting())
                .put("normalReady",true).put("hardNoPlayableAttacks",true)
                .put("chooserOpened",true).put("returnedToUnselectedMenu",true)
                .put("noStart",true).put("guestScoreRowsBefore",before.size).put("guestScoreRowsAfter",after.size)
                .put("guestScoresUnchanged",true))
        }
    }

    @Test fun realSoloRouteKeepsSignedVionPrecedenceAndScoreIdentityScoped() {
        setup()
        observed("begin route")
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
    private fun silentFixture(title:String,seconds:Int):Track {
        val silence=File(fixture,"silent-test-$seconds.wav")
        val rate=22050
        val frames=seconds*rate
        val bytes=ByteBuffer.allocate(44+2*frames).order(ByteOrder.LITTLE_ENDIAN)
        bytes.put("RIFF".toByteArray()).putInt(36+2*frames).put("WAVEfmt ".toByteArray())
            .putInt(16).putShort(1).putShort(1).putInt(rate).putInt(2*rate).putShort(2).putShort(16)
            .put("data".toByteArray()).putInt(2*frames)
        silence.writeBytes(bytes.array())
        val track=runBlocking{ LibraryStore.get(context).importVerifiedFile(Uri.fromFile(silence),
            silence.name,title,"QA",1000L*seconds) }
        val n=Difficulty.NORMAL
        VionDocuments.save(context,track,StudioMap(n,listOf(Tile(0,.60,0,0.0,n.speed))),"",false,"Adaptive")
        return track
    }

    @Test fun physicalReadyExitLeavesTheRunningBoard() {
        setup()
        observed("begin independent Ready Exit hit probe")
        val track=silentFixture("Silent hit-target fixture",9)
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            choose(track)
            tap(requireText("Play",enabled=true))
            requireDescription("Start")
            val exit=requireDescription("Exit")
            val dispatched=ConcurrentLinkedQueue<JSONObject>()
            val proof=JSONObject().put("targetBounds",JSONArray(listOf(exit.left,exit.top,exit.right,exit.bottom)))
                .put("tapCenter",JSONArray(listOf(exit.x.toDouble(),exit.y.toDouble())))
            lateinit var original:Window.Callback
            lateinit var probe:Window.Callback
            scenario.onActivity{activity->
                val decor=activity.window.decorView
                val p=IntArray(2).also(decor::getLocationOnScreen)
                val insets=decor.rootWindowInsets
                val geometry=JSONArray(listOf(p[0],p[1],decor.width,decor.height))
                proof.put("decorXYWidthHeight",geometry).put("densityDpi",decor.resources.displayMetrics.densityDpi)
                if(Build.VERSION.SDK_INT>=30 && insets!=null) {
                    fun pack(type:Int):JSONArray=insets.getInsets(type).run{JSONArray(listOf(left,top,right,bottom))}
                    proof.put("statusBars",pack(WindowInsets.Type.statusBars()))
                        .put("tappableElement",pack(WindowInsets.Type.tappableElement()))
                        .put("mandatorySystemGestures",pack(WindowInsets.Type.mandatorySystemGestures()))
                        .put("displayCutout",pack(WindowInsets.Type.displayCutout()))
                }
                original=checkNotNull(activity.window.callback)
                probe=object:Window.Callback by original {
                    override fun dispatchTouchEvent(event:MotionEvent):Boolean {
                        // Do not transform, duplicate, reroute, or consume; preserve the app's return.
                        val action=event.actionMasked
                        val x=event.rawX.toDouble()
                        val y=event.rawY.toDouble()
                        val handled=original.dispatchTouchEvent(event)
                        if(action==MotionEvent.ACTION_DOWN||action==MotionEvent.ACTION_UP||action==MotionEvent.ACTION_CANCEL)
                            dispatched.add(JSONObject().put("action",action).put("rawX",x).put("rawY",y).put("appHandled",handled))
                        return handled
                    }
                }
                activity.window.callback=probe
            }
            var returned=false
            try {
                tap(exit)
                // No key/back fallbacks: this separate test must exercise the actual painted Exit target.
                waitSong(track)
                returned=true
            }finally{
                scenario.onActivity{if(it.window.callback===probe)it.window.callback=original}
                proof.put("physicallyReturnedToMenu",returned)
                    .put("windowDeliveredEvents",JSONArray(dispatched.toList()))
                File(fixture,"ready-exit-probe.json").writeText(proof.toString())
                observed("Ready Exit window delivery="+proof.getJSONArray("windowDeliveredEvents"))
            }
            check(dispatched.any{it.getInt("action")==MotionEvent.ACTION_DOWN}&&
                dispatched.any{it.getInt("action")==MotionEvent.ACTION_UP}){"Activity must receive physical DOWN and UP"}
            observed("Ready Exit physically returned to menu")
        }
    }

    @Test fun missingChartAndUnplayableFallbackCannotStartOldNormalTiles() {
        setup()
        observed("begin no-stale fixture")
        val track=silentFixture("Silent scoped fixture",8)
        val ids=attempts().map{it.id}.toSet()
        ActivityScenario.launch(MainActivity::class.java).use {
            choose(track)
            tap(requireText("Play",enabled=true))
            requireDescription("Start")
            observed("Ready on playable Silent Normal")
            // Dedicated physicalReadyExitLeavesTheRunningBoard covers the actual on-screen button.
            // Here real Android Back independently brings us back to test chart scope.
            val down=SystemClock.uptimeMillis()
            for(action in listOf(KeyEvent.ACTION_DOWN,KeyEvent.ACTION_UP))
                check(automation.injectInputEvent(KeyEvent(down,SystemClock.uptimeMillis(),action,KeyEvent.KEYCODE_BACK,0),true))
            observed("Android Back from Ready in no-stale chart test")
            waitSong(track)

            tap(requireText("Hard",enabled=true))
            requireText("No playable attacks were detected in this audio.")
            requireText("Choose your song",merged=true)
            until("selected Hard difficulty"){nodes->nodes.any{it.textIs("Hard",false)&&it.activeChoice()}}
            tap(requireText("Play",enabled=true))
            requireText("Import audio",enabled=true)
            val actual=snapshot()
            assertFalse("Chooser must not open the Ready button",actual.any{it.description=="Start"})
            assertFalse(actual.any{it.textIs("MISS",false)})
            assertEquals(ids,attempts().map{it.id}.toSet())
            observed("Blocked invalid Hard; showed chooser and unchanged guest rows")
        }
        File(fixture,"no-stale-tiles.json").writeText(JSONObject().put("audioSha256",track.id)
            .put("savedNormalReachedReady",true).put("hardMissingRemainedInSongChooser",true)
            .put("noNewScoreRow",true).toString())
    }
}
