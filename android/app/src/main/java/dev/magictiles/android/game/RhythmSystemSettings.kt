package dev.magictiles.android.game

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import androidx.compose.animation.*
import androidx.compose.animation.core.MutableTransitionState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupPositionProvider
import androidx.compose.ui.window.PopupProperties
import dev.magictiles.android.settings.tr

internal const val gameFpsKey="fps"
private val languageOptions=listOf("System default" to "system","English" to "en","Русский" to "ru")
private val fpsOptions=listOf("Auto" to "0","60 FPS" to "60","120 FPS" to "120")
private val popupText=TextStyle(platformStyle=PlatformTextStyle(includeFontPadding=false))

@Composable internal fun GameSettingsLanguage(spectrum:Boolean,accent:Color,language:String,onLanguage:(String)->Unit,modifier:Modifier=Modifier){
    GameSettingsPicker("Interface language",language,languageOptions,accent,spectrum,
        fill=if(spectrum)RhythmSpectrum.Surface else Color.Transparent,tag="game.settings.language",modifier=modifier,choose=onLanguage)
}

@Composable internal fun GameSettingsInterfaceStyle(spectrum:Boolean,accent:Color,choose:(Boolean)->Unit){
    val modes=listOf("Spectrum" to "Spectrum","Legacy" to "Legacy")
    if(spectrum)RhythmSegments(modes.map{it.first},0,accent,height=52.dp){idx->choose(idx==0)}
    else GameSettingsPicker("Style","Legacy",modes,accent,false,Color.Transparent,"game.settings.interfaceStyle"){
        choose(it=="Spectrum")
    }
    GameSettingsHint("Spectrum changes menu geometry and motion independently of the tile theme.")
}

@Composable internal fun GameSettingsPerformance(fps:Int,accent:Color,spectrum:Boolean,choose:(Int)->Unit){
    GameSettingsSection("Frame rate",spectrum){
        if(spectrum)RhythmSegments(fpsOptions.map{it.first},fpsOptions.indexOfFirst{it.second==fps.toString()}.coerceAtLeast(0),
            accent,modifier=Modifier.testTag("game.settings.fps"),height=52.dp){idx->choose(fpsOptions[idx].second.toInt())}
        else GameSettingsPicker("Frame rate",fps.toString(),fpsOptions,accent,false,Color.Transparent,
            "game.settings.fps"){choose(it.toInt())}
        Text(tr("Actual refresh rate depends on display and iOS. Reduce Motion follows the system setting.").replace("iOS","Android"),
            color=gameSettingsQuiet,fontSize=12.sp,style=popupText)
    }
}

@Composable private fun GameSettingsPicker(
    title:String,value:String,choices:List<Pair<String,String>>,accent:Color,spectrum:Boolean,fill:Color,tag:String,modifier:Modifier=Modifier,choose:(String)->Unit
){
    val visible=remember{MutableTransitionState(false)}
    val reduced=rhythmReduced()
    val air=with(LocalDensity.current){4.dp.roundToPx()}
    val localTitle=tr(title)
    val selection=choices.firstOrNull{it.second==value}?:choices.first()
    val label=tr(selection.first)
    val x=if(spectrum)12.dp else 16.dp
    Box(modifier.fillMaxWidth()){
        Row(Modifier.fillMaxWidth().heightIn(min=if(spectrum)48.dp else 44.dp).testTag(tag)
            .semantics{stateDescription=label}.rhythmTap(label=localTitle,scale=if(spectrum).965f else 1f){
                visible.targetState=!visible.targetState
            }.background(fill).padding(horizontal=x,vertical=if(spectrum)12.dp else 4.dp),
            verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)){
            Text(localTitle,Modifier.weight(1f),fontSize=17.sp,color=Color.White,style=popupText)
            Text(label,Modifier.weight(1f,fill=false),fontSize=17.sp,color=gameSettingsQuiet,style=popupText,maxLines=2,
                overflow=TextOverflow.Ellipsis)
            SettingsGlyph(GameSettingsGlyph.Picker,gameSettingsQuiet,14.dp,spectrum)
        }
        if(visible.currentState||visible.targetState){
            val pos=remember(air){SettingsPickerPosition(air)}
            Popup(popupPositionProvider=pos,onDismissRequest={visible.targetState=false},properties=PopupProperties(focusable=true)){
                AnimatedVisibility(visible,enter=if(reduced)EnterTransition.None else
                    fadeIn(tween(160))+scaleIn(tween(180),initialScale=.965f,transformOrigin=TransformOrigin(1f,0f)),
                    exit=if(reduced)ExitTransition.None else fadeOut(tween(120))){
                    val shape=RoundedCornerShape(13.dp)
                    Column(Modifier.widthIn(min=192.dp,max=280.dp).clip(shape).background(Color(0xFF2C2C2E))
                        .border(Dp.Hairline,Color.White.copy(alpha=.20f),shape)){
                        choices.forEachIndexed{index,(key,code)->
                            if(index!=0)Box(Modifier.fillMaxWidth().height(Dp.Hairline).background(Color.White.copy(alpha=.22f)))
                            val current=code==selection.second
                            val option=tr(key)
                            Row(Modifier.fillMaxWidth().heightIn(min=44.dp).testTag("$tag.$code")
                                .semantics{selected=current}.rhythmTap(label=option,scale=1f){
                                    visible.targetState=false
                                    if(!current)choose(code)
                                }.padding(horizontal=12.dp,vertical=8.dp),
                                verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(10.dp)){
                                Box(Modifier.size(16.dp),contentAlignment=Alignment.Center){
                                    if(current)SettingsGlyph(GameSettingsGlyph.Check,accent,16.dp)
                                }
                                Text(option,fontSize=17.sp,fontWeight=if(current)FontWeight.Medium else FontWeight.Normal,
                                    color=Color.White,style=popupText)
                            }
                        }
                    }
                }
            }
        }
    }
}

