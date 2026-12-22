package dev.magictiles.android.game

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.*
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import org.junit.*
import org.junit.Assert.*
import org.junit.runner.RunWith

/** Evaluates the actual production draw path on Android; no media, account, fixture APK or network. */
@RunWith(AndroidJUnit4::class)
class BoardImpactFramesTest {
    @get:Rule val compose=createComposeRule()
    @Test fun captureNormalReducedAndExpiredRealCanvas() {
        val log=BoardImpactLog().apply{record(1,.375,.5,1.0,1.0,"PERFECT")}
        var time by mutableDoubleStateOf(1.0);var reduced by mutableStateOf(false)
        compose.setContent {
            Canvas(Modifier.size(200.dp).background(Color.Black).testTag("impact-frame")){
                drawBoardImpacts(log,time,Color.Cyan,BoardImpactStyle(color="Blue"),reduced)
            }
        }
        val root=InstrumentationRegistry.getInstrumentation().targetContext.getExternalFilesDir(null)
        assertNotNull(root)
        val output=File(root,"intentional-game-fx-test")
        assertTrue(output.isDirectory || output.mkdirs())
        fun lit(name:String):Int{
            val capture=compose.onNodeWithTag("impact-frame").captureToImage()
            File(output,"$name.png").outputStream().use{
                assertTrue(capture.asAndroidBitmap().compress(android.graphics.Bitmap.CompressFormat.PNG,100,it))
            }
            val p=capture.toPixelMap()
            var n=0
            for(y in 0 until p.height step 2)for(x in 0 until p.width step 2)
                if(maxOf(p[x,y].red,p[x,y].green,p[x,y].blue)>.03f)n++
            return n
        }
        assertTrue(lit("impact-000ms")>0)
        compose.runOnIdle{time=1.25};assertTrue(lit("impact-250ms")>0)
        compose.runOnIdle{reduced=true};assertEquals(0,lit("impact-reduced-250ms"))
        compose.runOnIdle{reduced=false;time=1.50};assertEquals(0,lit("impact-expired-500ms"))
    }
}
