package dev.magictiles.android.game

import android.content.SharedPreferences
import androidx.compose.animation.core.EaseInOut
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import dev.magictiles.android.GuideProgress
import dev.magictiles.android.settings.tr

internal data class GameSettingsTips(val enabled:Boolean=false,val seen:Set<String> =emptySet(),val mark:(String)->Unit={},val hide:()->Unit={})
@Composable internal fun rememberGameSettingsTips(prefs:SharedPreferences):GameSettingsTips{
    var enabled by remember(prefs){mutableStateOf(prefs.getBoolean("tips",false))}
    var seen by remember(prefs){mutableStateOf(prefs.getString(GuideProgress.storageKey,"").orEmpty())}
    DisposableEffect(prefs){
        val watch=SharedPreferences.OnSharedPreferenceChangeListener{_,key->
            if(key=="tips")enabled=prefs.getBoolean("tips",false)
            if(key==GuideProgress.storageKey)seen=prefs.getString(GuideProgress.storageKey,"").orEmpty()
        }
        prefs.registerOnSharedPreferenceChangeListener(watch)
        onDispose{prefs.unregisterOnSharedPreferenceChangeListener(watch)}
    }
    return GameSettingsTips(enabled,remember(seen){GuideProgress.parse(seen)},
        mark={id->seen=GuideProgress.mark(id,seen);prefs.edit().putString(GuideProgress.storageKey,seen).apply()},
        hide={enabled=false;prefs.edit().putBoolean("tips",false).apply()})
}

internal class RhythmSettingsTipBounds {
    val rects=mutableStateMapOf<String,Rect>()
    var area by mutableStateOf(Rect.Zero)
}
internal val LocalRhythmSettingsTipBounds=compositionLocalOf<RhythmSettingsTipBounds?>{null}

/** Report the real button bounds, including the complete geometry before scroll clipping. */
@Composable internal fun Modifier.gameSettingsTip(id:String):Modifier{
    val host=LocalRhythmSettingsTipBounds.current?:return this
    DisposableEffect(host,id){onDispose{host.rects.remove(id)}}
    return onGloballyPositioned{coordinates->
        val p=coordinates.positionInRoot()
        val r=Rect(p.x,p.y,p.x+coordinates.size.width,p.y+coordinates.size.height)
        if(host.rects[id]!=r)host.rects[id]=r
    }
}
internal fun RhythmSettingsTipBounds.modifier():Modifier=Modifier.onGloballyPositioned{coordinates->
    val p=coordinates.positionInRoot()
    val next=Rect(p.x,p.y,p.x+coordinates.size.width,p.y+coordinates.size.height)
    if(area!=next)area=next
}

private val SwiftGuideOrder=GuideProgress.topics.values.flatten()
@Composable internal fun BoxScope.GameSettingsSpotlight(state:RhythmSettingsTipBounds,tips:GameSettingsTips,visible:Boolean,accent:Color,reduced:Boolean){
    val pixel=with(LocalDensity.current){1.dp.toPx()}
    val area=state.area
    val current=if(visible&&tips.enabled&&area.height>0f)SwiftGuideOrder.firstNotNullOfOrNull{id->
        if(id in tips.seen)null else state.rects[id]?.takeIf{r->r.width>0f&&r.height>0f&&
            r.left>=area.left-pixel&&r.top>=area.top-pixel&&r.right<=area.right+pixel&&r.bottom<=area.bottom+pixel&&r.height<area.height*.55f
        }?.let{r->id to Rect(r.left-area.left,r.top-area.top,r.right-area.left,r.bottom-area.top)}
    }else null
    var retained by remember{mutableStateOf(current)}
    SideEffect{if(current!=null&&retained!=current)retained=current}
    val opacity by animateFloatAsState(if(current==null)0f else 1f,if(reduced||!visible)snap()else tween(200,easing=EaseInOut),label="Game settings quick tour")
    val (id,rect)=current?:retained?:return
    if(opacity<=0f)return
    val live=current!=null
    Box(Modifier.matchParentSize().graphicsLayer{alpha=opacity}){
        Canvas(Modifier.matchParentSize()){
            val hole=rect.inflate(3.dp.toPx())
            val overlay=Path().apply{fillType=PathFillType.EvenOdd;addRect(Rect(Offset.Zero,size));addRect(hole)}
            drawPath(overlay,Color.Black.copy(alpha=.70f))
            drawRect(accent,topLeft=hole.topLeft,size=hole.size,style=Stroke(1.5.dp.toPx()))
        }
        Box(Modifier.align(if(rect.center.y>area.height/2)Alignment.TopCenter else Alignment.BottomCenter)
            .padding(horizontal=16.dp,vertical=12.dp).widthIn(max=420.dp).fillMaxWidth()){
            SettingsGuideCard(id,accent,live,tips)
        }
    }
}

@Composable private fun SettingsGuideCard(id:String,accent:Color,live:Boolean,tips:GameSettingsTips){
    val style=TextStyle(platformStyle=PlatformTextStyle(includeFontPadding=false))
    Column(Modifier.fillMaxWidth().testTag("game.settings.tip."+id).background(RhythmSpectrum.Surface)
        .border(1.dp,accent).padding(12.dp),verticalArrangement=Arrangement.spacedBy(8.dp)){
        Row(verticalAlignment=Alignment.CenterVertically){
            Text(tr("onboard.guide"),Modifier.weight(1f),color=accent,fontWeight=FontWeight.Bold,fontSize=11.sp,style=style)
            Box(Modifier.size(44.dp).rhythmTap(enabled=live,label=tr("onboard.dismissTips"),onClick=tips.hide),
                contentAlignment=Alignment.Center){SettingsGlyph(GameSettingsGlyph.Close,Color.White,16.dp)}
        }
        Text(tr("onboard.tip."+id),Modifier.semantics{heading()},color=Color.White,fontWeight=FontWeight.SemiBold,fontStyle=FontStyle.Italic,
            fontSize=17.sp,style=style)
        Text(tr("onboard.tip."+id+".detail"),color=gameSettingsQuiet,fontSize=15.sp,style=style)
        Row(Modifier.fillMaxWidth().heightIn(min=44.dp).rhythmTap(enabled=live,label=tr("onboard.gotIt")){tips.mark(id)}
            .background(accent,RhythmSlant(0f,.20f)).padding(horizontal=12.dp),verticalAlignment=Alignment.CenterVertically){
            val ink=RhythmSpectrum.ink(accent)
            Text(tr("onboard.gotIt"),Modifier.weight(1f),color=ink,fontWeight=FontWeight.Bold,fontSize=15.sp,style=style)
            SettingsGlyph(GameSettingsGlyph.Arrow,ink,16.dp)
        }
    }
}
