package dev.magictiles.android.game

import android.graphics.Paint
import android.graphics.Typeface
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.input.key.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.findViewTreeLifecycleOwner
import dev.magictiles.android.settings.tr
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.*

private val choiceEase=CubicBezierEasing(0f,0f,.58f,1f)
private val captionSpring:SpringSpec<Float> get()=spring(.80f,RhythmSpectrum.stiffness(.32))

/** The settings host supplies false while a retained Appearance page is covered. */
internal val LocalGameAppearancePreviewActive=staticCompositionLocalOf{true}

/** Compose's boundsInWindow clips at every ancestor, including the vertical scroll
 * viewport. Layout only updates the Boolean when an edge enters/exits the viewport. */
internal fun Modifier.observeAppearanceViewport(visible:(Boolean)->Unit)=onGloballyPositioned{coordinates->
    if(!coordinates.isAttached)visible(false)
    else coordinates.boundsInWindow().let{visible(GameAppearancePreviewRules.viewportContainsPixels(it.width,it.height))}
}

/** Shared by the two RHYTHM Appearance grids. Matches SpectrumSettingsChoice and
 * SpectrumSettingCaption in Native/SpectrumSettings.swift:7–81. Selection never reflows a card. */
@Composable internal fun GameAppearanceChoiceCard(
    label:String,description:String,selected:Boolean,spectrum:Boolean,accent:Color,legacyAccent:Color,
    modifier:Modifier=Modifier,reduced:Boolean=rhythmReduced(),choose:()->Unit,
    content:@Composable BoxScope.()->Unit
){
    val scale=remember{Animatable(1f)}
    val sweep=remember{Animatable(-1f)}
    var previous by remember{mutableStateOf(selected)}
    val slide by animateFloatAsState(if(selected)1f else 0f,if(reduced)snap() else captionSpring,label="appearance caption")
    val border by animateFloatAsState(if(selected)1f else 0f,
        if(reduced)snap() else tween(200,easing=choiceEase),label="appearance border")
    LaunchedEffect(selected,spectrum,reduced){
        val newly=selected&&!previous
        previous=selected
        scale.snapTo(1f);sweep.snapTo(-1f)
        if(newly&&spectrum&&!reduced){
            scale.snapTo(.96f);sweep.snapTo(0f)
            delay(GameAppearancePreviewRules.kickDelayMs)
            launch{scale.animateTo(1.055f,tween(100,easing=choiceEase));scale.animateTo(1f,spring(.66f,RhythmSpectrum.stiffness(.22)))}
            launch{sweep.animateTo(1f,tween(GameAppearancePreviewRules.shineMs,easing=choiceEase));delay((GameAppearancePreviewRules.shineRestMs-GameAppearancePreviewRules.shineMs).toLong());sweep.snapTo(-1f)}
        }
    }
    Column(modifier.fillMaxWidth().semantics(mergeDescendants=true){this.selected=selected}
        .rhythmTap(label=description,onClick=choose)
        .graphicsLayer{scaleX=scale.value;scaleY=scale.value}
        .then(if(spectrum)Modifier.background(RhythmSpectrum.Surface).drawWithCache {
            val stroke=2.dp.toPx()
            val shine=Brush.horizontalGradient(listOf(Color.Transparent,Color.White.copy(alpha=.10f),Color.White.copy(alpha=.54f),Color.Transparent),
                endX=(size.width*.55f).coerceAtLeast(1f))
            onDrawWithContent{
                drawContent()
                if(border>0f)drawRect(accent.copy(alpha=border),topLeft=Offset(stroke/2,stroke/2),
                    size=Size((size.width-stroke).coerceAtLeast(0f),(size.height-stroke).coerceAtLeast(0f)),style=Stroke(stroke))
                val x=GameAppearancePreviewRules.chooseShine(sweep.value,reduced)
                if(x!=null)clipRect {
                    translate(size.width*x,-size.height*.30f){
                        rotate(18f,Offset(size.width*.275f,size.height*.8f)){
                            drawRect(shine,size=Size(size.width*.55f,size.height*1.6f))
                        }
                    }
                }
            }
        }.padding(3.dp) else Modifier),verticalArrangement=Arrangement.spacedBy(7.dp),
        horizontalAlignment=Alignment.CenterHorizontally){
        Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(if(spectrum)0.dp else 8.dp))
            .drawWithCache{
                val stroke=2.dp.toPx()
                onDrawWithContent{
                    drawContent()
                    if(!spectrum&&selected)drawRoundRect(legacyAccent,topLeft=Offset(stroke/2,stroke/2),
                        size=Size((size.width-stroke).coerceAtLeast(0f),(size.height-stroke).coerceAtLeast(0f)),
                        cornerRadius=androidx.compose.ui.geometry.CornerRadius(8.dp.toPx()),style=Stroke(stroke))
                }
            },content=content)
        if(spectrum){
            BoxWithConstraints(Modifier.fillMaxWidth().heightIn(min=GameAppearancePreviewRules.captionHeight.dp).clipToBounds(),
                contentAlignment=Alignment.CenterStart){
                val width=maxWidth
                Box(Modifier.matchParentSize().offset{IntOffset((-width.toPx()*(1-slide)).roundToInt(),0)}
                    .background(accent,RhythmSlant(0f,.18f)))
                val ink=if(selected)RhythmSpectrum.ink(accent) else Color.White
                Row(Modifier.fillMaxWidth().padding(horizontal=6.dp,vertical=3.dp),
                    horizontalArrangement=Arrangement.spacedBy(4.dp),verticalAlignment=Alignment.CenterVertically){
                    Text(label,Modifier.weight(1f),color=ink,fontSize=10.sp,fontWeight=FontWeight.Bold,
                        lineHeight=12.sp,maxLines=2,overflow=TextOverflow.Ellipsis)
                    Box(Modifier.size(12.dp).graphicsLayer{alpha=slide.coerceIn(0f,1f);scaleX=.6f+.4f*slide;scaleY=scaleX}){
                        GameAppearanceGlyph("check",ink,12.dp)
                    }
                }
            }
        }else Row(Modifier.heightIn(min=20.dp).padding(horizontal=2.dp),horizontalArrangement=Arrangement.spacedBy(4.dp),
            verticalAlignment=Alignment.CenterVertically){
            Text(label,Modifier.weight(1f,fill=false),color=Color.White,fontSize=12.sp,fontWeight=FontWeight.Medium,maxLines=1,overflow=TextOverflow.Ellipsis)
            Box(Modifier.size(12.dp)){if(selected)GameAppearanceGlyph("checked",legacyAccent,12.dp)}
        }
    }
}

