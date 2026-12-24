package dev.magictiles.android.game

import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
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
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.*
import dev.magictiles.android.R
import dev.magictiles.android.settings.tr
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.util.Locale
import kotlin.math.abs

internal enum class GameSettingsPage(val title:String){
    Home("Settings"),Appearance("Appearance"),Lyrics("Lyrics"),Gameplay("Gameplay"),Audio("Audio & haptics"),
    Performance("Performance"),Cloud("CLOUD"),Help("onboard.help")
}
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
private val subtle=Color.White.copy(alpha=.60f)
private val ease=CubicBezierEasing(0f,0f,.58f,1f)

@Composable internal fun SettingsGlyph(kind:GameSettingsGlyph,ink:Color,side:Dp,spectrum:Boolean=true,modifier:Modifier=Modifier){
    Canvas(modifier.size(side).drawWithCache {
        val mark=RhythmSettingsMarks.mark(kind,spectrum)
        val shape=PathParser().parsePathString(mark.path).toPath()
        val u=size.minDimension/24f
        val stroke=Stroke(if(spectrum)1.65f else 1.8f,cap=StrokeCap.Round,join=StrokeJoin.Round)
        onDrawBehind{
            scale(u,u,Offset.Zero){
                if(mark.filled)drawPath(shape,ink)else drawPath(shape,ink,style=stroke)
            }
        }
    }){}
}

private val settingsText=TextStyle(platformStyle=PlatformTextStyle(includeFontPadding=false))
internal val gameSettingsQuiet:Color get()=subtle
internal val gameLegacySettingsSurface=Color(0xFF1C1C1E)

@Composable internal fun GameSettingsDestination(
    mark:GameSettingsGlyph,title:String,detail:String,accent:Color,
    spectrum:Boolean=true,legacyChevron:Boolean=true,showIcon:Boolean=true,modifier:Modifier=Modifier,onClick:()->Unit
){
    val local=tr(title)
    Row(modifier.fillMaxWidth().heightIn(min=(if(spectrum||detail.isNotEmpty())GameSettingsVisualSpec.rowHeight else 44).dp)
        .rhythmTap(label=local,scale=if(spectrum).965f else 1f,onClick=onClick)
        .then(if(spectrum)Modifier.background(RhythmSpectrum.Surface)else Modifier)
        .padding(horizontal=if(spectrum)12.dp else 16.dp,vertical=if(spectrum)6.dp else 4.dp),
        verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)){
        if(spectrum)Box(Modifier.size(2.dp,34.dp).background(accent))
        if(showIcon)Box(Modifier.width(30.dp),contentAlignment=Alignment.Center){SettingsGlyph(mark,accent,if(spectrum)21.dp else 19.dp,spectrum)}
        Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(if(spectrum)4.dp else 3.dp)){
            Text(local,color=Color.White,fontWeight=if(spectrum)FontWeight.SemiBold else FontWeight.Medium,
                fontSize=if(spectrum)15.sp else 17.sp,style=settingsText)
            if(detail.isNotEmpty())Text(detail,color=subtle,fontSize=if(spectrum)11.sp else 12.sp,maxLines=2,
                overflow=TextOverflow.Ellipsis,style=settingsText)
        }
        if(spectrum||legacyChevron)SettingsGlyph(GameSettingsGlyph.Forward,subtle,if(spectrum)14.dp else 13.dp,spectrum)
    }
}
@Composable private fun GameSettingsKicker(spaced:Boolean) {
    Text(tr("MAGIC TILES / SPECTRUM"),fontWeight=FontWeight.Bold,color=subtle,fontSize=11.sp,
        letterSpacing=if(spaced)1.5.sp else 1.sp,style=settingsText)
}
@Composable private fun GameSettingsGroup(label:String,spectrum:Boolean) {
    Text(tr(label).let{if(spectrum)it else it.uppercase(Locale.ROOT)},
        Modifier.padding(start=if(spectrum)0.dp else 16.dp,top=if(spectrum)8.dp else 12.dp).semantics{heading()},
        fontWeight=if(spectrum)FontWeight.Bold else FontWeight.Normal,color=subtle,fontSize=if(spectrum)11.sp else 13.sp,
        letterSpacing=if(spectrum)1.3.sp else 0.sp,style=settingsText)
}