/** Align to the trailing edge, but never let a larger-font picker leave the window. */
private class SettingsPickerPosition(private val gap:Int):PopupPositionProvider {
    override fun calculatePosition(anchorBounds:IntRect,windowSize:IntSize,layoutDirection:LayoutDirection,popupContentSize:IntSize):IntOffset{
        val x=if(layoutDirection==LayoutDirection.Ltr)anchorBounds.right-popupContentSize.width else anchorBounds.left
        val below=anchorBounds.bottom+gap
        val above=anchorBounds.top-gap-popupContentSize.height
        val y=if(below+popupContentSize.height<=windowSize.height||above<0)below else above
        return IntOffset(x.coerceIn(0,(windowSize.width-popupContentSize.width).coerceAtLeast(0)),
            y.coerceIn(0,(windowSize.height-popupContentSize.height).coerceAtLeast(0)))
    }
}

private tailrec fun Context.rhythmActivity():Activity?=when(this){
    is Activity->this
    is ContextWrapper->baseContext.rhythmActivity()
    else->null
}

/** Requests refresh only on the active game window; Choreographer/game timing/audio are untouched. */
@Composable internal fun RhythmGameRefreshRate(active:Boolean,fps:Int){
    val view=LocalView.current
    val window=LocalContext.current.rhythmActivity()?.window
    var foreground by remember(view){mutableStateOf(view.hasWindowFocus())}
    DisposableEffect(view){
        val observer=view.viewTreeObserver
        val listener=android.view.ViewTreeObserver.OnWindowFocusChangeListener{foreground=it}
        observer.addOnWindowFocusChangeListener(listener)
        onDispose{if(observer.isAlive)observer.removeOnWindowFocusChangeListener(listener)}
    }
    val config=LocalConfiguration.current
    DisposableEffect(window,view,config,active,foreground,fps){
        val display=view.display
        val selected=if(active&&foreground&&window!=null&&display!=null){
            val mode=display.mode
            val compatible=display.supportedModes.filter{
                it.physicalWidth==mode.physicalWidth&&it.physicalHeight==mode.physicalHeight
            }.map{it.refreshRate}.toFloatArray()
            RhythmSettingsPolicy.refreshHint(fps,compatible)
        }else 0f
        val layout=window?.attributes
        val previous=layout?.preferredRefreshRate ?: 0f
        // Honor any existing explicitly selected display mode. Only write the LayoutParams hint,
        // never change global display settings, resolution, simulation cadence, or audio.
        val changed=window!=null && layout!=null && selected>0f && selected!=previous && layout.preferredDisplayModeId==0
        if(changed&&window!=null&&layout!=null){layout.preferredRefreshRate=selected;window.attributes=layout}
        onDispose{
            val now=window?.attributes
            if(changed&&window!=null&&now!=null&&now.preferredRefreshRate==selected&&now.preferredDisplayModeId==0){
                now.preferredRefreshRate=previous;window.attributes=now
            }
        }
    }
}
