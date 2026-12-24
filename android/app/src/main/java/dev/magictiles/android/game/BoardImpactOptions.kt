package dev.magictiles.android.game

import android.content.SharedPreferences
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import dev.magictiles.android.settings.tr
import kotlin.math.PI

internal fun knobStiffness(response:Float)=(2*PI/response).let { (it*it).toFloat() }

/** App-owned SpectrumToggleStyle; Legacy uses the rounded switch, not Material's thumb/track. */
@Composable internal fun GameSettingToggle(title:String,on:Boolean,spectrum:Boolean,accent:Color,set:(Boolean)->Unit) {
    val reduce=rhythmReduced()
    val unit by animateFloatAsState(if(on)1f else 0f,if(reduce)snap() else spring(.70f,knobStiffness(.26f)),label="switch")
    val text=tr(title)
    Row(Modifier.fillMaxWidth().heightIn(min=44.dp).semantics(mergeDescendants=true){role=Role.Switch;toggleableState=ToggleableState(on)}
        .rhythmTap(label=text){set(!on)},verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(10.dp)){
        Text(text,Modifier.weight(1f),fontSize=15.sp,color=Color.White,fontWeight=FontWeight.Medium)
        val shape=if(spectrum)RectangleShape else CircleShape
        val base=if(spectrum)RhythmSpectrum.Base else Color(0xFF39393D)
        val active=if(spectrum)accent else Color(0xFF34C759)
        Box(Modifier.size(if(spectrum)42.dp else 51.dp,if(spectrum)23.dp else 31.dp)
            .background(lerp(base,active,unit.coerceIn(0f,1f)),shape)
            .then(if(spectrum)Modifier.border(1.dp,if(on)accent else Color.White.copy(alpha=.20f),shape) else Modifier)){
            Box(Modifier.align(Alignment.CenterStart).offset(x=if(spectrum)(4+19*unit).dp else (2+20*unit).dp)
                .size(if(spectrum)15.dp else 27.dp)
                .background(if(!spectrum)Color.White else lerp(Color.White.copy(alpha=.65f),RhythmSpectrum.ink(accent),unit.coerceIn(0f,1f)),shape))
        }
    }
}

private val hitChoices=listOf("White","Theme","Blue","Green","Violet","Gold","Judgment")
@Composable private fun ImpactSwatch(choice:String,theme:Color) {
    val colors=if(choice=="Judgment")listOf("PERFECT","GREAT","COOL","MISS").map{boardHitColor(choice,it,theme)}
        else listOf(boardHitColor(choice,"",theme))
    Row(Modifier.size(26.dp,24.dp).border(1.dp,Color.White.copy(alpha=.25f))){
        colors.forEach{Box(Modifier.fillMaxHeight().weight(1f).background(it))}
    }
}

@Composable internal fun ImpactGlyph(check:Boolean,ink:Color,turn:Float=0f) {
    Canvas(Modifier.size(16.dp).graphicsLayer{rotationZ=turn}){
        val u=size.minDimension/24
        val path=Path()
        if(check){path.moveTo(4*u,12*u);path.lineTo(9*u,17*u);path.lineTo(20*u,5*u)}
        else {path.moveTo(4*u,8*u);path.lineTo(12*u,16*u);path.lineTo(20*u,8*u)}
        drawPath(path,ink,style=Stroke(1.65f*u,cap=StrokeCap.Round,join=StrokeJoin.Round))
    }
}

/** Native/SpectrumSettings.swift SpectrumHitColorPicker. Neither component uses a framework popup. */
@Composable internal fun GameImpactOptions(theme:Color,spectrum:Boolean,preferences:SharedPreferences?=null) {
    val context=LocalContext.current
    val prefs=preferences?:remember(context){context.getSharedPreferences("rhythm-game",0)}
    val accent=RhythmSpectrum.accent(theme)
    var flashes by remember(prefs){mutableStateOf(prefs.getBoolean("impactFlashes",true))}
    var selection by remember(prefs){mutableStateOf(prefs.getString("hitColor","White")?.takeIf{it in hitChoices} ?: "White")}
    var expanded by remember{mutableStateOf(false)}
    val reduced=rhythmReduced()
    GameSettingToggle("Impact flashes",flashes,spectrum,accent){flashes=it;prefs.edit().putBoolean("impactFlashes",it).apply()}
    val ease=CubicBezierEasing(0f,0f,.58f,1f)
    val rotate by animateFloatAsState(if(expanded)180f else 0f,if(reduced)snap() else tween(290,easing=ease),label="hit colors")
    val selectionText=tr(selection);val prompt=tr("Tile hit color")
    Row(Modifier.fillMaxWidth().heightIn(min=48.dp).testTag("rhythm-hit-colors").semantics(mergeDescendants=true){stateDescription=selectionText}
        .rhythmTap(label=prompt){expanded=!expanded},verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)){
        Text(prompt,Modifier.weight(1f),fontSize=15.sp,fontWeight=FontWeight.Medium,color=Color.White)
        ImpactSwatch(selection,theme);Text(selectionText,color=Color.White,fontSize=12.sp,fontWeight=FontWeight.Bold,maxLines=1)
        ImpactGlyph(false,Color.White,rotate)
    }
    val d=androidx.compose.ui.platform.LocalDensity.current
    val shift=with(d){(-6).dp.roundToPx()}
    AnimatedVisibility(expanded,enter=if(reduced)EnterTransition.None else fadeIn(tween(290,easing=ease))+slideInVertically(tween(290,easing=ease)){shift},
        exit=if(reduced)ExitTransition.None else fadeOut(tween(290,easing=ease))+slideOutVertically(tween(290,easing=ease)){shift}){
        val y by animateDpAsState((4+44*hitChoices.indexOf(selection)).dp,if(reduced)snap() else spring(.73f,knobStiffness(.31f)),label="active hit color")
        Box(Modifier.fillMaxWidth().clip(if(spectrum)RectangleShape else RoundedCornerShape(12.dp)).background(RhythmSpectrum.Base)){
            Box(Modifier.fillMaxWidth().padding(horizontal=4.dp).offset(y=y).height(44.dp)
                .background(accent,if(spectrum)RhythmSlant(0f,.10f) else RoundedCornerShape(8.dp)))
            Column(Modifier.fillMaxWidth().selectableGroup().padding(vertical=4.dp)){
                hitChoices.forEach{choice->
                    val active=selection==choice;val ink=if(active)RhythmSpectrum.ink(accent) else Color.White
                    val text=tr(choice)
                    Row(Modifier.fillMaxWidth().height(44.dp).semantics{selected=active}
                        .rhythmTap(enabled=expanded,label=text){selection=choice;prefs.edit().putString("hitColor",choice).apply()}.padding(horizontal=12.dp),
                        verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(10.dp)){
                        ImpactSwatch(choice,theme);Text(text,Modifier.weight(1f),color=ink,fontSize=15.sp,fontWeight=FontWeight.SemiBold)
                        if(active)ImpactGlyph(true,ink)
                    }
                }
            }
        }
    }
}