@Composable internal fun GameAppearanceGlyph(icon:String,color:Color,extent:Dp,modifier:Modifier=Modifier){
    Canvas(modifier.size(extent)){
        val u=size.minDimension/24
        val path=Path()
        fun line(vararg values:Float){values.indices.step(2).forEach{i->if(i==0)path.moveTo(values[i]*u,values[i+1]*u)else path.lineTo(values[i]*u,values[i+1]*u)}}
        var ink=color
        when(icon){
            "check","checked"->{if(icon=="checked"){drawCircle(color,11*u);ink=Color.Black};line(4f,12f,9f,17f,20f,6f)}
            "shuffle"->{line(3f,6f,7f,6f,16f,18f,21f,18f);line(17f,14f,21f,18f,17f,22f)
                line(3f,18f,7f,18f,10f,14f);line(13f,10f,16f,6f,21f,6f);line(17f,2f,21f,6f,17f,10f)}
            "forward"->{line(4f,12f,20f,12f);line(13f,5f,20f,12f,13f,19f)}
            "back"->line(15f,4f,7f,12f,15f,20f)
            "down"->line(4f,8f,12f,16f,20f,8f)
            "add"->{line(4f,12f,20f,12f);line(12f,4f,12f,20f)}
            "close"->{line(5f,5f,19f,19f);line(19f,5f,5f,19f)}
            "edit"->{line(5f,16f,15f,6f,19f,10f,9f,20f,4f,21f,5f,16f);line(13f,8f,17f,12f)}
            "trash"->{line(4f,6f,20f,6f);line(9f,6f,9f,3f,15f,3f,15f,6f)
                line(6f,6f,7f,21f,17f,21f,18f,6f);line(10f,10f,10f,17f);line(14f,10f,14f,17f)}
            "profile"->{drawCircle(color,10*u,style=Stroke(1.7f*u));drawCircle(color,3*u,Offset(12*u,9*u))
                drawOval(color,Offset(6*u,14*u),Size(12*u,5*u))}
            "music"->{drawCircle(color,3*u,Offset(8*u,17*u));line(11f,17f,11f,4f,20f,7f,20f,10f,11f,7f)}
            else->{line(3f,5f,8f,2f,16f,2f,22f,8f,22f,13f,17f,16f,13f,16f,11f,21f,6f,21f,2f,16f,2f,9f,3f,5f)
                for(c in listOf(7 to 7,13 to 6,17 to 10,6 to 13))drawCircle(color,u,Offset(c.first*u,c.second*u))}
        }
        drawPath(path,ink,style=Stroke(1.7f*u,cap=StrokeCap.Round,join=StrokeJoin.Round))
    }
}