@Composable internal fun GameSettingsHeader(title:String,spectrum:Boolean,accent:Color,back:()->Unit){
    if(spectrum)Row(Modifier.widthIn(max=620.dp).fillMaxWidth().padding(horizontal=16.dp,vertical=8.dp),
        horizontalArrangement=Arrangement.spacedBy(12.dp),verticalAlignment=Alignment.CenterVertically){
        Box(Modifier.size(44.dp).rhythmTap(label=tr("Back"),onClick=back).background(RhythmSpectrum.Surface),
            contentAlignment=Alignment.Center){SettingsGlyph(GameSettingsGlyph.Back,accent,20.dp)}
        Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(4.dp)){
            GameSettingsKicker(false)
            Text(tr(title).uppercase(Locale.ROOT),Modifier.semantics{heading()},color=Color.White,
                fontWeight=FontWeight.Black,fontStyle=FontStyle.Italic,fontSize=26.sp,maxLines=2,style=settingsText)
        }
    }else Row(Modifier.widthIn(max=620.dp).fillMaxWidth().heightIn(min=44.dp).padding(horizontal=8.dp),
        verticalAlignment=Alignment.CenterVertically){
        Box(Modifier.size(44.dp).rhythmTap(label=tr("Back"),scale=1f,onClick=back),
            contentAlignment=Alignment.Center){SettingsGlyph(GameSettingsGlyph.Back,accent,20.dp,spectrum=false)}
        Box(Modifier.weight(1f),contentAlignment=Alignment.Center){
            Text(tr(title),Modifier.semantics{heading()},color=Color.White,fontWeight=FontWeight.SemiBold,
                fontSize=17.sp,maxLines=2,style=settingsText)
        }
        Spacer(Modifier.size(44.dp))
    }
}

@Composable private fun GameSettingsSeparator(start:Dp=58.dp){
    Box(Modifier.fillMaxWidth().padding(start=start).height(Dp.Hairline).background(Color.White.copy(alpha=.22f)))
}
@Composable private fun GameSettingsRootGroup(title:String,spectrum:Boolean,content:@Composable ColumnScope.()->Unit){
    GameSettingsGroup(title,spectrum)
    Column(Modifier.fillMaxWidth().then(if(spectrum)Modifier else Modifier.clip(RoundedCornerShape(12.dp)).background(gameLegacySettingsSurface)),
        verticalArrangement=Arrangement.spacedBy(if(spectrum)8.dp else 0.dp),content=content)
}

@Composable private fun GameSettingsRoot(
    spectrum:Boolean,accent:Color,engine:String,fps:Int,language:String,onLanguage:(String)->Unit,
    open:(GameSettingsPage)->Unit,openLibrary:()->Unit,dismiss:(()->Unit)?
){
    Row(Modifier.fillMaxWidth().padding(bottom=if(spectrum)8.dp else 6.dp),
        horizontalArrangement=Arrangement.spacedBy(12.dp),verticalAlignment=Alignment.CenterVertically){
        Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(6.dp)){
            if(spectrum)GameSettingsKicker(true)
            Text(tr(if(spectrum)"SETTINGS" else "Settings"),Modifier.semantics{heading()},color=Color.White,
                fontWeight=FontWeight.Black,fontStyle=if(spectrum)FontStyle.Italic else FontStyle.Normal,
                fontSize=if(spectrum)32.sp else 34.sp,style=settingsText)
        }
        if(dismiss!=null)Box(Modifier.heightIn(min=44.dp).widthIn(min=44.dp).rhythmTap(
            label=tr(if(spectrum)"Close" else "Done"),onClick=dismiss),contentAlignment=Alignment.Center){
            if(spectrum)SettingsGlyph(GameSettingsGlyph.Close,Color.White,20.dp)
            else Text(tr("Done"),color=accent,fontSize=15.sp,fontWeight=FontWeight.SemiBold,style=settingsText)
        }
    }
    GameSettingsRootGroup(if(spectrum)"PERSONALIZE" else "Personalize",spectrum){
        GameSettingsDestination(GameSettingsGlyph.Appearance,"Appearance",tr("Themes, backgrounds and particles"),accent,spectrum,modifier=Modifier.gameSettingsTip("appearance")){open(GameSettingsPage.Appearance)}
        if(!spectrum)GameSettingsSeparator()
        GameSettingsDestination(GameSettingsGlyph.Lyrics,"Lyrics",tr("Animation, typography and highlights"),accent,spectrum,modifier=Modifier.gameSettingsTip("lyricmode")){open(GameSettingsPage.Lyrics)}
    }
    GameSettingsRootGroup(if(spectrum)"GAMEPLAY" else "Gameplay",spectrum){
        GameSettingsDestination(GameSettingsGlyph.Gameplay,"Gameplay",tr("%@ engine and hit feedback").replace("%@",tr(engine)),accent,spectrum){open(GameSettingsPage.Gameplay)}
        if(!spectrum)GameSettingsSeparator()
        GameSettingsDestination(GameSettingsGlyph.Audio,"Audio & haptics",tr("Volume, vibration and calibration"),accent,spectrum,modifier=Modifier.gameSettingsTip("audio")){open(GameSettingsPage.Audio)}
        if(!spectrum)GameSettingsSeparator()
        GameSettingsDestination(GameSettingsGlyph.Library,"Library",tr("Manage playlists and saved music"),accent,spectrum,legacyChevron=false,modifier=Modifier.gameSettingsTip("library"),onClick=openLibrary)
    }
    GameSettingsRootGroup(if(spectrum)"SYSTEM" else "System",spectrum){
        GameSettingsLanguage(spectrum,accent,language,onLanguage,Modifier.gameSettingsTip("language"))
        if(!spectrum)GameSettingsSeparator(start=16.dp)
        GameSettingsDestination(GameSettingsGlyph.Performance,"Performance",
            if(fps==0)tr("Automatic frame rate") else tr("%lld FPS").replace("%lld",fps.toString()),accent,spectrum,modifier=Modifier.gameSettingsTip("performance")){open(GameSettingsPage.Performance)}
        if(!spectrum)GameSettingsSeparator()
        GameSettingsDestination(GameSettingsGlyph.Cloud,"CLOUD",tr("Cloud menu summary"),accent,spectrum,modifier=Modifier.gameSettingsTip("cloud")){open(GameSettingsPage.Cloud)}
    }
    GameSettingsRootGroup("onboard.help",spectrum){
        GameSettingsDestination(GameSettingsGlyph.Help,"onboard.help",if(spectrum)tr("onboard.help.detail") else "",
            accent,spectrum,showIcon=spectrum){open(GameSettingsPage.Help)}
    }
}

