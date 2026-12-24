package dev.magictiles.android.game

import android.content.SharedPreferences
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.input.key.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import dev.magictiles.android.settings.tr

private val easeOut=CubicBezierEasing(0f,0f,.58f,1f)
private val panelColor=Color(0xff242721)
private val hintColor=Color.White.copy(alpha=.65f)

@Composable internal fun RhythmBackgroundLyricsSettings(
    prefs:SharedPreferences,enabled:Boolean,onEnabled:(Boolean)->Unit,accent:Color,spectrum:Boolean,theme:String,
    timingSummary:String?=null,semanticWordCount:Int?=null,reduced:Boolean=rhythmReduced(),palettePreview:GamePalette?=null,
) {
    val model=RhythmLyricSettingsModel
    var style by remember(prefs){mutableStateOf(model.style(prefs.getString("lyricStyle","Wave")))}
    var words by remember(prefs){mutableStateOf(prefs.getBoolean("lyricWords",true))}
    var semantic by remember(prefs){mutableStateOf(prefs.getBoolean("semanticHighlight",true))}
    var literal by remember(prefs){mutableStateOf(prefs.getBoolean("colorWords",true))}
    var opacity by remember(prefs){mutableFloatStateOf(model.opacityAt(model.opacityIndex(prefs.getFloat("lyricOpacity",.12f))))}
    var kinetic by remember(prefs){mutableStateOf(model.transition(prefs.getString("kineticEffect","Auto")))}
    var letters by remember(prefs){mutableIntStateOf(prefs.getInt(model.letterKey,2).coerceIn(0,2))}
    var cinematic by remember(prefs){mutableStateOf(model.effect(prefs.getString("cinematicEffect","Auto")))}
    val context=LocalContext.current
    val palette=palettePreview?:remember(context,theme){GameLooks.resolve(theme,GameLooks.all(context))}
    val previewInk=if(palette.board.first().luminance()>.5f)Color.Black else Color.White
    val language=LocalConfiguration.current.locales[0].language
    fun saveOpacity(){prefs.edit().putFloat("lyricOpacity",opacity).apply()}
    Column(Modifier.fillMaxWidth().testTag("rhythm.lyrics.panel"),verticalArrangement=Arrangement.spacedBy(14.dp)){
        GameSettingsSection("Lyrics",spectrum){
            GameSettingToggle("Background lyrics",enabled,spectrum,accent){
                prefs.edit().putBoolean("lyricsWave",it).apply()
                onEnabled(it)
            }
            LyricVisibility(enabled,reduced,260){
                Column(Modifier.padding(vertical=4.dp),verticalArrangement=Arrangement.spacedBy(12.dp)){
                    Text(tr("Animation style"),fontWeight=FontWeight.SemiBold,fontSize=15.sp,color=Color.White)
                    BoxWithConstraints(Modifier.fillMaxWidth()){
                        val columns=((maxWidth.value+10f)/112f).toInt().coerceIn(1,4)
                        Column(Modifier.fillMaxWidth().selectableGroup(),verticalArrangement=Arrangement.spacedBy(12.dp)){
                            model.styles.chunked(columns).forEach{row->
                                Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(10.dp)){
                                    row.forEach { option ->
                                        key(option){
                                            RhythmLyricStyleCard(option,style==option,accent,spectrum,reduced,Modifier.weight(1f)){
                                                style=option;prefs.edit().putString("lyricStyle",option).apply()
                                            }
                                        }
                                    }
                                    repeat(columns-row.size){Spacer(Modifier.weight(1f))}
                                }
                            }
                        }
                    }
                }
            }
        }
        LyricVisibility(enabled,reduced,220){
            // The pinned Swift literal section title has no localization entry.
            GameSettingsSection(if(language=="ru")"Текст и подсветка" else "Text & highlights",spectrum){
                LyricVisibility(model.timedWords(style),reduced,180){
                    GameSettingToggle("Sync to word timestamps",words,spectrum,accent){
                        words=it;prefs.edit().putBoolean("lyricWords",it).apply()
                    }
                }
                Box(Modifier.gameSettingsTip("highlights")){
                    GameSettingToggle("Semantic highlighting",semantic,spectrum,accent){
                        semantic=it;prefs.edit().putBoolean("semanticHighlight",it).apply()
                    }
                }
                LyricHint(tr("Meaningful words use the current theme's accent colors. English and Russian; offline."))
                GameSettingToggle("Color words",literal,spectrum,accent){
                    literal=it;prefs.edit().putBoolean("colorWords",it).apply()
                }
                LyricHint(tr("Color names blend with the theme. Highlights are more vivid than ordinary lyrics; rainbow uses three slowly moving neighboring hues."))
                if(semantic || literal){
                    RhythmLyricColorPreview(palette.board,previewInk,accent,semantic,literal,opacity,reduced)
                    if(semantic) LyricHint(if(semanticWordCount==null)tr("Import a song with lyrics to see its highlights.")
                        else if(language=="ru")"Выделенных слов в песне: ${semanticWordCount.coerceAtLeast(0)}."
                        else "${semanticWordCount.coerceAtLeast(0)} highlighted words in this song.")
                }
                LyricHint(tr("Lyrics stay behind the tiles and disappear during instrumental passages."))
                val sliderLabel=tr("Lyrics visibility")
                Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
                    Text(sliderLabel,Modifier.weight(1f),fontSize=15.sp,color=Color.White)
                    Text("${model.opacityPercent(opacity)}%",color=hintColor,fontSize=13.sp)
                }
                RhythmLyricOpacitySlider(sliderLabel,opacity,accent,spectrum,reduced,{opacity=it},::saveOpacity)
                LyricHint(timingSummary ?: tr("No lyrics. Find or recognize them in Edit song."))
            }
        }
        LyricVisibility(enabled && style=="Kinetic",reduced,180){
            GameSettingsSection("Kinetic typography",spectrum){
                LyricChoice("Transition","kinetic",model.transitions,model.transitions.indexOf(kinetic),accent,spectrum){i->
                    kinetic=model.transitions[i];prefs.edit().putString("kineticEffect",kinetic).apply()
                }
                LyricChoice("Letter animation","letters",model.letterChoices,letters,accent,spectrum){i->
                    letters=i;prefs.edit().putInt(model.letterKey,i).apply()
                }
                LyricHint(tr("Spring Type-In uses matching letter trajectories and finishes before the next word cue. Auto shuffles transitions."))
            }
        }
        LyricVisibility(enabled && style=="Cinematic",reduced,180){
            GameSettingsSection("Cinematic typography",spectrum){
                LyricChoice("Text effect","cinematic",model.effects,model.effects.indexOf(cinematic),accent,spectrum){i->
                    cinematic=model.effects[i];prefs.edit().putString("cinematicEffect",cinematic).apply()
                }
                LyricHint(tr("Chromatic Burst uses brief color separation; Morph Focus brings text into focus; 3D Camera moves through perspective. Effects remain inside the lyric area."))
            }
        }
    }
}

