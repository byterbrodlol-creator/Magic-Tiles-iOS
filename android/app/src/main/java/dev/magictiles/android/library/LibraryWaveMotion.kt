package dev.magictiles.android.library

import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.updateTransition
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.clearAndSetSemantics

/**
 * Swift's ZStack keeps the wave aperture for the close transition. Activity is
 * separate: a closing view may draw, but cannot take input or own playback/search.
 */
@Composable internal fun SpectrumWaveTransition(
    opened:Boolean,reduced:Boolean=libraryReducedMotion(),
    standard:@Composable ()->Unit,
    wave:@Composable (paneActive:Boolean)->Unit
){
    val transition=updateTransition(opened,label="Spectrum Wave reveal")
    val mask=transition.animateFloat(
        transitionSpec={if(reduced)snap()else tween(
            if(targetState)LibraryGeometry.openMs else LibraryGeometry.closeMs,easing=libraryCurve)},
        label="Wave aperture"
    ){if(it)1f else 0f}
    val underneath by transition.animateFloat(
        transitionSpec={if(reduced)snap()else tween(
            if(targetState)LibraryGeometry.openMs else LibraryGeometry.closeMs,easing=libraryCurve)},
        label="standard library opacity"
    ){if(it)0f else 1f}
    Box(Modifier.fillMaxSize()) {
        Box(Modifier.fillMaxSize().graphicsLayer{alpha=underneath}
            .then(if(opened)Modifier.clearAndSetSemantics {} else Modifier)){
            standard()
        }
        // Keep the content for a reversal before either destination reaches rest too.
        if(opened||(!reduced&&(transition.isRunning||mask.value>0f))){
            Box(Modifier.fillMaxSize().libraryWaveClip(mask).then(if(!opened)Modifier
                .clearAndSetSemantics {}
                .pointerInput(Unit){
                    awaitPointerEventScope{
                        while(true)awaitPointerEvent(PointerEventPass.Initial).changes.forEach{it.consume()}
                    }
                } else Modifier)){
                wave(opened)
            }
        }
    }
}
