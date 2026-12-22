package dev.magictiles.android.game

import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import dev.magictiles.android.R
import dev.magictiles.android.settings.tr
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.util.Locale

internal enum class GameSettingsPage(val title:String){
    Home("Settings"),Appearance("Appearance"),Lyrics("Lyrics"),Gameplay("Gameplay"),Audio("Audio & haptics")
}
internal enum class GameSettingsGlyph{Appearance,Lyrics,Gameplay,Audio,Forward,Back,Check}
internal object GameSettingsVisualSpec {
    const val rootGutter=16
    const val rowHeight=58
    const val artworkMax=112
    const val captionHeight=34
    const val engineGap=18
    const val shineMs=500
    fun shine(progress:Float,reduced:Boolean):Float?=
        if(reduced||progress !in 0f..1f)null else (progress-.5f)*1.9f
}
private val subtle=Color.White.copy(alpha=.65f)
private val ease=CubicBezierEasing(0f,0f,.58f,1f)

@Composable private fun SettingsGlyph(kind:GameSettingsGlyph,ink:Color,side:Dp){
    Canvas(Modifier.size(side).drawWithCache {
        val u=size.width/24
        val path=Path().apply{
            fun trace(vararg q:Int,closed:Boolean=false){for(i in q.indices step 2){
                if(i==0)moveTo(q[i]*u,q[i+1]*u)else lineTo(q[i]*u,q[i+1]*u)
            };if(closed)close()}
            when(kind){
                GameSettingsGlyph.Appearance->{trace(3,5,8,2,16,2,22,8,22,13,17,16,13,16,11,21,6,21,2,16,2,9,closed=true)
                    trace(7,7,8,7);trace(13,6,14,6);trace(17,10,18,10);trace(6,13,7,13)}
                GameSettingsGlyph.Lyrics->{trace(3,3,9,3,9,9,5,9,3,12);trace(13,3,19,3,19,9,15,9,13,12);trace(3,16,21,16);trace(3,21,17,21)}
                GameSettingsGlyph.Gameplay->{for(i in listOf(3,15))for(j in listOf(3,15))trace(i,j,i+6,j,i+6,j+6,i,j+6,closed=true)
                    trace(12,4,12,20);trace(4,12,20,12)}
                GameSettingsGlyph.Audio->{trace(3,9,7,9,13,4,13,20,7,15,3,15,closed=true);trace(16,8,19,12,16,16);trace(19,4,23,12,19,20)}
                GameSettingsGlyph.Back->trace(15,4,7,12,15,20)
                GameSettingsGlyph.Forward->trace(9,4,17,12,9,20)
                GameSettingsGlyph.Check->trace(4,12,9,17,20,5)
            }
        }
        val stroke=Stroke(1.65f*u,cap=StrokeCap.Round,join=StrokeJoin.Round)
        onDrawBehind{drawPath(path,ink,style=stroke)}
    }){}
}

@Composable internal fun GameSettingsDestination(mark:GameSettingsGlyph,title:String,detail:String,accent:Color,onClick:()->Unit){
    val local=tr(title)
    Row(Modifier.fillMaxWidth().heightIn(min=GameSettingsVisualSpec.rowHeight.dp).rhythmTap(label=local,onClick=onClick)
        .background(RhythmSpectrum.Surface).padding(horizontal=12.dp,vertical=6.dp),
        verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)){
        Box(Modifier.size(2.dp,34.dp).background(accent))
        Box(Modifier.width(30.dp),contentAlignment=Alignment.Center){SettingsGlyph(mark,accent,21.dp)}
        Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(4.dp)){
            Text(local,color=Color.White,fontWeight=FontWeight.SemiBold,fontSize=15.sp)
            if(detail.isNotEmpty())Text(detail,color=subtle,fontSize=11.sp,maxLines=2,overflow=TextOverflow.Ellipsis)
        }
        SettingsGlyph(GameSettingsGlyph.Forward,subtle,14.dp)
    }
}
@Composable private fun GameSettingsKicker(spaced:Boolean) {
    Text(tr("MAGIC TILES / SPECTRUM"),fontWeight=FontWeight.Bold,color=subtle,fontSize=11.sp,letterSpacing=if(spaced)1.5.sp else 1.sp)
}
@Composable private fun GameSettingsGroup(label:String) {
    Text(tr(label),Modifier.padding(top=8.dp).semantics{heading()},fontWeight=FontWeight.Bold,color=subtle,fontSize=11.sp,letterSpacing=1.3.sp)
}