@Composable private fun LyricVisibility(visible:Boolean,reduced:Boolean,millis:Int,content:@Composable ()->Unit){
    if(reduced){if(visible)content()}
    else AnimatedVisibility(visible,enter=fadeIn(tween(millis))+expandVertically(tween(millis),expandFrom=Alignment.Top),
        exit=fadeOut(tween(millis))+shrinkVertically(tween(millis),shrinkTowards=Alignment.Top)){content()}
}

@Composable private fun LyricHint(text:String)=Text(text,color=hintColor,fontSize=12.sp,lineHeight=16.sp)

@Composable internal fun RhythmLyricStyleCard(
    style:String,selected:Boolean,accent:Color,spectrum:Boolean,reduced:Boolean,modifier:Modifier=Modifier,select:()->Unit,
) {
    val model=RhythmLyricSettingsModel
    var lastSelected by remember(style){mutableStateOf(selected)}
    val pick=remember(style){Animatable(model.settleMs)}
    LaunchedEffect(style,selected,reduced,spectrum){
        val newlySelected=!lastSelected && selected
        lastSelected=selected
        pick.snapTo(model.settleMs)
        if(newlySelected && !reduced && spectrum){
            pick.snapTo(0f);pick.animateTo(model.settleMs,tween(model.settleMs.toInt(),easing=LinearEasing))
        }
    }
    val interactions=remember{MutableInteractionSource()}
    val pressed by interactions.collectIsPressedAsState()
    val pressedScale by animateFloatAsState(if(pressed&&!reduced).965f else 1f,
        if(reduced)snap() else if(pressed)tween(140,easing=easeOut)else spring(.76f,415f),label="Lyric style press")
    val pressedOpacity by animateFloatAsState(if(pressed).90f else 1f,
        if(reduced)snap() else if(pressed)tween(140,easing=easeOut)else tween(180,easing=easeOut),label="Lyric style ink")
    val mark by animateFloatAsState(if(selected)1f else 0f,if(reduced)snap() else spring(.80f,292f),label="Lyric selection caption")
    val border by animateFloatAsState(if(selected)1f else 0f,if(reduced)snap() else tween(200,easing=easeOut),label="Lyric selection outline")
    val title=tr(style);val label=title+" "+tr("Lyrics").lowercase(LocalConfiguration.current.locales[0])
    val shape=if(spectrum)RectangleShape else RoundedCornerShape(8.dp)
    val contrast=if(accent.luminance()>.18f)Color.Black else Color.White
    Column(modifier.testTag("rhythm.lyrics.style.$style")
        .selectable(selected,interactionSource=interactions,indication=null,role=Role.RadioButton,onClick=select)
        .semantics{contentDescription=label}
        .graphicsLayer{
            val frame=model.selection(pick.value,reduced||!selected||!spectrum)
            scaleX=pressedScale*frame.scale;scaleY=scaleX;alpha=pressedOpacity
        }.then(if(spectrum)Modifier.clipToBounds().drawWithContent{
            drawContent()
            val frame=model.selection(pick.value,reduced||!selected)
            if(frame.active){
                val band=size.width*.55f
                val x=size.width*1.90f*(frame.shine-.5f)
                rotate(18f,Offset(x+band/2,size.height/2)){
                    drawRect(Brush.horizontalGradient(listOf(Color.Transparent,Color.White.copy(alpha=.10f),
                        Color.White.copy(alpha=.54f),Color.Transparent),startX=x,endX=x+band),
                        topLeft=Offset(x,-size.height*.30f),size=Size(band,size.height*1.6f))
                }
            }
        }.background(panelColor).border(2.dp,accent.copy(alpha=border)).padding(3.dp) else Modifier),
        verticalArrangement=Arrangement.spacedBy(7.dp),horizontalAlignment=Alignment.CenterHorizontally){
        Box(Modifier.fillMaxWidth().height(78.dp).clip(shape)){
            RhythmLyricStyleIllustration(style,Modifier.matchParentSize().testTag("rhythm.lyrics.art.$style"))
            if(!spectrum)Box(Modifier.matchParentSize().border(2.dp,accent.copy(alpha=border),RoundedCornerShape(9.dp)))
        }
        if(spectrum)Box(Modifier.fillMaxWidth().heightIn(min=28.dp).clipToBounds(),contentAlignment=Alignment.Center){
            Canvas(Modifier.matchParentSize()){
                val shift=(mark-1f)*size.width
                drawPath(Path().apply{moveTo(shift,0f);lineTo(shift+size.width,0f)
                    lineTo(shift+size.width-size.height*.18f,size.height);lineTo(shift,size.height);close()},accent)
            }
            Row(Modifier.fillMaxWidth().padding(horizontal=6.dp),verticalAlignment=Alignment.CenterVertically){
                Text(title,Modifier.weight(1f),fontWeight=FontWeight.Bold,fontSize=10.sp,color=if(selected)contrast else Color.White,maxLines=2)
                LyricCheck(Modifier.size(11.dp).alpha(mark),contrast)
            }
        }else Row(horizontalArrangement=Arrangement.spacedBy(4.dp),verticalAlignment=Alignment.CenterVertically){
            Text(title,color=Color.White,fontWeight=FontWeight.Medium,fontSize=12.sp,maxLines=2)
            if(selected)Box(Modifier.size(12.dp).background(accent,CircleShape),contentAlignment=Alignment.Center){
                LyricCheck(Modifier.size(8.dp),contrast)
            }
        }
    }
}