/** App-owned settings routes. The root scroll is kept while a destination or sheet is open. */
@Composable internal fun GameSettingsNavigation(
    page:GameSettingsPage,spectrum:Boolean,screen:Color,accent:Color,engine:String,
    open:(GameSettingsPage)->Unit,
    fps:Int=0,language:String="system",onLanguage:(String)->Unit={},openLibrary:()->Unit={},dismiss:(()->Unit)?=null,
    reduced:Boolean=rhythmReduced(),tips:GameSettingsTips=GameSettingsTips(),interactive:Boolean=true,content:@Composable (GameSettingsPage)->Unit
){
    val holder=rememberSaveableStateHolder()
    val base=if(spectrum)RhythmSpectrum.Base else screen
    val scope=rememberCoroutineScope()
    val rootTips=remember{RhythmSettingsTipBounds()}
    val sectionTips=remember(page){RhythmSettingsTipBounds()}
    var shown by remember{mutableStateOf(page)}
    val travel=remember{Animatable(if(page==GameSettingsPage.Home)0f else 1f)}
    val rollback=remember{Animatable(0f)}
    var dragging by remember{mutableStateOf<Float?>(null)}
    val openLatest by rememberUpdatedState(open)
    val motion=GameSettingsVisualMotion.ease
    val shifted by remember{derivedStateOf{
        (travel.value-(dragging?:rollback.value)).coerceIn(0f,1f)
    }}
    val arrived by remember{derivedStateOf{travel.value>=.999f}}
    LaunchedEffect(page,reduced){
        if(page==GameSettingsPage.Home){
            val current=shifted
            dragging=null
            rollback.snapTo(0f)
            travel.snapTo(current)
            if(reduced)travel.snapTo(0f)else travel.animateTo(0f,tween(GameSettingsVisualMotion.popMs,easing=motion))
            shown=GameSettingsPage.Home
        }else{
            if(page!=shown){
                shown=page
                travel.snapTo(0f)
            }
            if(reduced)travel.snapTo(1f)else travel.animateTo(1f,tween(GameSettingsVisualMotion.pushMs,easing=motion))
        }
    }
    Box(Modifier.fillMaxSize().background(base).clipToBounds().then(rootTips.modifier()).then(sectionTips.modifier())){
        val rootAvailable=page==GameSettingsPage.Home&&shown==GameSettingsPage.Home
        holder.SaveableStateProvider(GameSettingsPage.Home.name){
            Column(Modifier.fillMaxSize().graphicsLayer{translationX=if(reduced)0f else -size.width*.25f*shifted}
                .then(if(rootAvailable&&interactive)Modifier else Modifier.noSettingsRouteTouches()),
                horizontalAlignment=Alignment.CenterHorizontally){
                Column(Modifier.weight(1f).widthIn(max=620.dp).fillMaxWidth().testTag("game.settings.Home")
                    .verticalScroll(rememberScrollState()).padding(GameSettingsVisualSpec.rootGutter.dp),
                    verticalArrangement=Arrangement.spacedBy(8.dp)){
                    CompositionLocalProvider(LocalRhythmSettingsTipBounds provides if(spectrum&&tips.enabled)rootTips else null){
                        GameSettingsRoot(spectrum,accent,engine,fps,language,onLanguage,open,openLibrary,dismiss)
                    }
                }
            }
        }
        val destination=shown
        if(destination!=GameSettingsPage.Home)holder.SaveableStateProvider(destination.name){
            val active=page==destination
            val activeTouches=active&&arrived&&interactive
            val swipeEnabled=activeTouches&&destination!=GameSettingsPage.Cloud
            val swipe=if(swipeEnabled)Modifier.settingsBackSwipe(
                travel={amount->if(!reduced)dragging=amount},
                finish={commit->
                    if(commit)openLatest(GameSettingsPage.Home)
                    else if(!reduced)scope.launch{
                        rollback.snapTo(dragging?:0f)
                        dragging=null
                        rollback.animateTo(0f,tween(170,easing=motion))
                    }
                }
            ) else Modifier
            Column(Modifier.fillMaxSize().graphicsLayer{translationX=if(reduced)0f else size.width*(1-shifted)}
                .then(if(activeTouches)Modifier else Modifier.noSettingsRouteTouches()).then(swipe).background(base),
                horizontalAlignment=Alignment.CenterHorizontally){
                if(destination==GameSettingsPage.Cloud||destination==GameSettingsPage.Help){
                    // These production views manage their own title, scrolling, and nested back actions.
                    CompositionLocalProvider(LocalGameSettingsDestinationActive provides active){content(destination)}
                }else {
                    GameSettingsHeader(destination.title,spectrum,accent){open(GameSettingsPage.Home)}
                    Column(Modifier.weight(1f).widthIn(max=620.dp).fillMaxWidth().testTag("game.settings."+destination.name)
                        .verticalScroll(rememberScrollState()).padding(GameSettingsVisualSpec.rootGutter.dp),
                        verticalArrangement=Arrangement.spacedBy(12.dp)){
                        CompositionLocalProvider(
                            LocalRhythmSettingsTipBounds provides if(spectrum&&tips.enabled)sectionTips else null,
                            LocalGameAppearancePreviewActive provides (interactive&&active),
                        ){
                            content(destination)
                        }
                    }
                }
            }
        }
        GameSettingsSpotlight(if(rootAvailable)rootTips else sectionTips,tips,
            visible=spectrum&&interactive&&dragging==null&&(rootAvailable||(page==shown&&arrived)),accent=accent,reduced=reduced)
    }
}

