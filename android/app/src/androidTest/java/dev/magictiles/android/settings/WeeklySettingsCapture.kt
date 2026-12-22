package dev.magictiles.android.settings

import android.content.Context
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.ColorSpace
import android.os.Build
import android.os.LocaleList
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.dp
import androidx.core.view.WindowCompat
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.MagicAppleScheme
import dev.magictiles.android.MagicSpectrumScheme
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.security.MessageDigest
import java.util.TimeZone
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Opt-in actual Android compositor capture of the production SettingsContent.
 * This captures the three *closed* Settings reference scenes, not Recap motion.
 *
 * CI feeds the signed fixture input to a fresh emulator (never a personal
 * device), not a screenshot displayed inside the app. It independently sets
 * exact 1206x2622/480dpi and locale/clock before instrumentation is launched.
 */
@RunWith(AndroidJUnit4::class)
class WeeklySettingsCapture {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    @Test fun recordProductionSettingsAllThreeAppearances() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        assumeTrue("Run only in paired-native-reference lane",
            InstrumentationRegistry.getArguments().getString("pairedWeekly")=="1")
        val activity = compose.activity
        val root = File(activity.filesDir,"parity-weekly")
        val input = File(root,"input")
        val targets = JSONObject(File(input,"paired-spec.json").readText())
        val metrics = JSONObject(File(input,"weekly-layout-metrics.json").readText())
        val fixture = WeeklyParityFixture.load(File(input,"ios-e07a2c2-fixtures.json"),File(input,"weekly-native-art"))
        val width=targets.getJSONArray("viewport").getInt(0)
        val height=targets.getJSONArray("viewport").getInt(1)
        val density=targets.getInt("scale")
        assertEquals(1206,width); assertEquals(2622,height); assertEquals(3,density)
        assertEquals(480,activity.resources.displayMetrics.densityDpi)
        assertEquals(1f,activity.resources.configuration.fontScale,0f)
        assertEquals(width.toDouble()/density,metrics.getDouble("width"),0.01)
        assertEquals(height.toDouble()/density,metrics.getDouble("height"),0.01)
        assertEquals(targets.getString("timezone"),metrics.getString("timeZone"))
        assertEquals(targets.getString("timezone"),TimeZone.getDefault().id.let{if(it=="Etc/UTC")"UTC" else it})
        val safeTop=metrics.getDouble("safeTop").toFloat().dp
        val safeBottom=metrics.getDouble("safeBottom").toFloat().dp
        val safeLeft=metrics.getDouble("safeLeft").toFloat().dp
        val safeRight=metrics.getDouble("safeRight").toFloat().dp