@Composable private fun LyricCheck(modifier:Modifier,color:Color){
    Canvas(modifier){
        drawPath(Path().apply{moveTo(size.width*.12f,size.height*.52f)
            lineTo(size.width*.39f,size.height*.77f);lineTo(size.width*.89f,size.height*.22f)},
            color,style=Stroke(1.7.dp.toPx(),cap=StrokeCap.Round,join=StrokeJoin.Round))
    }
}

@Composable private fun LyricChoice(labelKey:String,id:String,options:List<String>,index:Int,accent:Color,spectrum:Boolean,choose:(Int)->Unit){
    var open by remember{mutableStateOf(false)}
    val label=tr(labelKey);val title=tr(options[index.coerceIn(options.indices)])
    val interactions=remember{MutableInteractionSource()}
    Box(Modifier.fillMaxWidth()){
        Row(Modifier.fillMaxWidth().heightIn(min=44.dp).clickable(interactionSource=interactions,indication=null,role=Role.Button){open=true}
            .testTag("rhythm.lyrics.choice.$id").semantics{stateDescription=title},horizontalArrangement=Arrangement.spacedBy(8.dp),
            verticalAlignment=Alignment.CenterVertically){
            Text(label,Modifier.weight(1f),fontSize=15.sp,color=Color.White)
            Text(title,fontSize=13.sp,color=accent,maxLines=2)
            Canvas(Modifier.size(13.dp)){
                drawLine(accent,Offset(size.width*.15f,size.height*.4f),Offset(size.width*.5f,size.height*.7f),1.25.dp.toPx())
                drawLine(accent,Offset(size.width*.5f,size.height*.7f),Offset(size.width*.85f,size.height*.4f),1.25.dp.toPx())
            }
        }
        DropdownMenu(open,{open=false},modifier=Modifier.widthIn(min=200.dp),
            shape=if(spectrum)RectangleShape else RoundedCornerShape(13.dp),
            containerColor=if(spectrum)panelColor else Color(0xff28282b),tonalElevation=0.dp,shadowElevation=8.dp){
            options.forEachIndexed{i,opt->
                Row(Modifier.fillMaxWidth().heightIn(min=44.dp).selectable(i==index,role=Role.RadioButton,
                    interactionSource=remember { MutableInteractionSource() },indication=null,onClick={choose(i);open=false})
                    .testTag("rhythm.lyrics.option.$id.$i").padding(horizontal=12.dp),verticalAlignment=Alignment.CenterVertically){
                    Text(tr(opt),Modifier.weight(1f),fontSize=14.sp,color=if(i==index)accent else Color.White)
                    if(i==index)LyricCheck(Modifier.size(13.dp),accent)
                }
            }
        }
    }
}

