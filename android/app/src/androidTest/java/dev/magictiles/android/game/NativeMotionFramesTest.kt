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

/** Fixed board evaluated by the same drawNativeMotion code as GameVisualBackdrop. */
@RunWith(AndroidJUnit4::class)
class NativeMotionFramesTest {
    @get:Rule val compose=createComposeRule()
    @Test fun allSevenKindsAtStartMidEndPlusReduced() {
        val fixed=(0..35).map{Attack(1+it*.5,.9,.9,.8,.2,.1,220.0,emptyList(),.8)}
        val s=NativeMotionScore(fixed,120.0)
        val seed=s.frame(2.0)!!
        var frame by mutableStateOf<NativeMotionFrame?>(seed)
        var reduced by mutableStateOf(false)
        compose.setContent {
            Canvas(Modifier.size(180.dp,390.dp).background(Color.Black).testTag("motion-mix-frame")){
                drawNativeMotion(frame,1.0,listOf(Color.White,Color.Cyan,Color.Yellow),reduced)
            }
        }
        val root=InstrumentationRegistry.getInstrumentation().targetContext.getExternalFilesDir(null)
        assertNotNull(root)
        val output=File(root,"intentional-game-motion-test")
        assertTrue(output.isDirectory||output.mkdirs())
        fun capture(name:String):Set<Int>{
            val img=compose.onNodeWithTag("motion-mix-frame").captureToImage()
            File(output,"$name.png").outputStream().use{
                assertTrue(img.asAndroidBitmap().compress(android.graphics.Bitmap.CompressFormat.PNG,100,it))
            }
            val pixels=img.toPixelMap();val lit=HashSet<Int>()
            for(y in 0 until pixels.height step 2)for(x in 0 until pixels.width step 2){
                val p=pixels[x,y]
                if(maxOf(p.red,p.green,p.blue)>.03f)lit+=y*pixels.width+x
            }
            return lit
        }
        val settled=HashSet<Set<Int>>()
        for(i in 0..6){
            val form=NativeMotionScore.compositions[i].replace(" ","-")
            var initial: Set<Int>?=null
            for(j in 0..2){
                compose.runOnIdle{frame=seed.copy(style=i,previousStyle=(i+6)%7,phase=j/2.0,entryAge=1.5,exit=0.0)}
                val lit=capture("$form-$j")
                assertTrue(lit.isNotEmpty())
                if(j==0)initial=lit
                if(j==2){settled+=lit;assertNotEquals(initial,lit)}
            }
        }
        assertEquals(7,settled.size)
        compose.runOnIdle{reduced=true};assertTrue(capture("reduced").isEmpty())
        compose.runOnIdle{reduced=false;frame=null};assertTrue(capture("silent").isEmpty())
    }
    @Test fun scoreHudAndroidCanvasHasSeparateZeroAndFadeBehavior(){
        val hit=BoardImpact(1,.375,.5,1.0,1.0,"PERFECT")
        var now by mutableDoubleStateOf(1.0)
        var reduced by mutableStateOf(false)
        compose.setContent {
            Canvas(Modifier.size(200.dp,150.dp).background(Color.Black).testTag("score-hud-test")){
                drawScoreHudFx(hit,now,1.0,1f,Color.Cyan,reduced)
            }
        }
        val root=InstrumentationRegistry.getInstrumentation().targetContext.getExternalFilesDir(null)
        assertNotNull(root)
        val output=File(root,"intentional-game-motion-test")
        assertTrue(output.isDirectory||output.mkdirs())
        fun frame(name:String):Int{
            val capture=compose.onNodeWithTag("score-hud-test").captureToImage()
            File(output,"$name.png").outputStream().use{
                assertTrue(capture.asAndroidBitmap().compress(android.graphics.Bitmap.CompressFormat.PNG,100,it))
            }
            val p=capture.toPixelMap();var bright=0
            for(y in 0 until p.height step 2)for(x in 0 until p.width step 2)
                if(maxOf(p[x,y].red,p[x,y].green,p[x,y].blue)>.03f)bright++
            return bright
        }
        assertTrue(frame("hud-start")>0)
        compose.runOnIdle{now=1.375};assertTrue(frame("hud-mid")>0)
        compose.runOnIdle{reduced=true};assertEquals(0,frame("hud-reduced"))
        compose.runOnIdle{reduced=false;now=1.75};assertEquals(0,frame("hud-expired"))
    }

}