@Composable private fun <T> GameAppearanceGrid(values:List<T>,minimum:Int,card:@Composable (T,Modifier)->Unit){
    BoxWithConstraints(Modifier.fillMaxWidth().padding(vertical=4.dp).selectableGroup()){
        val columns=GameAppearancePreviewRules.columns(maxWidth.value,minimum.toFloat())
        Column(verticalArrangement=Arrangement.spacedBy(12.dp)){
            values.chunked(columns).forEach{row->
                Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(10.dp)){
                    row.forEach{item->key(item){card(item,Modifier.weight(1f))}}
                    repeat(columns-row.size){Spacer(Modifier.weight(1f))}
                }
            }
        }
    }
}

/** Full iOS Tile theme section content. The settings host owns navigation + preferences. */
@Composable internal fun GameTileThemeSettings(selected:String,customLooks:List<SavedGameLook>,accent:Color,spectrum:Boolean,
    choose:(String)->Unit,openStudio:()->Unit,adaptive:GamePalette?=null,profile:GamePalette?=null){
    val keys=GameLooks.modes+customLooks.map{"Custom:"+it.id}
    GameAppearanceGrid(keys,91){name,modifier->
        val palette=GameLooks.settingsPalette(name,customLooks,adaptive,profile)
        val title=customLooks.firstOrNull{"Custom:${it.id}".equals(name,true)}?.name ?: tr(name)
        GameAppearanceChoiceCard(title,tr("Theme")+": "+title,selected.equals(name,true),spectrum,accent,palette.accent,
            modifier.testTag("rhythm.tile-theme."+name),choose={choose(name)}){
            Canvas(Modifier.fillMaxWidth().height(70.dp).clearAndSetSemantics{}){
                val inset=10.dp.toPx()
                val height=(size.height-2*inset).coerceAtLeast(1f)
                val top=Offset(size.width*.25f,inset)
                val tile=Size(size.width*.5f,height)
                drawRect(Brush.linearGradient(palette.board,Offset.Zero,Offset(size.width,size.height)))
                drawRect(Brush.verticalGradient(palette.tile,startY=inset,endY=inset+height),topLeft=top,size=tile)
                if(name=="Neon"||name=="Glass"){
                    val stroke=2.dp.toPx()
                    drawRect(if(name=="Neon")palette.accent else Color.White.copy(alpha=.8f),
                        topLeft=top+Offset(stroke/2,stroke/2),size=Size((tile.width-stroke).coerceAtLeast(0f),(tile.height-stroke).coerceAtLeast(0f)),style=Stroke(stroke))
                }
                drawRect(Color.White.copy(alpha=.16f),topLeft=top,size=Size(tile.width,1.5.dp.toPx()))
            }
        }
    }
    Row(Modifier.gameSettingsTip("themeStudio").fillMaxWidth().heightIn(min=44.dp).testTag("rhythm.theme-studio").rhythmTap(label=tr("Theme editor"),onClick=openStudio),
        verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(10.dp)){
        SettingsGlyph(GameSettingsGlyph.Appearance,accent,20.dp,spectrum)
        Text(tr("Theme editor"),Modifier.weight(1f),color=Color.White,fontSize=15.sp)
        SettingsGlyph(GameSettingsGlyph.Forward,if(spectrum)accent else gameSettingsQuiet,16.dp,spectrum)
    }
    GameSettingsHint("Adaptive follows the song cover. Profile Adaptive follows your saved profile colors. Save a song palette in Theme editor to keep it permanently.")
}