/** The shell's published dock and window insets stay entirely in SpectrumModeHost/MainActivity. */
@Composable internal fun GameSettingsNavigation(
    page:GameSettingsPage,spectrum:Boolean,screen:Color,accent:Color,engine:String,
    open:(GameSettingsPage)->Unit,content:@Composable (GameSettingsPage)->Unit
){
    val holder=rememberSaveableStateHolder()
    Column(Modifier.fillMaxSize().background(if(spectrum)RhythmSpectrum.Base else screen),horizontalAlignment=Alignment.CenterHorizontally){
        if(page!=GameSettingsPage.Home){
            Row(Modifier.widthIn(max=620.dp).fillMaxWidth().padding(horizontal=16.dp,vertical=8.dp),
                horizontalArrangement=Arrangement.spacedBy(12.dp),verticalAlignment=Alignment.CenterVertically){
                Box(Modifier.size(44.dp).rhythmTap(label=tr("Back")){open(GameSettingsPage.Home)}.background(RhythmSpectrum.Surface),
                    contentAlignment=Alignment.Center){SettingsGlyph(GameSettingsGlyph.Back,accent,20.dp)}
                Column(verticalArrangement=Arrangement.spacedBy(4.dp)){
                    if(spectrum)GameSettingsKicker(false)
                    Text(tr(page.title).let{if(spectrum)it.uppercase(Locale.ROOT)else it},Modifier.semantics{heading()},
                        color=Color.White,fontWeight=FontWeight.Black,fontStyle=if(spectrum)FontStyle.Italic else FontStyle.Normal,fontSize=26.sp,maxLines=2)
                }
            }
        }
        holder.SaveableStateProvider(page.name){
            Column(Modifier.weight(1f).widthIn(max=620.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(GameSettingsVisualSpec.rootGutter.dp),
                verticalArrangement=Arrangement.spacedBy(if(page==GameSettingsPage.Home)8.dp else 12.dp)){
                if(page==GameSettingsPage.Home){
                    Column(Modifier.padding(bottom=8.dp),verticalArrangement=Arrangement.spacedBy(6.dp)){
                        if(spectrum)GameSettingsKicker(true)
                        Text(tr(if(spectrum)"SETTINGS" else "Settings"),Modifier.semantics{heading()},color=Color.White,fontWeight=FontWeight.Black,
                            fontStyle=if(spectrum)FontStyle.Italic else FontStyle.Normal,fontSize=32.sp)
                    }
                    GameSettingsGroup("PERSONALIZE")
                    GameSettingsDestination(GameSettingsGlyph.Appearance,"Appearance",tr("Themes, backgrounds and particles"),accent){open(GameSettingsPage.Appearance)}
                    GameSettingsDestination(GameSettingsGlyph.Lyrics,"Lyrics",tr("Animation, typography and highlights"),accent){open(GameSettingsPage.Lyrics)}
                    GameSettingsGroup("GAMEPLAY")
                    GameSettingsDestination(GameSettingsGlyph.Gameplay,"Gameplay",tr("%@ engine and hit feedback").replace("%@",tr(engine)),accent){open(GameSettingsPage.Gameplay)}
                    GameSettingsDestination(GameSettingsGlyph.Audio,"Audio & haptics",tr("Vibration")+" · "+tr("Audio timing"),accent){open(GameSettingsPage.Audio)}
                }else content(page)
            }
        }
    }
}
@Composable internal fun GameSettingsSection(title:String,spectrum:Boolean,content:@Composable ColumnScope.()->Unit){
    Column(Modifier.fillMaxWidth(),verticalArrangement=Arrangement.spacedBy(8.dp)){
        Text(tr(title).let{if(spectrum)it.uppercase(Locale.ROOT) else it},Modifier.padding(top=5.dp).semantics{heading()},color=Color.White,
            fontWeight=FontWeight.Black,fontStyle=if(spectrum)FontStyle.Italic else FontStyle.Normal,fontSize=17.sp)
        Column(Modifier.fillMaxWidth().background(if(spectrum)RhythmSpectrum.Surface else Color.White.copy(alpha=.08f),
            if(spectrum)RectangleShape else RoundedCornerShape(12.dp)).padding(12.dp),verticalArrangement=Arrangement.spacedBy(10.dp),content=content)
    }
}
@Composable internal fun GameSettingsHint(text:String){
    Text(tr(text),color=subtle,fontSize=12.sp)
}

@Composable internal fun GameEngineArtCards(
    names:List<String>,selectedName:String,enabled:Boolean,spectrum:Boolean,accent:Color,reduced:Boolean= rhythmReduced(),
    choose:(String)->Unit
){
    val layout=remember(names){names.chunked(2)}
    Column(verticalArrangement=Arrangement.spacedBy(10.dp)){
        layout.forEach{pair->
            Row(Modifier.fillMaxWidth().padding(vertical=6.dp).selectableGroup(),horizontalArrangement=Arrangement.spacedBy(GameSettingsVisualSpec.engineGap.dp)){
                pair.forEach{engine->key(engine){GameEngineCard(engine,engine==selectedName,enabled,spectrum,accent,reduced,Modifier.weight(1f)){choose(engine)}}}
                if(pair.size==1)Spacer(Modifier.weight(1f))
            }
        }
    }
}
@Composable private fun GameEngineCard(name:String,active:Boolean,enabled:Boolean,spectrum:Boolean,accent:Color,reduced:Boolean,modifier:Modifier,select:()->Unit){
    val nameText=tr(name)
    val scale=remember{Animatable(1f)}
    val sweep=remember{Animatable(-1f)}
    val previous=remember{booleanArrayOf(active)}
    val caption by animateFloatAsState(if(active)1f else 0f,if(reduced)snap()else spring(.80f,RhythmSpectrum.stiffness(.32)),label="engine caption")
    LaunchedEffect(active,reduced,spectrum){
        val newly=active&&!previous[0];previous[0]=active
        scale.snapTo(1f);sweep.snapTo(-1f)
        if(newly&&spectrum&&!reduced){
            scale.snapTo(.96f);sweep.snapTo(0f);delay(16)
            launch{scale.animateTo(1.055f,tween(100,easing=ease));scale.animateTo(1f,spring(.66f,RhythmSpectrum.stiffness(.22)))}
            launch{sweep.animateTo(1f,tween(GameSettingsVisualSpec.shineMs,easing=ease));sweep.snapTo(-1f)}
        }
    }
    val shape=if(spectrum)RectangleShape else RoundedCornerShape(12.dp)
    Column(modifier,verticalArrangement=Arrangement.spacedBy(8.dp)){
        Column(Modifier.fillMaxWidth().semantics{selected=active}.rhythmTap(enabled=enabled,label=nameText,onClick=select)
            .graphicsLayer{scaleX=scale.value;scaleY=scale.value;alpha=if(enabled)1f else .58f}
            .background(RhythmSpectrum.Surface,shape).border(2.dp,if(active)accent else Color.Transparent,shape)
            .drawWithCache{
                val shine=Brush.horizontalGradient(listOf(Color.Transparent,Color.White.copy(alpha=.10f),Color.White.copy(alpha=.54f),Color.Transparent),
                    0f,(size.width*.55f).coerceAtLeast(1f))
                onDrawWithContent{
                    drawContent()
                    val at=GameSettingsVisualSpec.shine(sweep.value,reduced)
                    if(at!=null)clipRect {
                        translate(size.width*at,-size.height*.30f) {
                            rotate(18f,Offset(size.width*.275f,size.height*.8f)) {drawRect(shine,size=Size(size.width*.55f,size.height*1.6f))}
                        }
                    }
                }
            }.padding(3.dp),verticalArrangement=Arrangement.spacedBy(4.dp),horizontalAlignment=Alignment.CenterHorizontally){
            Box(Modifier.fillMaxWidth().padding(5.dp),contentAlignment=Alignment.Center){
                Box(Modifier.widthIn(max=GameSettingsVisualSpec.artworkMax.dp).fillMaxWidth().aspectRatio(1f).clip(shape).clearAndSetSemantics{}){
                    // Reuse the unchanged source resources also shipped in first-run setup.
                    val art=when(name){
                        "Adaptive"->R.drawable.onboard_adaptive_engine
                        "Phonon"->R.drawable.phonon_icon
                        else->null // The optional Android-only engine has no reference image.
                    }
                    if(art!=null)Image(painterResource(art),contentDescription=null,
                        modifier=Modifier.fillMaxSize(),contentScale=ContentScale.Fit)
                }
            }
            BoxWithConstraints(Modifier.fillMaxWidth().heightIn(min=GameSettingsVisualSpec.captionHeight.dp).clipToBounds(),contentAlignment=Alignment.CenterStart){
                val width=maxWidth
                if(spectrum)Box(Modifier.matchParentSize().offset{IntOffset((-width.toPx()*(1-caption)).toInt(),0)}.background(accent,RhythmSlant(0f,.18f)))
                Row(Modifier.fillMaxWidth().padding(horizontal=6.dp,vertical=4.dp),horizontalArrangement=Arrangement.spacedBy(4.dp),verticalAlignment=Alignment.CenterVertically){
                    val label=if(active&&spectrum)RhythmSpectrum.ink(accent) else Color.White
                    Text(nameText,Modifier.weight(1f),color=label,fontSize=14.sp,fontWeight=FontWeight.Bold,maxLines=2)
                    Box(Modifier.size(14.dp).graphicsLayer{alpha=caption.coerceIn(0f,1f);scaleX=.6f+.4f*caption;scaleY=scaleX}){
                        SettingsGlyph(GameSettingsGlyph.Check,label,14.dp)
                    }
                }
            }
        }
        GameSettingsHint(if(name=="Adaptive")"Classical music analysis" else if(name=="Phonon")"Hybrid Music Intelligence" else name)
    }
}
