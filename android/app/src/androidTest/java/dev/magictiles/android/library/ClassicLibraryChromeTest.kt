package dev.magictiles.android.library

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.rememberGraphicsLayer
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.click
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import dev.magictiles.android.player.classicLibraryDockBarrier
import dev.magictiles.android.player.recordClassicLibraryUnderlay
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class) class ClassicLibraryChromeTest {
    @get:Rule val compose=createComposeRule()

    @Test fun classicDockBlocksCoveredAlbumWithoutCapturingMiniControl(){
        var albumOpens=0
        var transportTaps=0
        compose.setContent{
            Box(Modifier.size(200.dp).testTag("fixture")){
                Box(Modifier.fillMaxSize().clickable{albumOpens++})
                Box(Modifier.align(Alignment.BottomCenter).size(width=200.dp,height=64.dp).classicLibraryDockBarrier()){
                    Box(Modifier.align(Alignment.CenterStart).size(64.dp).clickable{transportTaps++})
                }
            }
        }
        compose.onNodeWithTag("fixture").performTouchInput{
            click(Offset(width*.75f,height*.86f)) // Bare material is above the album and not itself an action.
            click(Offset(width*.15f,height*.86f)) // A real child control still handles the tap.
            click(Offset(width*.75f,height*.35f)) // The exposed library is still actionable.
        }
        compose.runOnIdle{assertEquals(1,albumOpens);assertEquals(1,transportTaps)}
    }

    @Test fun classicUnderlayRecordsChildPixelsRatherThanOnlyPaintingTheForeground(){
        compose.setContent{
            val foreground=rememberGraphicsLayer()
            Column {
                Box(Modifier.size(width=80.dp,height=64.dp).testTag("painted-source").drawWithContent{
                    recordClassicLibraryUnderlay(foreground,IntSize(size.width.toInt(),size.height.toInt()))
                    drawLayer(foreground)
                }){
                    Box(Modifier.align(Alignment.TopStart).fillMaxWidth().height(32.dp).background(Color.Red))
                    Box(Modifier.align(Alignment.BottomStart).fillMaxWidth().height(32.dp).background(Color.Blue))
                }
                Box(Modifier.size(width=80.dp,height=64.dp).testTag("retained-copy").drawBehind{
                    drawRect(Color.Black)
                    drawLayer(foreground)
                })
            }
        }
        // The broken overload showed the first Box but left the retained copy black.
        for(tag in listOf("painted-source","retained-copy")){
            val pixels=compose.onNodeWithTag(tag).captureToImage().toPixelMap()
            assertEquals("$tag top",Color.Red.toArgb(),pixels[pixels.width/2,pixels.height/4].toArgb())
            assertEquals("$tag bottom",Color.Blue.toArgb(),pixels[pixels.width/2,3*pixels.height/4].toArgb())
        }
    }

    @Test fun albumAndFavoritesAreOutlineButDockLibraryStackIsFilled(){
        val symbols=listOf(AppleLibrarySymbol.Albums,AppleLibrarySymbol.Favorites,AppleLibrarySymbol.DockLibrary)
        compose.setContent{
            androidx.compose.foundation.layout.Row{
                symbols.forEach{symbol->
                    AppleLibraryMark(symbol,Color.Red,Modifier.size(32.dp).background(Color.Black).testTag(symbol.name))
                }
            }
        }
        symbols.forEach{symbol->
            val image=compose.onNodeWithTag(symbol.name).captureToImage().toPixelMap()
            val interior=image[image.width/2,(image.height*.60f).toInt()].toArgb()
            val expected=if(symbol==AppleLibrarySymbol.DockLibrary)Color.Red else Color.Black
            assertEquals(symbol.name,expected.toArgb(),interior)
        }
    }
}