private val classic=listOf(
    listOf(Color(.35f,.78f,.98f),Color(.46f,.91f,1f),Color(.25f,.40f,.86f)),
    listOf(Color(.30f,.80f,.30f),Color(.40f,.97f,.58f),Color(.12f,.68f,.51f)),
    listOf(Color(.57f,.43f,.73f),Color(.99f,.44f,.86f),Color(.60f,.40f,.80f)),
    listOf(Color(.98f,.48f,.35f),Color(1f,.78f,.45f),Color(.77f,.34f,.70f)),
    listOf(Color(.32f,.38f,.85f),Color(.63f,.62f,1f),Color(.36f,.27f,.70f))
)
private val previewScore by lazy {NativeMotionScore(GameAppearancePreviewRules.score.map{
    Attack(it.time,.85,it.bass,it.high,it.layered,it.sustain,it.pitch,emptyList(),.8)
},109.0)}

private fun previewMix(a:Color,b:Color,f:Float)=
    Color(a.red+(b.red-a.red)*f,a.green+(b.green-a.green)*f,a.blue+(b.blue-a.blue)*f)
private fun resting(theme:String,palette:GamePalette,t:Double):List<Color>{
    if(theme!="Classic")return palette.board
    val phase=t/12
    val i=floor(phase).toInt()%classic.size
    val f=GameFxTimeline.smooth(((phase-floor(phase))-.66)/.34).toFloat()
    return classic[i].zip(classic[(i+1)%classic.size]){a,b->previewMix(a,b,f)}
}
private fun reactiveStops(theme:String,palette:GamePalette,index:Int):List<Color>{
    if(theme=="Classic")return classic[index%classic.size]
    val slot=index%3
    return if(slot==0)palette.board else palette.board.map{
        previewMix(it,if(slot==1)palette.deep else palette.accent,if(theme=="Neon"){if(slot==1).72f else .48f}else .70f)
    }
}

/** Settings canvases are silent local fixtures, never driven by the real song clock or library. */
@Composable internal fun GameBackdropPreview(theme:String,palette:GamePalette,preset:String,clock:()->Double,
    reactive:()->GameAppearancePreviewRules.Frame?={null},density:Float=1f,reduced:Boolean=rhythmReduced(),modifier:Modifier=Modifier){
    val grain=remember(preset){AmbientSeed(GameAppearancePreviewRules.seed(preset))}
    val glyph=remember{Paint(Paint.ANTI_ALIAS_FLAG).apply{
        color=android.graphics.Color.WHITE;alpha=22;textAlign=Paint.Align.CENTER
        typeface=Typeface.create("sans-serif-light",Typeface.NORMAL)
    }}
    val actual=NativeMotionScore.canonicalPreset(preset)
    Canvas(modifier){
        val w=size.width;val h=size.height;if(w<=0f||h<=0f)return@Canvas
        val t=clock().takeIf{it.isFinite()}?.coerceAtLeast(0.0) ?: 0.0
        val frame=reactive()
        val end=Offset(w,h)
        // The reference TileBackdrop is Canvas(opaque: true). Preserve that
        // foundation when a saved palette contains transparent gradient stops.
        drawRect(Color.Black)
        val normal=resting(theme,palette,t)
        val mix=when{
            frame==null->normal
            reduced||frame.prior==frame.next||frame.fraction>=1->
                reactiveStops(theme,palette,frame.next)
            else->{
                val from=reactiveStops(theme,palette,frame.prior);val to=reactiveStops(theme,palette,frame.next)
                drawRect(Brush.linearGradient(from,Offset.Zero,end))
                if(frame.fraction>0){
                    val cell=w/11
                    val nx=ceil(w/cell/2).toInt()+1;val ny=ceil(h/cell/2).toInt()+1
                    val maxDist=GameFxTimeline.distance(nx,ny)
                    val mask=Path();val shadow=Path()
                    for(y in -ny..ny)for(x in -nx..nx){
                        val f=GameFxTimeline.scale(frame.fraction,x,y,maxDist)
                        if(f<=.0001f)continue
                        val side=cell*f+.04.dp.toPx()
                        val center=Offset(w/2+x*cell,h/2+y*cell)
                        val r=Rect(center-Offset(side/2,side/2),Size(side,side));mask.addRect(r)
                        val offset=cell*.10f*((1.02f-f)/.28f).coerceIn(0f,1f)
                        if(offset>.01.dp.toPx())shadow.addRect(Rect(r.topLeft+Offset(-offset,offset),r.size))
                    }
                    drawPath(shadow,Color.Black.copy(alpha=.30f))
                    clipPath(mask){drawRect(Brush.linearGradient(to,Offset.Zero,end))}
                }
                null
            }
        }
        if(mix!=null)drawRect(Brush.linearGradient(mix,Offset.Zero,end))
        val glow=if(theme=="Minimal").06f else .32f;val mid=if(theme=="Minimal").02f else .06f
        drawRect(Brush.radialGradient(listOf(Color.White.copy(alpha=glow),Color.White.copy(alpha=mid),Color.Transparent),Offset(w*.52f,h*.43f),h*.54f))
        if(actual=="Motion Mix"){
            if(!reduced){
                val visible=frame?.let{cue->
                    val f=NativeMotionScore.ease(cue.fraction).toFloat()
                    reactiveStops(theme,palette,cue.prior).zip(reactiveStops(theme,palette,cue.next)){a,b->previewMix(a,b,f)}
                } ?: normal
                drawNativeMotion(previewScore.frame(t),1.0,motionMixInk(theme,palette,resting(theme,palette,0.0),visible,frame!=null),false)
            }
        }else{
            // The pinned preview keeps very faint ambient silhouettes even with explicit Off;
            // the dedicated particle emitters use density=1, unlike the actual game.
            ambientSilhouettes(grain,theme,0.0,t,density,glyph)
            drawAmbientParticles(grain,grain.preset(actual),theme,palette.accent,1f,if(reduced)0.0 else t,0.0)
        }
    }
}