@Composable private fun RhythmLyricOpacitySlider(
    label:String,value:Float,accent:Color,spectrum:Boolean,reduced:Boolean,change:(Float)->Unit,finish:()->Unit
){
    val model=RhythmLyricSettingsModel
    val adjust by rememberUpdatedState(change);val done by rememberUpdatedState(finish);val current by rememberUpdatedState(value)
    var dragging by remember{mutableStateOf(false)}
    val zoom by animateFloatAsState(if(dragging&&!reduced)1.16f else 1f,
        if(reduced)snap() else spring(.69f,400f),label="Lyric opacity knob")
    fun apply(v:Float):Boolean{
        val next=model.opacityAt(model.opacityIndex(v))
        if(next==current)return false
        adjust(next);done();return true
    }
    Canvas(Modifier.fillMaxWidth().height(44.dp).testTag("rhythm.lyrics.opacity").semantics{
        contentDescription=label;stateDescription="${model.opacityPercent(value)}%"
        progressBarRangeInfo=ProgressBarRangeInfo(value,model.opacityMin..model.opacityMax,model.opacitySteps-1)
        setProgress{apply(it)}
    }.onKeyEvent{e->if(e.type!=KeyEventType.KeyDown)false else when(e.key){
        Key.DirectionRight,Key.DirectionUp->apply(model.opacityAt(model.opacityIndex(current)+1))
        Key.DirectionLeft,Key.DirectionDown->apply(model.opacityAt(model.opacityIndex(current)-1))
        else->false
    }}.focusable().pointerInput(Unit){
        awaitEachGesture {
            val down=awaitFirstDown();val id=down.id;val knob=20.dp.toPx()
            dragging=true
            try {
                adjust(model.opacityFromKnob(down.position.x,size.width.toFloat(),knob));down.consume()
                while(true){
                    val p=awaitPointerEvent().changes.firstOrNull{it.id==id} ?: break
                    if(p.isConsumed)break
                    adjust(model.opacityFromKnob(p.position.x,size.width.toFloat(),knob));p.consume()
                    if(!p.pressed)break
                }
                done()
            } finally {dragging=false}
        }
    }){
        val knob=20.dp.toPx()
        val travel=(size.width-knob).coerceAtLeast(1f)
        val middle=size.height/2
        val x=knob/2+travel*model.opacityIndex(value)/model.opacitySteps
        val rail=if(spectrum)6.dp.toPx() else 4.dp.toPx()
        val r=if(spectrum)CornerRadius.Zero else CornerRadius(rail*.5f)
        drawRoundRect(if(spectrum)Color(0xff111310)else Color.White.copy(alpha=.25f),Offset(knob/2,middle-rail/2),Size(travel,rail),r)
        drawRoundRect(accent,Offset(knob/2,middle-rail/2),Size((x-knob/2).coerceAtLeast(0f),rail),r)
        if(spectrum){
            val half=knob*.5f*zoom;val h=11.dp.toPx()*zoom;val slant=2*h*.15f
            drawPath(Path().apply{moveTo(x-half+slant,middle-h);lineTo(x+half,middle-h)
                lineTo(x+half-slant,middle+h);lineTo(x-half,middle+h);close()},accent)
            drawRect(if(accent.luminance()>.18f)Color.Black else Color.White,
                Offset(x-1.dp.toPx(),middle-5.dp.toPx()),Size(2.dp.toPx(),10.dp.toPx()))
        }else drawCircle(Color.White,knob*.5f*zoom,Offset(x,middle))
    }
}