        val p=activity.getSharedPreferences("parity-weekly-preview",Context.MODE_PRIVATE)
        assertTrue(p.edit().clear().putBoolean("weeklyCompare",true)
            .putBoolean("weeklyHours",false).putBoolean("weeklyMotion",true).commit())
        val appearance=mutableStateOf(Appearance.Spectrum)
        val reader=fixture.reader()
        val locale=targets.getString("locale")
        val config=Configuration(activity.resources.configuration).apply {setLocales(LocaleList.forLanguageTags(locale))}
        compose.runOnIdle {
            WindowCompat.setDecorFitsSystemWindows(activity.window,false)
            WindowCompat.getInsetsController(activity.window, activity.window.decorView).apply {
                isAppearanceLightStatusBars=false
                isAppearanceLightNavigationBars=false
            }
        }
        compose.setContent {
            val current=appearance.value
            CompositionLocalProvider(LocalConfiguration provides config, LocalAppearance provides current) {
                val look=if(current==Appearance.Spectrum)MagicSpectrumScheme else MagicAppleScheme
                MaterialTheme(colorScheme=look) {
                    Surface(Modifier.fillMaxSize(),color=skin().base) {
                        Box(Modifier.fillMaxSize().padding(start=safeLeft,top=safeTop,end=safeRight,bottom=safeBottom)) {
                            key(current) {
                                SettingsContent(fixture.profile,p,false,{appearance.value=it},{},
                                    weeklyReader=reader)
                            }
                        }
                    }
                }
            }
        }
        val editions=listOf("spectrum" to Appearance.Spectrum,"classic" to Appearance.IOS18,"liquid" to Appearance.IOS26)
        val destination=File(root,"android")
        assertTrue(destination.isDirectory||destination.mkdirs())
        val cases=JSONArray()
        val hashes=mutableSetOf<String>()
        val rows=targets.getJSONArray("cases")
        for((slug,look) in editions) {
            val id="weekly-$slug-settings"
            val spec=(0 until rows.length()).map(rows::getJSONObject).single{it.getString("id")==id}
            assertEquals(look.label,spec.getString("theme"))
            compose.runOnIdle { appearance.value=look }
            compose.onNodeWithTag("weekly.reveal.handle").assertIsDisplayed()
            compose.onNodeWithTag("music.appearance.${look.ordinal}").assertIsSelected()
            compose.waitForIdle()
            instrumentation.waitForIdleSync()
            // Compose idle is not a display-presentation barrier. Observe the actual
            // unchanged app background just inside the approved owned canvas; never
            // accept a prior-theme screen or paint a test-only marker into its pixels.
            val rectangle=spec.getJSONArray("owned")
            val x=rectangle.getInt(0)+4
            val y=rectangle.getInt(1)+4
            val expected=Skin(look).base.toArgb()
            var latest:Bitmap?=null
            var attempts=0
            while(latest==null && attempts<6){
                attempts++
                val committed=CountDownLatch(1)
                instrumentation.runOnMainSync {
                    val decor=activity.window.decorView
                    check(decor.isHardwareAccelerated) { "Expected the hardware-rendered app window" }
                    decor.viewTreeObserver.registerFrameCommitCallback { committed.countDown() }
                    decor.postInvalidateOnAnimation()
                }
                assertTrue("Actual window did not submit a frame for ${look.label}",committed.await(4,TimeUnit.SECONDS))
                val candidate=requireNotNull(instrumentation.uiAutomation.takeScreenshot())
                check(candidate.width==width && candidate.height==height)
                val probe=if(candidate.config==Bitmap.Config.HARDWARE) {
                    val readable=requireNotNull(candidate.copy(Bitmap.Config.ARGB_8888,false))
                    try { readable.getPixel(x,y) } finally { readable.recycle() }
                } else candidate.getPixel(x,y)
                if(probe==expected)latest=candidate else candidate.recycle()
            }
            val photo=checkNotNull(latest) { "Current compositor did not present ${look.label}; refusing wrong-theme pixels" }
            val witness=JSONObject().put("selected",look.ordinal).put("x",x).put("y",y)
                .put("argb",Integer.toHexString(expected)).put("committed_attempts",attempts)
            val fname="$id.png"; val target=File(destination,fname)
            try{
                assertEquals(width,photo.width);assertEquals(height,photo.height)
                val space=requireNotNull(photo.colorSpace){"Capture must report its actual colorspace"}
                assertTrue("Fixture expects an sRGB Android compositor, got $space",
                    space==ColorSpace.get(ColorSpace.Named.SRGB)||space.isSrgb)
                target.outputStream().use{assertTrue(photo.compress(Bitmap.CompressFormat.PNG,100,it))}
            } finally { photo.recycle() }
            val digest=MessageDigest.getInstance("SHA-256").digest(target.readBytes())
                .joinToString(""){"%02x".format(it)}
            check(hashes.add(digest)) { "Same frame cannot witness multiple different Settings themes" }
            val image=JSONObject().put("t_us",0).put("png",fname).put("sha256",digest)
            cases.put(JSONObject().put("id",id).put("theme",look.label)
                .put("state_sha256",spec.getString("state_sha256")).put("reduced_motion",false)
                .put("presentation_witness",witness).put("frames",JSONArray().put(image)))
        }
        val androidRevision=requireNotNull(InstrumentationRegistry.getArguments().getString("pairAndroidCommit"))
        require(Regex("[a-f0-9]{40}").matches(androidRevision))
        val result=JSONObject().put("schema",1).put("platform","android").put("commit",androidRevision)
            .put("fixture_sha256",targets.getString("fixture_sha256"))
            .put("locale",locale).put("timezone",targets.getString("timezone"))
            .put("scale",density).put("viewport",JSONArray(listOf(width,height)))
            .put("device",Build.MODEL).put("os_build",Build.FINGERPRINT)
            .put("renderer","Android UiAutomation composition PNG").put("unprofiled_color_space","sRGB")
            .put("cases",cases)
        File(destination,"capture.json").writeText(result.toString(2)+"\n")
    }
}