@Composable private fun previewClock(period:Double,active:Boolean):State<Double>{
    // Re-seed synchronously when the panel re-enters so its very first draw uses
    // the same present moment as it would have used if not clipped/covered.
    val time=remember(period,active){mutableDoubleStateOf(GameAppearancePreviewRules.time(System.currentTimeMillis(),period))}
    LaunchedEffect(period,active){
        GameAppearancePreviewRules.tick(period,active,System::currentTimeMillis,{time.doubleValue=it})
    }
    return time
}
@Composable private fun BackgroundMotionPreview(kind:String,theme:String,palette:GamePalette,sensitivity:Float,
    beatColor:Boolean,density:Float,reduced:Boolean){
    val mix=kind=="Motion Mix"
    val period=if(mix)GameAppearancePreviewRules.motionSeconds else GameAppearancePreviewRules.colorSeconds
    var inViewport by remember{mutableStateOf(false)}
    // A visible split-screen Activity may be started without input focus.
    // The real window lifecycle, rather than the retained RHYTHM scene's one,
    // handles backgrounding without pausing the visible part of a mode transition.
    val view=LocalView.current
    val currentOwner=LocalLifecycleOwner.current
    val lifecycle=remember(view,currentOwner){(view.findViewTreeLifecycleOwner() ?: currentOwner).lifecycle}
    val windowState by lifecycle.currentStateFlow.collectAsState()
    val active=GameAppearancePreviewRules.runsFrames(
        LocalGameAppearancePreviewActive.current,windowState.isAtLeast(Lifecycle.State.STARTED),inViewport)
    val time=previewClock(period,active)
    val cues=remember(mix,sensitivity){GameAppearancePreviewRules.cues(
        if(mix)GameAppearancePreviewRules.motionColorTimes else GameAppearancePreviewRules.colorTimes,sensitivity)}
    val label=tr(if(mix)"Animated motion preview" else "Beat-reactive color preview")
    val height=if(mix)230.dp else 180.dp
    Box(Modifier.fillMaxWidth(),contentAlignment=Alignment.Center){
        GameBackdropPreview(theme,palette,kind,{time.value},{if(beatColor)GameAppearancePreviewRules.frame(time.value,cues) else null},density,reduced,
            Modifier.height(height).width(height*GameAppearancePreviewRules.ratio).clipToBounds().testTag("rhythm.background.preview."+kind)
                .observeAppearanceViewport{inViewport=it}.semantics{contentDescription=label})
    }
}

