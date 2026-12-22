package dev.magictiles.android.settings

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.interaction.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.platform.*
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import dev.magictiles.android.game.GameLooks
import dev.magictiles.android.game.SavedGameLook
import dev.magictiles.android.sources.SourceBase
import dev.magictiles.android.sources.SourceSurface
import dev.magictiles.android.sources.SourceEaseOut

/** Swift OfflinePlayerControls.swift: three unclipped columns, one square-ended swatch per preset. */
private object ThemeMetric {
    val gap=10.dp
    val gutter=3.dp
    val previewHeight=70.dp
    val swatchWidth=44.dp
    val swatchHeight=50.dp
    val captionGap=7.dp
    val captionInset=6.dp
    val captionHeight=28.dp
    val checkSize=14.dp
    val checkGap=2.dp
    val outline=2.dp
}
@Composable internal fun MusicSettingsAppearance(p:SharedPreferences,apple:Boolean,accent:Color,reduced:Boolean){
    if(apple){
        SettingsDetailToggle(p,true,accent,reduced,"miniProgress","Show progress in mini player",false)
    }else{
        SettingsDetailToggle(p,false,accent,reduced,"vinylStyle","Offline vinyl style",true)
        SettingsDetailToggle(p,false,accent,reduced,"vinylMotion","Offline vinyl animations",true)
    }
    SettingsSectionHeading("Wave",false)
    SettingsDetailLevel(p,apple,accent,reduced,"waveDarkness","Wave darkness",0f,showPercent=true)
    // The theme gallery belongs to the Spectrum music player only.
    if(!apple){
        SettingsSectionHeading("Theme",false)
        MusicAppearanceThemeGrid(p,accent,reduced)
    }
}
@Composable internal fun MusicAppearanceThemeGrid(p:SharedPreferences,accent:Color,reduced:Boolean){
    val context=LocalContext.current
    val interfacePrefs=remember(context){context.getSharedPreferences("interface",Context.MODE_PRIVATE)}
    // Already locally saved styles: same schema/read path and 40-look cap as the game.
    val revision by settingsPreference(interfacePrefs,"game.looks.v1"){interfacePrefs.getString("game.looks.v1",null)}
    val custom=remember(context,revision){GameLooks.all(context)}
    MusicAppearanceThemeCards(p,accent,reduced,custom)
}
@Composable internal fun MusicAppearanceThemeCards(p:SharedPreferences,accent:Color,reduced:Boolean,custom:List<SavedGameLook>){
    val themes=remember(custom){musicThemeChoices(GameLooks.modes,custom.map{it.id to it.name})}
    val selected by settingsPreference(p,MUSIC_THEME_KEY){p.getString(MUSIC_THEME_KEY,MUSIC_THEME_DEFAULT)?:MUSIC_THEME_DEFAULT}
    Column(Modifier.fillMaxWidth().selectableGroup().testTag("settings.appearance.themes"),verticalArrangement=Arrangement.spacedBy(ThemeMetric.gap)){
        themes.chunked(MUSIC_SWATCH_COLUMNS).forEach { choices->
            Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(ThemeMetric.gap)){
                choices.forEach { option->key(option.key){
                    val label=if(option.isCustom)option.label else tr(option.label)
                    val color=remember(option.key,custom){GameLooks.resolve(option.key,custom).accent}
                    MusicAppearanceThemeCard(option.key,label,color,accent,option.matches(selected),reduced,Modifier.weight(1f)){
                        if(!option.matches(selected))p.edit().putString(MUSIC_THEME_KEY,option.key).apply()
                    }
                }}
                repeat(MUSIC_SWATCH_COLUMNS-choices.size){Spacer(Modifier.weight(1f))}
            }
        }
    }
}
@Composable internal fun MusicAppearanceThemeCard(key:String,label:String,color:Color,accent:Color,selected:Boolean,reduced:Boolean,
    modifier:Modifier=Modifier,onClick:()->Unit){
    val source=remember{MutableInteractionSource()}
    val pressed by source.collectIsPressedAsState()
    // Native themeButton uses .plain, not SpectrumSettingsChoice's separate flash/pop.
    // Apply feedback to paint only: bounds, caption color/width and selection remain stable while held.
    val opacity by animateFloatAsState(if(pressed).79f else 1f,if(reduced)snap()else tween(120,easing=SourceEaseOut),label="music.theme.press")
    Column(modifier.testTag("settings.appearance.theme."+key)
        .selectable(selected,source,null,role=Role.RadioButton,onClick=onClick)
        .graphicsLayer{alpha=opacity}.background(SourceSurface)
        .drawWithContent{
            drawContent()
            if(selected){
                val s=ThemeMetric.outline.toPx()
                drawRect(accent,topLeft=Offset(s/2,s/2),size=Size((size.width-s).coerceAtLeast(0f),(size.height-s).coerceAtLeast(0f)),style=Stroke(s))
            }
        }.padding(ThemeMetric.gutter),
        verticalArrangement=Arrangement.spacedBy(ThemeMetric.captionGap)){
        Canvas(Modifier.fillMaxWidth().height(ThemeMetric.previewHeight).testTag("settings.appearance.art."+key)){
            drawRect(Brush.linearGradient(listOf(color.copy(alpha=color.alpha*.65f),SourceBase),start=Offset.Zero,end=Offset(size.width,size.height)))
            val w=ThemeMetric.swatchWidth.toPx().coerceAtMost(size.width)
            val h=ThemeMetric.swatchHeight.toPx().coerceAtMost(size.height)
            drawRect(color,topLeft=Offset((size.width-w)/2f,(size.height-h)/2f),size=Size(w,h))
        }
        Row(Modifier.fillMaxWidth().heightIn(min=ThemeMetric.captionHeight).padding(horizontal=ThemeMetric.captionInset),
            verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(ThemeMetric.checkGap)){
            ThemeCaption(label,Modifier.weight(1f).testTag("settings.appearance.caption."+key))
            // Always reserve the check slot: a long caption may not shift or rescale as selection follows the tap.
            Canvas(Modifier.size(ThemeMetric.checkSize).alpha(if(selected)1f else 0f)){
                val unit=size.minDimension/24f
                val check=Path().apply{moveTo(4*unit,12*unit);lineTo(9*unit,17*unit);lineTo(20*unit,6*unit)}
                drawPath(check,accent,style=Stroke(1.8f*unit,cap=StrokeCap.Square,join=StrokeJoin.Miter))
            }
        }
    }
}
@Composable private fun ThemeCaption(label:String,modifier:Modifier){
    BoxWithConstraints(modifier){
        val max=constraints.maxWidth
        val measure=rememberTextMeasurer(8)
        val base=TextStyle(color=Color(0xfff4f4f1),fontSize=10.sp,fontWeight=FontWeight.Bold)
        val fontSize=remember(measure,label,max){
            if(max<=0)7.sp else{
                // Swift minimumScaleFactor(0.7). Measure the actual typeface;
                // do not infer width from the number of characters or the locale.
                var size=7.sp
                for(tenths in 100 downTo 70 step 5){
                    val candidate=(tenths/10f).sp
                    val fits=!measure.measure(AnnotatedString(label),base.copy(fontSize=candidate),maxLines=1,
                        softWrap=false,constraints=Constraints(maxWidth=max)).didOverflowWidth
                    if(fits){size=candidate;break}
                }
                size
            }
        }
        BasicText(label,style=base.copy(fontSize=fontSize),maxLines=1,softWrap=false,overflow=TextOverflow.Ellipsis)
    }
}