private fun Modifier.noSettingsRouteTouches()=clearAndSetSemantics{}.pointerInput(Unit){
    awaitPointerEventScope{while(true){awaitPointerEvent(PointerEventPass.Initial).changes.forEach{it.consume()}}}
}

/** An in-app leading-edge drag follows the finger without stealing normal scrolling or slider drags. */
@Composable private fun Modifier.settingsBackSwipe(travel:(Float)->Unit,finish:(Boolean)->Unit):Modifier{
    val drag by rememberUpdatedState(travel)
    val stop by rememberUpdatedState(finish)
    return pointerInput(Unit){
        awaitEachGesture {
            val down=awaitFirstDown(requireUnconsumed=false)
            val width=size.width.toFloat().coerceAtLeast(1f)
            if(down.position.x>28.dp.toPx())return@awaitEachGesture
            val speed=VelocityTracker()
            speed.addPosition(down.uptimeMillis,down.position)
            var accepted=false
            while(true){
                val event=awaitPointerEvent()
                val change=event.changes.firstOrNull{it.id==down.id}?:break
                if(change.isConsumed||event.changes.count{it.pressed}>1)break
                val delta=change.position-down.position
                val threshold=viewConfiguration.touchSlop
                if(!accepted && maxOf(abs(delta.x),abs(delta.y))>threshold){
                    if(delta.x<=threshold||abs(delta.y)>=delta.x)break
                    accepted=true
                }
                if(accepted){
                    change.consume()
                    speed.addPosition(change.uptimeMillis,change.position)
                    val progress=(delta.x/width).coerceIn(0f,1f)
                    drag(progress)
                    if(!change.pressed){
                        stop(progress>=.35f||(delta.x>28.dp.toPx()&&speed.calculateVelocity().x>=680.dp.toPx()))
                        return@awaitEachGesture
                    }
                }else if(!change.pressed)return@awaitEachGesture
            }
            if(accepted)stop(false)
        }
    }
}

internal val LocalGameSettingsDestinationActive=compositionLocalOf{true}

private object GameSettingsVisualMotion {
    const val pushMs=320
    const val popMs=300
    val ease=CubicBezierEasing(.25f,.76f,.30f,1f)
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