/** Complete Appearance background section; independent from actual song and Lyrics settings. */
@Composable internal fun GameBackgroundSettings(theme:String,palette:GamePalette,accent:Color,spectrum:Boolean,beatPulse:Boolean,
    setBeatPulse:(Boolean)->Unit,legacyAccent:Color=palette.accent,reduced:Boolean=rhythmReduced()){
    val p=LocalContext.current.getSharedPreferences("rhythm-game",0)
    var preset by remember(p){mutableStateOf(NativeMotionScore.canonicalPreset(p.getString("particlesKind","Auto") ?: "Auto"))}
    var density by remember(p){mutableFloatStateOf(GameAppearancePreviewRules.fraction(p.getFloat("particleDensity",1f),1f))}
    var sensitivity by remember(p){mutableFloatStateOf(GameAppearancePreviewRules.fraction(p.getFloat("colorSensitivity",.3f)))}
    var colored by remember(p){mutableStateOf(p.getBoolean("reactiveColor",false))}
    LaunchedEffect(p){if(p.getString("particlesKind","Auto")!=preset)p.edit().putString("particlesKind",preset).apply()}
    GameBackgroundValue("Particle density",density,spectrum,accent){density=it;p.edit().putFloat("particleDensity",it).apply()}
    Text(tr("Background particles"),color=Color.White,fontSize=15.sp,fontWeight=FontWeight.SemiBold)
    GameAppearanceGrid(GameAppearancePreviewRules.presets,102){name,modifier->
        GameAppearanceChoiceCard(tr(name),tr("Background particles")+": "+tr(name),preset==name,spectrum,accent,legacyAccent,
            modifier.testTag("rhythm.background."+name),reduced,{preset=name;p.edit().putString("particlesKind",name).apply()}){
            GameBackdropPreview(theme,palette,name,{GameAppearancePreviewRules.thumbnailSeconds},density=density,reduced=reduced,
                modifier=Modifier.fillMaxWidth().height(78.dp).clearAndSetSemantics{})
            if(name=="Auto")GameAppearanceGlyph("shuffle",Color.White,24.dp,Modifier.align(Alignment.Center))
        }
    }
    if(preset=="Motion Mix"){
        BackgroundMotionPreview("Motion Mix",theme,palette,sensitivity,colored,density,reduced)
        GameSettingsHint("Motion Mix follows musical phrases: calm passages use softer motion, builds expand, drops trigger faster morphs, and melodic sections favor flowing shapes and the 3D carousel. Seven compositions remain one continuous effect.")
    }
    GameSettingsHint("Classic restores the original particles. Auto chooses a stable style for each song.")
    Box(Modifier.gameSettingsTip("beat")){GameSettingToggle("Beat-reactive background",beatPulse,spectrum,accent,setBeatPulse)}
    GameSettingToggle("Beat-reactive color",colored,spectrum,accent){colored=it;p.edit().putBoolean("reactiveColor",it).apply()}
    val alpha:FiniteAnimationSpec<Float> = if(reduced)snap() else spring(.88f,RhythmSpectrum.stiffness(.32))
    val offset:FiniteAnimationSpec<IntOffset> = if(reduced)snap() else spring(.88f,RhythmSpectrum.stiffness(.32))
    val verticalTravel=with(LocalDensity.current){-6.dp.roundToPx()}
    AnimatedVisibility(colored,enter=if(reduced)EnterTransition.None else fadeIn(alpha)+slideInVertically(offset){verticalTravel},
        exit=if(reduced)ExitTransition.None else fadeOut(alpha)+slideOutVertically(offset){verticalTravel}){
        Column(verticalArrangement=Arrangement.spacedBy(8.dp)){
            GameBackgroundValue("Color sensitivity",sensitivity,spectrum,accent){sensitivity=it;p.edit().putFloat("colorSensitivity",it).apply()}
            Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceBetween){
                Text(tr("Strongest accents"),color=Color.White.copy(alpha=.65f),fontSize=11.sp)
                Text(tr("More reactive"),color=Color.White.copy(alpha=.65f),fontSize=11.sp)
            }
        }
    }
    AnimatedVisibility(colored,enter=if(reduced)EnterTransition.None else fadeIn(alpha),exit=if(reduced)ExitTransition.None else fadeOut(alpha)){
        BackgroundMotionPreview("Off",theme,palette,sensitivity,true,density,reduced)
    }
    GameSettingsHint("Lower sensitivity selects stronger, less frequent accents. Adaptive follows loud music; Phonon follows powerful beats and loud separated vocals. Quiet vocals are always filtered.")
}
@Composable private fun GameBackgroundValue(key:String,value:Float,spectrum:Boolean,accent:Color,update:(Float)->Unit){
    val title=tr(key)
    Column(verticalArrangement=Arrangement.spacedBy(8.dp)){
        Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceBetween){
            Text(title,color=Color.White,fontSize=15.sp)
            val percent=if(key=="Particle density")(value*100).toInt() else (value*100).roundToInt()
            Text(tr("%lld%%").replace("%lld",percent.toString()).replace("%%","%"),color=Color.White.copy(alpha=.65f),fontSize=15.sp)
        }
        GameAppearanceSlider(title,value,spectrum,accent,step=.1f,update=update)
    }
}

/** Native Spectrum 20×22 knob; optional discrete step affects touch and semantic/keyboard input. */
@Composable internal fun GameAppearanceSlider(label:String,value:Float,spectrum:Boolean,accent:Color,
    step:Float?=null,update:(Float)->Unit){
    val reduced=rhythmReduced()
    var dragging by remember{mutableStateOf(false)}
    val latest by rememberUpdatedState(value)
    val adjust by rememberUpdatedState(update)
    val scale by animateFloatAsState(if(dragging&&!reduced)1.16f else 1f,
        if(reduced)snap() else spring(.69f,RhythmSpectrum.stiffness(.25)),label="appearance slider")
    val increment=step ?: .05f
    fun set(raw:Float):Boolean{
        val sane=GameAppearancePreviewRules.fraction(raw)
        val snapped=step?.let{((sane/it).roundToInt()*it).coerceIn(0f,1f)} ?: sane
        if(abs(snapped-latest)<.00001f)return false
        adjust(snapped);return true
    }
    val shape=if(spectrum)RectangleShape else RoundedCornerShape(percent=50)
    BoxWithConstraints(Modifier.fillMaxWidth().height(44.dp).semantics{
        contentDescription=label
        progressBarRangeInfo=ProgressBarRangeInfo(value,0f..1f,step?.let{(1f/it).roundToInt()-1} ?: 0)
        setProgress{set(it)}
    }.onKeyEvent{e->if(e.type!=KeyEventType.KeyDown)false else when(e.key){
        Key.DirectionRight,Key.DirectionUp->set(latest+increment)
        Key.DirectionLeft,Key.DirectionDown->set(latest-increment)
        else->false
    }}.focusable().pointerInput(step){
        awaitEachGesture{
            val down=awaitFirstDown();val id=down.id;val inset=10.dp.toPx();val travel=(size.width-2*inset).coerceAtLeast(1f)
            fun x(at:Float){set((at-inset)/travel)}
            dragging=true
            try {
                x(down.position.x);down.consume()
                while(true){
                    val p=awaitPointerEvent().changes.firstOrNull{it.id==id} ?: break
                    x(p.position.x);p.consume();if(!p.pressed)break
                }
            }finally{dragging=false}
        }
    },contentAlignment=Alignment.CenterStart){
        val span=(maxWidth-20.dp).coerceAtLeast(0.dp)
        val track=if(spectrum)6.dp else 4.dp
        Box(Modifier.padding(horizontal=10.dp).fillMaxWidth().height(track).background(if(spectrum)RhythmSpectrum.Base else Color(0xFF48484A),shape))
        Box(Modifier.offset(x=10.dp).width(span*value).height(track).background(accent,shape))
        Box(Modifier.offset(x=span*value).graphicsLayer{scaleX=scale;scaleY=scale}.size(20.dp,if(spectrum)22.dp else 20.dp)
            .background(if(spectrum)accent else Color.White,if(spectrum)RhythmSlant(.15f,.15f) else shape),contentAlignment=Alignment.Center){
            if(spectrum)Box(Modifier.size(2.dp,10.dp).background(RhythmSpectrum.ink(accent)))
        }
    }
}
