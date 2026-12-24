package dev.magictiles.android.game

import android.net.Uri
import android.os.SystemClock
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.zIndex
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.BlurredEdgeTreatment
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import coil.compose.AsyncImage
import dev.magictiles.android.LearningCenter
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.LocalAppearance
import dev.magictiles.android.sources.SourcesScreen
import dev.magictiles.android.model.Track
import dev.magictiles.android.settings.AccountClient
import dev.magictiles.android.settings.tr
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.*

private val Gold=Color(0xFFFFCB60)
private val Ink=Color(0xFF0D0B13)
private val panel=RoundedCornerShape(24.dp)
internal data class GameSelection(val track:Track,val analysis:TrackAnalysis,val custom:List<Tile>?=null,val phonon:PhononResult?=null) { val engine get()=if(phonon!=null) "Phonon" else "Adaptive" }
internal data class Result(val track:String,val difficulty:String,val score:Int,val combo:Int,val misses:Int,val lap:Int)
@Composable
fun GameScreen(
    onMusic:()->Unit,dockTab:Int=1,onDockVisibility:(Boolean)->Unit={},externalDock:Boolean=false,
    onGameplayActive:(Boolean)->Unit={},settingsLanguage:String="system",
    onSettingsLanguage:(String)->Unit={},onReplayGuide:()->Unit={}
) {
    val context=LocalContext.current
    val store=remember{LibraryStore.get(context)}
    val stream=remember{store.observeTracks()}
    val tracks by stream.collectAsState(emptyList())
    val prefs=remember{ context.getSharedPreferences("rhythm-game",0) }
    val scope=rememberCoroutineScope()
    val stylePrefs=remember{context.getSharedPreferences("interface",0)}
    var look by remember{mutableStateOf(stylePrefs.getString("theme","Classic")?:"Classic")}
    var customLooks by remember{mutableStateOf(GameLooks.all(context))}
    var lookDialog by remember{mutableStateOf(false)}
    var beatPulse by remember{mutableStateOf(prefs.getBoolean("beatPulse",true))}
    var lyricsWave by remember{mutableStateOf(prefs.getBoolean("lyricsWave",false))}
    val profileOwner=remember(context){AccountClient.get(context)}
    LaunchedEffect(context){runCatching{profileOwner.initialize()}}
    var difficulty by remember{mutableStateOf(runCatching{Difficulty.valueOf(prefs.getString("difficulty","NORMAL")!!)}.getOrDefault(Difficulty.NORMAL))}
    var selected by remember{mutableStateOf<GameSelection?>(null)}
    var running by remember{mutableStateOf(false)}
    var showSongs by remember{mutableStateOf(false)}
    var showProgress by remember{mutableStateOf(false)}
    var resultTrack by remember{mutableStateOf<String?>(null)}
    var showAnalysis by remember{mutableStateOf(false)}
    var showProfile by remember{mutableStateOf(false)}
    var artworkOpen by remember{mutableStateOf(false)}
    var matchGame by remember{mutableStateOf(false)}
    var spectrumMenu by remember{mutableStateOf(stylePrefs.getString("style","Spectrum")!="Legacy")}
    var showOptions by remember{mutableStateOf(false)}
    var showTiming by remember{mutableStateOf(false)}
    var showMatch by remember{mutableStateOf(false)}
    var showVion by remember{mutableStateOf(false)}
    var status by remember{mutableStateOf<String?>(null)}
    var loading by remember{mutableStateOf<Track?>(null)}
    var progress by remember{mutableFloatStateOf(0f)}
    var job by remember{mutableStateOf<Job?>(null)}
    val latency=prefs.getFloat(RouteOffset.LEGACY,0f)
    val vibrationPreference=remember(prefs){RhythmHapticsPreference(prefs)}
    val vibrationLevel=remember(prefs){mutableIntStateOf(vibrationPreference.read())}
    val haptics=vibrationLevel.intValue>0
    var rollingScore by remember(prefs){mutableStateOf(prefs.getBoolean(RhythmControlRules.ROLLING_SCORE,true))}
    var floatingPoints by remember(prefs){mutableStateOf(prefs.getBoolean(RhythmControlRules.FLOATING_POINTS,true))}
    fun updateVibration(){vibrationLevel.intValue=vibrationPreference.read()}
    val oldStagePause=remember{prefs.getBoolean("stagePause",true)}
    var pauseBeforeCrowns by remember{mutableStateOf(prefs.getBoolean("pauseBeforeCrowns",oldStagePause))}
    var pauseBeforeEndless by remember{mutableStateOf(prefs.getBoolean("pauseBeforeEndless",oldStagePause))}
    fun choose(track:Track,custom:List<Tile>?=null) {
        val previous=selected
        job?.cancel()
        showSongs=false;status=null;loading=track;progress=0f
        job=scope.launch {
            try {
                val customDifficulty=custom?.firstOrNull()?.let { tile -> Difficulty.entries.minBy{abs(it.speed-tile.speed)} }
                if(customDifficulty!=null) difficulty=customDifficulty
                val engine=stylePrefs.getString("engine","Adaptive")
                val imported=if(custom==null) kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                    VionDocuments.load(context,track,difficulty,draft=false,slot=if(engine in setOf("Phonon","Phonon 3"))"Phonon" else "Adaptive")?.first?.normalized()
                } else null
                val usePhonon=engine in setOf("Phonon","Phonon 3") && custom==null && imported==null
                val matching=previous?.takeIf{it.track.id==track.id&&it.track.uri==track.uri}
                val phonon=if(usePhonon) {
                    val base=matching?.phonon?.takeIf{it.neuralSeparation==(engine=="Phonon 3")}
                    if(base!=null)base else if(engine=="Phonon 3"){
                        val mix=PhononEngine.analyze(context,track){progress=it*.30f}
                        PhononThreePolicy.solo(mix,DemucsStems.readiness(context),onFallback={reason->
                            val mode=if(mix.hybrid)"Phonon 2" else "Phonon DSP"
                            status=if(reason==null)"Stem analysis couldn't complete. Using $mode."
                                else reason.reason+" Using "+mode+"."
                        }){
                            val stems=DemucsStems.analyze(context,track){progress=.30f+it*.70f}
                            kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default){stems.fuse(mix)}
                        }
                    }else PhononEngine.analyze(context,track){progress=it}
                } else null
                val analysis=if(phonon!=null) phonon.gameAnalysis()
                    else matching?.analysis?.takeIf{matching.phonon==null} ?: AdaptiveAudio.analyze(context,Uri.parse(track.uri)){progress=it}
                if(analysis.attacks.isEmpty() && custom==null && imported==null && phonon?.chart(difficulty).isNullOrEmpty())
                    error("No playable attacks were detected in this audio.")
                selected=GameSelection(track,analysis,custom?:imported,phonon)
                if(phonon!=null && !phonon.hybrid) status="Phonon DSP analysis (neural model unavailable)."
            } catch(e:CancellationException){throw e}
            catch(e:Exception){status=e.localizedMessage?:"Could not analyze the song"}
            finally {if(kotlinx.coroutines.currentCoroutineContext()[Job]?.isCancelled!=true) loading=null}
        }
    }
    val import=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()){uri->
        if(uri!=null) scope.launch {
            try {choose(store.importFile(uri))}
            catch(e:CancellationException){throw e}
            catch(e:Exception){status=e.localizedMessage?:"Could not import audio"}
        }
    }
    val song=selected
    val inSettings=if(externalDock)dockTab==2 else showOptions
    val profileSnapshot=if(inSettings||look=="Profile Adaptive")profileOwner.profile.collectAsState().value else null
    val profilePalette=rhythmProfilePalette(profileSnapshot)
    var artTone by remember(song?.track?.artworkUri,look){mutableStateOf<GamePalette?>(null)}
    LaunchedEffect(song?.track?.artworkUri,look){
        artTone=null
        val cover=song?.track?.artworkUri ?: return@LaunchedEffect
        if(look!="Adaptive")return@LaunchedEffect
        val image=coil.request.ImageRequest.Builder(context).data(cover).size(64).allowHardware(false).build()
        val result=coil.Coil.imageLoader(context).execute(image)
        val bitmap=(result.drawable as? android.graphics.drawable.BitmapDrawable)?.bitmap
        artTone=bitmap?.let(GameLooks::artwork)
    }
    val palette=remember(look,customLooks,artTone,profilePalette){
        if(look=="Profile Adaptive"&&profilePalette!=null)profilePalette else GameLooks.resolve(look,customLooks,artTone)
    }
    val gameplayActive=(running&&song!=null)||matchGame
    val dockVisible=!gameplayActive&&!showMatch&&!showProgress&&!showAnalysis&&!showProfile&&!showVion&&!artworkOpen
    LaunchedEffect(dockVisible){onDockVisibility(dockVisible)}
    LaunchedEffect(gameplayActive){onGameplayActive(gameplayActive)}
    val dockCallback by rememberUpdatedState(onDockVisibility)
    val gameplayCallback by rememberUpdatedState(onGameplayActive)
    DisposableEffect(Unit){onDispose{dockCallback(true);gameplayCallback(false)}}
    fun openResults(track:String?){resultTrack=track;showProgress=true}
    fun importAudio(){import.launch(arrayOf("audio/*"))}
    fun setDifficulty(d:Difficulty){if(difficulty!=d){difficulty=d;prefs.edit().putString("difficulty",d.name).apply();song?.let{choose(it.track)}}}
    if(running && song!=null) {
        val notes=remember(song,difficulty){song.custom ?: song.phonon?.chart(difficulty) ?: AdaptiveChart.generate(song.analysis.attacks,song.analysis.duration,difficulty)}
        if(notes.isNotEmpty()){
            PlayingGame(song,notes,difficulty,haptics,latency.toDouble()/1000,pauseBeforeCrowns,
                best=0,onResult={},onExit={running=false},pauseBeforeEndless=pauseBeforeEndless)
            return
        }
        SideEffect {running=false;status="No tiles for this song"}
    }
    if(showProgress){GameProgressScreen(resultTrack){showProgress=false};return}
    if(showProfile){dev.magictiles.android.settings.AccountPage{showProfile=false};return}
    if(showAnalysis&&song!=null){RhythmAnalysisPage(song,difficulty){showAnalysis=false};return}
    if(showMatch){MatchScreen(tracks,difficulty,haptics,latency/1000.0,onGameplayActive={matchGame=it}){showMatch=false};return}
    if(showVion) {
        VionScreen(tracks,onClose={showVion=false},onPlay={track,tiles->showVion=false;choose(track,tiles)},initialTrackId=song?.track?.id,initialDifficulty=difficulty,initialChart=song)
        return
    }
    var settingsPage by rememberSaveable { mutableStateOf(GameSettingsPage.Home.name) }
    val currentSettingsPage=GameSettingsPage.entries.firstOrNull{it.name==settingsPage}?:GameSettingsPage.Home
    var librarySheet by rememberSaveable{mutableStateOf(false)}
    var frames by remember(prefs){mutableIntStateOf(RhythmSettingsPolicy.normalizedFps(prefs.getInt(gameFpsKey,0)))}
    var engineSummary by remember(stylePrefs,dockTab){mutableStateOf(stylePrefs.getString("engine","Adaptive") ?: "Adaptive")}
    fun closeSettings(){
        lookDialog=false
        settingsPage=GameSettingsPage.Home.name
        showOptions=false
    }
    BackHandler(enabled=inSettings&&!showTiming&&!lookDialog&&!librarySheet&&currentSettingsPage!=GameSettingsPage.Cloud&&
        (!externalDock||currentSettingsPage!=GameSettingsPage.Home)){
        if(currentSettingsPage==GameSettingsPage.Home)closeSettings() else settingsPage=GameSettingsPage.Home.name
    }
    if(externalDock && dockTab==0){
        RhythmProfile(tracks,palette,spectrumMenu,{showProfile=true},{openResults(null)})
    }else if(inSettings){
        val adaptive=rhythmSettingsArtwork(song?.track?.artworkUri,
            currentSettingsPage==GameSettingsPage.Appearance||lookDialog)?:artTone
        val settingsPalette=remember(look,customLooks,adaptive,profilePalette){GameLooks.settingsPalette(look,customLooks,adaptive,profilePalette)}
        val accent=if(spectrumMenu)RhythmSpectrum.accent(settingsPalette.accent) else settingsPalette.accent
        val reduced=rhythmReduced()
        fun chooseTheme(key:String){
            look=key
            stylePrefs.edit().putString("theme",key).apply()
        }
        Box(Modifier.fillMaxSize().then(if(externalDock)Modifier else Modifier.safeDrawingPadding())){
        GameSettingsNavigation(currentSettingsPage,spectrumMenu,settingsPalette.screen,accent,engineSummary,{settingsPage=it.name},
            fps=frames,language=settingsLanguage,onLanguage=onSettingsLanguage,openLibrary={librarySheet=true},
            dismiss=if(externalDock)null else ::closeSettings,tips=rememberGameSettingsTips(stylePrefs),
            interactive=!lookDialog&&!librarySheet&&!showTiming){destination->
            when(destination){
                GameSettingsPage.Appearance->{
                    GameSettingsSection("Interface style",spectrumMenu){
                        GameSettingsInterfaceStyle(spectrumMenu,accent){enabled->
                            spectrumMenu=enabled
                            stylePrefs.edit().putString("style",if(enabled)"Spectrum" else "Legacy").apply()
                        }
                    }
                    GameSettingsSection("Tile theme",spectrumMenu){
                        GameTileThemeSettings(look,customLooks,accent,spectrumMenu,::chooseTheme,{lookDialog=true},
                            adaptive=adaptive,profile=profilePalette)
                    }
                    GameSettingsSection("Background & particles",spectrumMenu){
                        GameBackgroundSettings(look,settingsPalette,accent,spectrumMenu,beatPulse,{value->
                            beatPulse=value;prefs.edit().putBoolean("beatPulse",value).apply()
                        },legacyAccent=settingsPalette.accent)
                    }
                }
                GameSettingsPage.Lyrics->{
                    val notice=if(lyricsWave)rhythmLocalLyricsNotice(store,song?.track?.id) else null
                    RhythmBackgroundLyricsSettings(prefs,lyricsWave,{lyricsWave=it},accent,spectrumMenu,look,
                        timingSummary=notice?.timing,semanticWordCount=notice?.count,palettePreview=settingsPalette)
                }
                GameSettingsPage.Performance->GameSettingsPerformance(frames,accent,spectrumMenu){requested->
                    frames=RhythmSettingsPolicy.normalizedFps(requested)
                    prefs.edit().putInt(gameFpsKey,frames).apply()
                }
                GameSettingsPage.Cloud->CompositionLocalProvider(LocalAppearance provides if(spectrumMenu)Appearance.Spectrum else Appearance.IOS18){
                    SourcesScreen(onBack={settingsPage=GameSettingsPage.Home.name},onPlay={_,_->},gameSettings=true,
                        backEnabled=LocalGameSettingsDestinationActive.current)
                }
                GameSettingsPage.Help->LearningCenter(onBack={settingsPage=GameSettingsPage.Home.name},onReplay={
                    closeSettings()
                    onReplayGuide()
                })
                GameSettingsPage.Gameplay->{
                    val allow=loading==null&&!running
                    GameSettingsSection("Chart engine",spectrumMenu){
                        PhononChoice(enabled=allow,cards={current,names,select->
                            GameEngineArtCards(names,current,allow,spectrumMenu,accent,choose=select)
                        }){
                            engineSummary=stylePrefs.getString("engine","Adaptive") ?: "Adaptive"
                            selected?.let { choose(it.track) }
                        }
                        GameSettingsHint(if(song?.custom!=null)"Custom map is active. The selected engine applies to automatic maps." else
                            "Changing engine regenerates automatic maps without deleting songs, records or custom maps.")
                        if(!allow)GameSettingsHint("Engine selection is unavailable during analysis or gameplay.")
                    }
                    GameSettingsSection("Stage transitions",spectrumMenu){
                        GameSettingToggle("Pause before Crown Mode",pauseBeforeCrowns,spectrumMenu,accent){
                            pauseBeforeCrowns=it;prefs.edit().putBoolean("pauseBeforeCrowns",it).apply()
                        }
                        GameSettingToggle("Pause before Endless Mode",pauseBeforeEndless,spectrumMenu,accent){
                            pauseBeforeEndless=it;prefs.edit().putBoolean("pauseBeforeEndless",it).apply()
                        }
                        GameSettingsHint("Skip the optional three-second break. The normal approach, medals and speed progression remain unchanged.")
                    }
                    GameSettingsSection("Gameplay feedback",spectrumMenu){
                        GameImpactOptions(palette.accent,spectrumMenu)
                        GameSettingsHint("Tile flashes and particles are independent of score judgments.")
                        GameSettingToggle("Rolling score in gameplay",rollingScore,spectrumMenu,accent){
                            rollingScore=it;prefs.edit().putBoolean(RhythmControlRules.ROLLING_SCORE,it).apply()
                        }
                        GameSettingToggle("Floating hold points",floatingPoints,spectrumMenu,accent){
                            floatingPoints=it;prefs.edit().putBoolean(RhythmControlRules.FLOATING_POINTS,it).apply()
                        }
                        GameSettingsHint("Results keep their number animations.")
                    }
                }
                GameSettingsPage.Audio->{
                    GameSettingsSection("Levels",spectrumMenu){
                        GameMusicVolume(spectrumMenu,accent)
                        GameVibrationControl(vibrationPreference,vibrationLevel.intValue,spectrumMenu,accent){updateVibration()}
                    }
                    GameSettingsSection("Audio timing",spectrumMenu){
                        GameSettingsDestination(GameSettingsGlyph.Headphones,"Calibrate audio timing","",accent,spectrumMenu){showTiming=true}
                        GameSettingsHint("Calibration is saved separately for each audio output.")
                    }
                }
                GameSettingsPage.Home->Unit
            }
        }
        BackHandler(enabled=lookDialog){lookDialog=false}
        AnimatedVisibility(lookDialog,modifier=Modifier.fillMaxSize(),
            enter=if(reduced)EnterTransition.None else slideInHorizontally(tween(320,easing=RhythmSpectrum.Motion)){it},
            exit=if(reduced)ExitTransition.None else slideOutHorizontally(tween(300,easing=RhythmSpectrum.Motion)){it}){
            GameThemeStudio(context,look,tracks,spectrumMenu,::chooseTheme,{lookDialog=false},adaptive,profilePalette,
                changed={customLooks=it})
        }
        }
        if(librarySheet)GamePlaylistLibrary(store,tracks,settingsPalette,spectrumMenu){librarySheet=false}
    }else if(spectrumMenu){
        Box(Modifier.then(if(externalDock)Modifier else Modifier.safeDrawingPadding())){
            SpectrumRhythmMenu(tracks,song,loading,progress,difficulty,palette,status,onMusic.takeUnless{externalDock},::importAudio,
                {choose(it)},::setDifficulty,{running=true},{job?.cancel();loading=null},{showMatch=true},
                {showAnalysis=true},{showVion=true},::openResults,{artworkOpen=it})
        }
    }else Box(Modifier.fillMaxSize().background(Brush.verticalGradient(palette.menu))) {
        Canvas(Modifier.fillMaxSize()) {
            drawCircle(palette.accent.copy(alpha=.20f), size.width*.7f, Offset(size.width*.85f,size.height*.12f))
            drawCircle(palette.deep.copy(alpha=.14f), size.width*.58f, Offset(0f,size.height*.7f))
        }
        Column(Modifier.fillMaxSize().then(if(externalDock)Modifier else Modifier.safeDrawingPadding()).verticalScroll(rememberScrollState()).padding(horizontal=20.dp).padding(top=8.dp,bottom=10.dp),
            verticalArrangement=Arrangement.spacedBy(14.dp)) {
            if(!externalDock)Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceBetween){
                TextButton(onClick=onMusic,modifier=Modifier.semantics{contentDescription="Open music"}) {
                    Icon(Icons.Default.MusicNote,null,tint=Gold)
                    Spacer(Modifier.width(6.dp));Text("Music",color=Color.White)
                }
                IconButton(onClick={showOptions=true}){Icon(Icons.Default.Settings,"Game settings",tint=Color.White)}
            }
            Text("MAGIC TILES",fontWeight=FontWeight.Black,fontSize=35.sp,color=Color.White)
            Text("Play your music",color=Color.White.copy(alpha=.65f))
            ElevatedCard(colors=CardDefaults.elevatedCardColors(containerColor=palette.card),shape=panel,
                modifier=Modifier.fillMaxWidth().clickable{showSongs=true}) {
                Row(Modifier.fillMaxWidth().padding(16.dp),verticalAlignment=Alignment.CenterVertically){
                    val art=song?.track?.artworkUri
                    if(art!=null) AsyncImage(art,null,modifier=Modifier.size(58.dp).clip(RoundedCornerShape(12.dp)))
                    else Box(Modifier.size(58.dp).background(Color(0xFF3B2E50),RoundedCornerShape(12.dp)),contentAlignment=Alignment.Center){Icon(Icons.Default.MusicNote,null,tint=Gold)}
                    Column(Modifier.weight(1f).padding(horizontal=12.dp)){
                        Text(song?.track?.title?:"Choose your song",color=Color.White,fontWeight=FontWeight.Bold,maxLines=1,overflow=TextOverflow.Ellipsis)
                        Text(song?.track?.artist?:"MP3, WAV, M4A",color=Color.White.copy(alpha=.6f),maxLines=1)
                    }
                    Icon(Icons.Default.ChevronRight,null,tint=Color.White)
                }
            }
            Row(horizontalArrangement=Arrangement.spacedBy(5.dp)) {
                Difficulty.entries.forEach{d->
                    FilterChip(selected=difficulty==d,enabled=loading==null,onClick={setDifficulty(d)},
                        label={Text(d.title,maxLines=1)},modifier=Modifier.weight(1f))
                }
            }
            if(loading!=null) {
                val animated by animateFloatAsState(progress,label="song analysis")
                Text("Analyzing ${loading?.title}",color=Color.White,maxLines=1)
                LinearProgressIndicator(progress={animated},modifier=Modifier.fillMaxWidth(),color=Gold)
                TextButton(onClick={job?.cancel();loading=null}){Text("Cancel",color=Color.White)}
            }
            Button(onClick={if(song==null) showSongs=true else running=true},enabled=loading==null,
                colors=ButtonDefaults.buttonColors(containerColor=Gold,contentColor=Ink),modifier=Modifier.fillMaxWidth().height(56.dp)) {
                Icon(Icons.Default.PlayArrow,null);Spacer(Modifier.width(6.dp));Text("Play",fontWeight=FontWeight.Black)
            }
            if(status!=null) Text(status.orEmpty(),color=Color(0xFFFFABA3))
            Row(horizontalArrangement=Arrangement.spacedBy(8.dp)){
                OutlinedButton(onClick={showVion=true},modifier=Modifier.weight(1f)){Text("VION Studio",color=Color.White)}
                OutlinedButton(onClick={openResults(null)},modifier=Modifier.weight(1f)){Text("Progress",color=Color.White)}
            }
            OutlinedButton(onClick={showMatch=true},modifier=Modifier.fillMaxWidth()){Text("Multiplayer",color=Color.White)}
        }
    }
    if(showSongs){
        AlertDialog(onDismissRequest={showSongs=false},title={Text("Choose your song")},text={
            Column {
                TextButton(onClick={showSongs=false;import.launch(arrayOf("audio/*"))}){Text("Import audio")}
                if(tracks.isEmpty()) Text("Your music library is empty.")
                else LazyColumn(Modifier.heightIn(max=320.dp)){
                    items(tracks,key={it.id}){track->ListItem(headlineContent={Text(track.title)},supportingContent={Text(track.artist)},
                        modifier=Modifier.clickable{choose(track)})}
                }
            }
        },confirmButton={TextButton(onClick={showSongs=false}){Text("Close")}})
    }
    if(showTiming)RouteTimingDialog(spectrumMenu,palette.accent,palette.screen){showTiming=false}
}

@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
@Composable
internal fun PlayingGame(song:GameSelection,tiles:List<Tile>,difficulty:Difficulty,haptic:Boolean,latency:Double,
                        pauseBeforeCrowns:Boolean,best:Int,onResult:(Result)->Unit,onExit:()->Unit,
                        match:MatchStart?=null,onMatchStats:(JSONObject,Boolean)->Unit={_,_->},
                        matchHud:(@Composable (Color)->Unit)?=null,pauseBeforeEndless:Boolean=pauseBeforeCrowns) {
    val context=LocalContext.current
    val lifecycle=LocalLifecycleOwner.current.lifecycle
    val style=remember{context.getSharedPreferences("interface",0)}
    val localOptions=remember{context.getSharedPreferences("rhythm-game",0)}
    val look=remember{style.getString("theme","Classic")?:"Classic"}
    val spectrum=remember{style.getString("style","Spectrum")!="Legacy"}
    val beatPulse=remember{localOptions.getBoolean("beatPulse",true)}
    val rollingScore=remember(localOptions){localOptions.getBoolean(RhythmControlRules.ROLLING_SCORE,true)}
    val floatingPoints=remember(localOptions){localOptions.getBoolean(RhythmControlRules.FLOATING_POINTS,true)}
    val showTimingLabels=remember(localOptions){localOptions.getBoolean(RhythmControlRules.SHOW_TIMING,true)}
    val particleDensity = remember(localOptions){localOptions.getFloat("particleDensity",1f).coerceIn(0f,1f)}
    val impactStyle = remember(localOptions) { BoardImpactStyle(
        localOptions.getBoolean("impactFlashes",true), particleDensity>0f,
        localOptions.getString("hitColor","White") ?: "White"
    ) }
    val reduceImpacts = rhythmReduced()
    var gameTone by remember(song.track.artworkUri,look){mutableStateOf<GamePalette?>(null)}
    val accountClient=remember(context){AccountClient.get(context)}
    val profilePlayback=if(look=="Profile Adaptive")accountClient.profile.collectAsState().value else null
    val profileTone=rhythmProfilePalette(profilePlayback)
    val palette=remember(look,gameTone,profileTone){
        if(look=="Profile Adaptive"&&profileTone!=null)profileTone else GameLooks.resolve(look,GameLooks.all(context),gameTone)
    }
    var lyrics by remember{mutableStateOf<List<dev.magictiles.android.player.LyricLine>>(emptyList())}
    LaunchedEffect(song,look){
        if(look=="Adaptive"){
            val cover=song.track.artworkUri
            if(cover!=null) {
                val request=coil.request.ImageRequest.Builder(context).data(cover).size(64).allowHardware(false).build()
                gameTone=(coil.Coil.imageLoader(context).execute(request).drawable as? android.graphics.drawable.BitmapDrawable)?.bitmap?.let(GameLooks::artwork)
            }
        }
        if(localOptions.getBoolean("lyricsWave",false)) {
            val text=match?.material?.lyrics ?: LibraryStore.get(context).lyrics(song.track.id)
            lyrics=text?.let(dev.magictiles.android.player.LyricTimeline::parse).orEmpty().filter{it.at!=null}
        }
    }
    val playHaptic=rememberGameHapticPulse(haptic,localOptions)
    val actualOutput=remember(song){GameRouteMonitor()}
    val routed by actualOutput.actual.collectAsState()
    val timingPrefs=remember(context){GameAudioRoute.preferences(context)}
    val audioManager=remember(context){context.getSystemService(android.content.Context.AUDIO_SERVICE) as android.media.AudioManager}
    val gainPreference=remember(context.applicationContext){GameVolumePreference(context)}
    val media=remember(song){ExoPlayer.Builder(context,actualOutput.renderer(context)).build().apply{
        setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_GAME).setContentType(C.AUDIO_CONTENT_TYPE_MUSIC).build(),true)
        setHandleAudioBecomingNoisy(true)
        volume=gainPreference.read()
        setMediaItem(MediaItem.fromUri(song.track.uri));prepare()
    }}
    var run by remember(song){mutableStateOf(GameRun(tiles,song.analysis.duration,match?.material?.offer?.mode))}
    fun secondsFor(route:TimingRoute?)=GameAudioRoute.offset(timingPrefs,route,(latency*1000).toFloat())/1000.0
    var roundLatency by remember(song){mutableDoubleStateOf(secondsFor(GameAudioRoute.expected(audioManager)))}
    var previousOutput by remember(song){mutableStateOf<String?>(null)}
    var audioPlaying by remember(song){mutableStateOf(false)}
    var lastRouteCheck=remember(song){0.0}
    var tick by remember{mutableIntStateOf(0)}
    var mode by remember{mutableStateOf(if(match==null) "ready" else "playing")}
    var lastMatchState by remember{mutableStateOf("playing")}
    var lastMatchProgress by remember{mutableDoubleStateOf(0.0)}
    var error by remember{mutableStateOf<String?>(null)}
    var startAt by remember{mutableDoubleStateOf(match?.at?:0.0)}
    var tailAt by remember{mutableDoubleStateOf(0.0)}
    var countdown by remember{mutableIntStateOf(0)} // existing multiplayer display
    val solo=remember(song){SoloRoundTime()}
    val stagePauses=SoloStagePauses(pauseBeforeCrowns,pauseBeforeEndless)
    var stageRemaining by remember{mutableDoubleStateOf(0.0)}
    var resumeRemaining by remember{mutableDoubleStateOf(0.0)}
    val requestFrames=remember(localOptions){RhythmSettingsPolicy.normalizedFps(localOptions.getInt(gameFpsKey,0))}
    RhythmGameRefreshRate(active=error==null &&
        ((mode=="playing"&&!run.failed)||(mode=="paused"&&resumeRemaining>0.0)),fps=requestFrames)
    val clock=remember{SmoothClock()}
    val matchClock=remember(match){AttemptClock()}
    val progressStore=remember(context){GameProgress.get(context)}
    val chartKey by produceState("",tiles,difficulty,song.engine,match){value=if(match==null)kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default){
        ProgressRules.chartKey(tiles,difficulty,song.engine,when{song.engine!="Phonon"->"2";song.custom!=null->"p1";song.phonon?.neuralSeparation==true->"p3";else->"p2"})
    } else ""}
    var attempt by remember(song){mutableStateOf<GameAttempt?>(null)}
    var savedWall by remember(song){mutableDoubleStateOf(0.0)}
    val progressProfile by accountClient.profile.collectAsState()
    val shownBestOwner=ProgressRules.displayedBestOwner(attempt,progressProfile?.optString("id")?.takeIf{it.isNotBlank()})
    val shownBest=if(match!=null||song.custom!=null||chartKey.isEmpty()) 0 else
        key(song.track.id,chartKey,shownBestOwner){
            val best by remember(progressStore){progressStore.best(shownBestOwner,song.track.id,chartKey)}.collectAsState(0)
            best
        }
    var lastHost=remember{0.0}
    fun host()=SystemClock.elapsedRealtimeNanos()/1e9
    fun sendMatch(state:String,event:Boolean=false){
        if(match==null) return
        val progress=max(lastMatchProgress,if(state=="finished")1.0 else (run.clock/song.analysis.duration).coerceIn(0.0,1.0))
        lastMatchProgress=progress
        if(state!=lastMatchState || event) lastMatchState=state
        onMatchStats(json("score" to run.score,"combo" to run.combo,"perfect" to run.perfect,"great" to run.great,
            "cool" to run.cool,"miss" to run.misses,"progress" to progress,"state" to state,"continues" to run.continues,"xpSeconds" to min(matchClock.active,song.analysis.duration).toInt().coerceIn(0,1800)),event)
    }
    fun checkpoint(completedLap:Boolean=false,notifyAccount:Boolean=true){
        if(match==null)attempt?.snapshot(run,completedLap)?.let{progressStore.record(it,notifyAccount)}
    }
    fun result(completedLap:Boolean=false){checkpoint(completedLap);onResult(Result(song.track.title,difficulty.title,run.score,run.maxCombo,run.misses,run.lap))}
    fun isForeground()=lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)
    fun restart(){
        checkpoint();attempt=null;savedWall=0.0;media.pause();media.seekTo(0);media.setPlaybackSpeed(1f)
        solo.reset();stageRemaining=0.0;resumeRemaining=0.0
        run=GameRun(tiles,song.analysis.duration,match?.material?.offer?.mode);mode="ready";countdown=0;tailAt=0.0;tick++
    }
    fun begin(){
        if(match!=null || !isForeground())return
        roundLatency=secondsFor(GameAudioRoute.expected(audioManager) ?: routed)
        previousOutput=null
        attempt=GameAttempt(song.track.title,song.track.id,difficulty,song.engine,chartKey,song.custom!=null,accountClient.profile.value?.optString("id")?.takeIf{it.isNotBlank()})
        media.seekTo(0);media.setPlaybackSpeed(run.rate.toFloat())
        solo.begin(host(),false);run.step(-SoloRoundTime.PREROLL_SECONDS*run.rate-roundLatency*run.rate,0.0)
        mode="playing"
    }
    fun nextSoloLap(now:Double){
        result(completedLap=true)
        run.nextLap()
        media.pause();media.seekTo(0);media.setPlaybackSpeed(run.rate.toFloat())
        val showStage=stagePauses.before(run.lap)
        solo.begin(now,showStage);stageRemaining=solo.stageRemaining(now)
        run.step(-SoloRoundTime.PREROLL_SECONDS*run.rate-roundLatency*run.rate,0.0)
    }
    fun pause(){
        if(match!=null || (mode!="playing" && mode!="ready"))return
        solo.pause(host());resumeRemaining=0.0;mode="paused"
        attempt?.clock?.interrupt();media.pause();run.suspendSoloHolds();checkpoint();tick++
    }
    fun interrupt(){
        if(match!=null)return
        solo.cancelResume();resumeRemaining=0.0
        if(mode=="playing")pause()
    }
    fun askResume(){
        if(match==null && mode=="paused" && isForeground() && solo.requestResume(host()))
            resumeRemaining=SoloRoundTime.RESUME_SECONDS
    }
    fun failSolo(now:Double){
        solo.pause(now);resumeRemaining=0.0;attempt?.clock?.interrupt()
        mode="failed";media.pause();result()
    }
    fun revive(){
        if(match!=null){run.continueRun();sendMatch("playing",true);tick++;return}
        if(mode!="failed" || !isForeground())return
        val now=host()
        run.continueRun()
        val play=solo.revive(now,run.clock+roundLatency*run.rate,song.analysis.duration,run.rate)
        mode="playing"
        if(solo.phase==SoloPhase.REACHED_END)nextSoloLap(now)
        else if(play){clock.reset(media.currentPosition/1000.0,now);media.play()}
        tick++
    }
    fun leave(){
        if(match==null && mode!="ready") checkpoint()
        solo.cancelResume()
        onExit()
    }
    val interruptRef by rememberUpdatedState(::interrupt)
    val advanceTail by rememberUpdatedState<()->Unit>{
        if(match==null && mode=="playing")solo.beginTail(host())
    }
    DisposableEffect(media){
        val gain=observeGamePlayerGain(media,gainPreference)
        val listener=object:Player.Listener{
            override fun onPlayerError(e:PlaybackException){error=e.localizedMessage?:e.errorCodeName;interruptRef()}
            override fun onPlaybackSuppressionReasonChanged(reason:Int){
                if(reason==Player.PLAYBACK_SUPPRESSION_REASON_TRANSIENT_AUDIO_FOCUS_LOSS)interruptRef()
            }
            override fun onPlaybackStateChanged(state:Int){if(state==Player.STATE_ENDED)advanceTail()}
            override fun onIsPlayingChanged(isPlaying:Boolean){
                audioPlaying=isPlaying
                if(isPlaying)actualOutput.update() else if(match==null)solo.breakAudioInterval()
            }
        }
        media.addListener(listener)
        onDispose{gain.close();media.removeListener(listener);actualOutput.close();media.release()}
    }
    DisposableEffect(lifecycle){
        val obs=LifecycleEventObserver{_,event->
            if(event==Lifecycle.Event.ON_PAUSE || event==Lifecycle.Event.ON_STOP) interruptRef()
        }
        lifecycle.addObserver(obs)
        onDispose{lifecycle.removeObserver(obs)}
    }
    LaunchedEffect(routed?.fingerprint,mode,audioPlaying){
        val output=routed ?: return@LaunchedEffect
        val previous=previousOutput
        if(previous==output.fingerprint || !media.isPlaying && previous==null)return@LaunchedEffect
        if(match==null && previous!=null && mode=="playing")interruptRef()
        // Online rounds keep the accepted correction once audio has started.
        if(match==null || previous==null)roundLatency=secondsFor(output)
        previousOutput=output.fingerprint
    }
    BackHandler {
        if(match==null && resumeRemaining>0.0){solo.cancelResume();resumeRemaining=0.0}
        else if(match==null && mode=="playing")pause() else leave()
    }
    LaunchedEffect(media) {
        while(true) withFrameNanos {
            val now=host()
            if(media.isPlaying && actualOutput.actual.value==null && now-lastRouteCheck>.15){
                lastRouteCheck=now;actualOutput.update()
            }
            val dt=if(lastHost<=0) 0.0 else (now-lastHost).coerceIn(0.0,.10)
            lastHost=now
            if(match==null){
                // Solo never lets background elapsed time complete a Resume or Stage transition.
                if(!isForeground()){interrupt();return@withFrameNanos}
                if(mode=="paused"){
                    when(val recovery=solo.tickResume(now)){
                        ResumeStep.Idle->Unit
                        is ResumeStep.Counting->resumeRemaining=recovery.remaining
                        is ResumeStep.Resume->{
                            resumeRemaining=0.0
                            mode=if(solo.phase==SoloPhase.READY)"ready" else "playing"
                            if(recovery.playAudio){clock.reset(media.currentPosition/1000.0,now);media.play()}
                        }
                    }
                    return@withFrameNanos
                }
                if(mode!="playing")return@withFrameNanos
                stageRemaining=solo.stageRemaining(now)
                if(stageRemaining>0.0)return@withFrameNanos
                val rate=run.rate
                val correction=roundLatency*rate
                val duration=song.analysis.duration
                if(solo.phase==SoloPhase.PREROLL && solo.startAudio(now)){
                    // Solo always starts from the prepared beginning; never extrapolate from wall time.
                    clock.reset(media.currentPosition/1000.0,now);media.play()
                }
                if(solo.phase==SoloPhase.AUDIO && media.playbackState==Player.STATE_ENDED)solo.beginTail(now)
                val playing=solo.phase==SoloPhase.AUDIO && media.isPlaying
                val elapsed=solo.audibleDelta(now,playing)
                val playableClock=when(solo.phase){
                    SoloPhase.PREROLL->solo.preroll(now,rate)-correction
                    SoloPhase.AUDIO->{
                        if(!media.playWhenReady){pause();return@withFrameNanos}
                        val audio=media.currentPosition/1000.0
                        if(!playing)clock.reset(audio,now)
                        min(duration,(if(playing)clock.advance(audio,now,rate) else audio)-correction)
                    }
                    SoloPhase.TAIL->solo.tail(now,duration,rate,correction,run.clock)
                    else->return@withFrameNanos
                }
                attempt?.let{active->
                    active.clock.advance(now,elapsed,inRealPlay=playing&&!run.failed,playingAudio=playing,held=run.hasValidHold)
                    if(active.clock.wall-savedWall>=20){checkpoint(notifyAccount=false);savedWall=active.clock.wall}
                }
                val oldScore=run.score
                if(solo.phase==SoloPhase.TAIL && playableClock>=duration){
                    solo.reachedEnd();run.finishSoloAudio()
                    if(run.failed)failSolo(now)else nextSoloLap(now)
                }else {
                    run.step(playableClock,elapsed)
                    if(run.failed)failSolo(now)
                }
                if(run.lap>=2 && abs(media.playbackParameters.speed-run.rate)>=.012)media.setPlaybackSpeed(run.rate.toFloat())
                if(run.score>oldScore)playHaptic()
                tick++
                return@withFrameNanos
            }
            // Multiplayer keeps the original server deadline, catch-up seek, media tail and state reports.
            if(mode!="playing")return@withFrameNanos
            val t=when {
                now<startAt -> (now-startAt)*run.rate
                media.playbackState==Player.STATE_ENDED -> {
                    if(tailAt==0.0)tailAt=now
                    song.analysis.duration+(now-tailAt)*run.rate
                }
                !media.playWhenReady -> {
                    if(now-startAt>.07)media.seekTo(((now-startAt)*1000).toLong().coerceIn(0L,(song.analysis.duration*1000).toLong()))
                    clock.reset(media.currentPosition/1000.0,now);media.play();media.currentPosition/1000.0
                }
                media.isPlaying -> clock.advance(media.currentPosition/1000.0,now,run.rate)
                else -> media.currentPosition/1000.0
            }
            if(run.lap>=2 && abs(media.playbackParameters.speed-run.rate)>=.012) media.setPlaybackSpeed(run.rate.toFloat())
            countdown=ceil(startAt-now-1.3).toInt().coerceIn(0,3)
            matchClock.advance(now,dt,inRealPlay=now>=startAt && !run.failed && tailAt==0.0,playingAudio=media.isPlaying && isForeground(),held=run.hasValidHold)
            val oldScore=run.score
            run.step(t-roundLatency*run.rate,dt)
            if(run.score>oldScore)playHaptic()
            if(now>=startAt){
                if(run.failed&&lastMatchState=="playing") {
                    if(match.material.offer.mode in setOf(MatchMode.SURVIVAL,MatchMode.ENSEMBLE)) {sendMatch("eliminated",true);mode="roundDone";media.pause()}
                    else sendMatch("continue",true)
                }else if(t>song.analysis.duration+2.6 || (tailAt>0 && run.visible().isEmpty())) {
                    sendMatch("finished",true);mode="roundDone";media.pause()
                }else sendMatch(if(run.failed)"continue" else "playing")
            }
            tick++
        }
    }
    BoxWithConstraints(Modifier.fillMaxSize().background(Ink)) {
        val fieldWidth=maxWidth;val fieldHeight=maxHeight
        Box(Modifier.fillMaxSize().then(if(mode=="paused"||mode=="failed")Modifier.blur(9.dp,edgeTreatment=BlurredEdgeTreatment.Rectangle) else Modifier)){
        GameVisualBackdrop(match?.material?.offer?.parts?.get(2)?.sha ?: song.track.id,song.analysis,palette,look,lyrics,{run.clock},{run.rate},{tick},mode=="playing",beatPulse,Modifier.fillMaxSize(),
            impact={run.boardImpacts.latest()},impactStyle=impactStyle)
        Canvas(Modifier.fillMaxSize().pointerInput(run){
            awaitPointerEventScope {
                while(true) {
                    val event=awaitPointerEvent()
                    if(mode!="playing" || countdown>0 || (match!=null && host()<startAt) ||
                        (match==null && (!isForeground() || solo.stageRemaining(host())>0.0 || solo.isPaused)))continue
                    event.changes.forEach{c->
                        val x=c.position.x/size.width.toDouble();val y=c.position.y/size.height.toDouble()
                        val oldScore=run.score;val priorContacts=run.contacts
                        when {
                            c.pressed&&!c.previousPressed->run.down(c.id.value,x,y,(SystemClock.uptimeMillis()-c.uptimeMillis)/1000.0)
                            !c.pressed&&c.previousPressed->run.up(c.id.value)
                            c.pressed->run.move(c.id.value,x,y)
                        }
                        if(run.contacts>priorContacts){if(match==null)attempt?.clock?.touch(host()) else matchClock.touch(host())}
                        if(run.score>oldScore)playHaptic()
                        c.consume()
                    }
                    if(match==null && run.failed && mode=="playing")failSolo(host())
                    tick++
                }
            }
        }) {
            @Suppress("UNUSED_VARIABLE") val frame=tick
            drawRhythmBoard(run,palette,look,mode!="ready"&&countdown==0&&stageRemaining<=0,impactStyle,reduceImpacts)
        }
        }
        val refresh=tick
        val top=WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
        val controlsY=fieldHeight*.025f+9.dp-22.dp
        val hudTop=maxOf(fieldHeight*.055f+6.dp,top+4.dp)
        if(mode!="failed" && particleDensity>0f && !reduceImpacts){
            Canvas(Modifier.align(Alignment.TopCenter).padding(horizontal=15.dp)
                .offset(y=hudTop+(if(spectrum)29.dp else 7.dp)).fillMaxWidth().height(150.dp)){
                @Suppress("UNUSED_VARIABLE") val frame=tick
                drawScoreHudFx(run.boardImpacts.latest(),run.clock,run.rate,particleDensity,palette.accent,reduceImpacts)
            }
        }
        if(match==null&&(mode=="playing"||mode=="ready"))RhythmBoardControl(true,spectrum,Modifier.offset(x=8.dp,y=controlsY)){pause()}
        RhythmBoardControl(false,spectrum,Modifier.offset(x=fieldWidth-52.dp,y=controlsY)){leave()}
        if(refresh>=0&&mode!="failed") Column(Modifier.align(Alignment.TopCenter).padding(horizontal=15.dp)
            .padding(top=hudTop),horizontalAlignment=Alignment.CenterHorizontally){
            if(spectrum) Spacer(Modifier.height(26.dp))
            else LinearProgressIndicator(progress={run.progress.toFloat()},color=palette.accent,modifier=Modifier.fillMaxWidth(.65f))
            RhythmGameplayScore(run.score,rollingScore,reduceImpacts)
            Text(if(run.combo>1) "${run.combo} COMBO" else "BEST ${max(shownBest,run.score)}",color=Gold)
            matchHud?.invoke(palette.accent)
            if(run.shield>0) Text("SHIELD",color=Color.White)
            RhythmGameplayJudgment(run.feedback,run.clock-run.feedbackTime,run.judgmentCue,run.clock,
                floatingPoints,showTimingLabels,palette.accent,reduceImpacts)
        }
        // Match the native overlay order: the live rail goes above score and stage
        // chrome, while pause draws only settled medals behind the paused sheet.
        if(spectrum && mode!="failed")key(run){
            val live=mode!="paused" && error==null
            RhythmGoldenRail(run.progress,live,Modifier.align(Alignment.TopCenter).padding(horizontal=15.dp)
                .padding(top=hudTop).zIndex(if(live)1f else 0f))
        }
        when {
            mode=="ready" -> RhythmReadyTile(song.track.title,chartKey.isNotEmpty()){begin()}
            match==null && mode=="paused" && resumeRemaining>0.0 && error==null -> Box(
                Modifier.fillMaxSize().background(Color.Black.copy(alpha=.62f)),contentAlignment=Alignment.Center
            ){
                val seconds=max(1,ceil(resumeRemaining).toInt())
                Column(horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(14.dp),
                    modifier=Modifier.semantics{contentDescription="Resuming in $seconds seconds"}){
                    Box(Modifier.size(126.dp),contentAlignment=Alignment.Center){
                        CircularProgressIndicator(progress={(resumeRemaining/SoloRoundTime.RESUME_SECONDS).toFloat().coerceIn(0f,1f)},
                            modifier=Modifier.fillMaxSize(),color=palette.accent,trackColor=Color.White.copy(alpha=.17f),strokeWidth=6.dp)
                        Text(seconds.toString(),color=Color.White,fontSize=64.sp,fontWeight=FontWeight.Black)
                    }
                    Text(tr("GET READY"),color=palette.accent,fontWeight=FontWeight.Black,letterSpacing=2.sp)
                }
            }
            mode=="failed" || mode=="paused" || error!=null -> Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha=.62f)),contentAlignment=Alignment.Center){
                Card(Modifier.fillMaxWidth().padding(24.dp),shape=panel,colors=CardDefaults.cardColors(containerColor=Color(0xFF241A30))) {
                    Column(Modifier.fillMaxWidth().padding(24.dp),horizontalAlignment=Alignment.CenterHorizontally){
                        Text(error?:if(mode=="failed") "MISS" else "Paused",color=Gold,fontSize=28.sp,fontWeight=FontWeight.Black)
                        Text(song.track.title,color=Color.White,maxLines=1)
                        Text("Score ${run.score}  ·  Best ${max(shownBest,run.score)}",color=Color.White)
                        if(error==null) Button(onClick={if(mode=="failed") revive() else askResume()}){Text(if(mode=="failed") "Continue" else "Resume")}
                        TextButton(onClick={error=null;restart()}){Text("Retry",color=Gold)}
                        TextButton(onClick={leave()}){Text("Exit",color=Color.White)}
                    }
                }
            }
            match==null && mode=="playing" && stageRemaining>0.0 -> Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha=.42f)),contentAlignment=Alignment.Center){
                val label=if(run.lap==1)tr("CROWN STAGE")else tr("ENDLESS MODE ∞")
                Card(Modifier.fillMaxWidth(.83f).widthIn(max=400.dp),shape=panel,
                    colors=CardDefaults.cardColors(containerColor=Color(0xFF241A30))){
                    Column(Modifier.fillMaxWidth().padding(20.dp),verticalArrangement=Arrangement.spacedBy(10.dp)){
                        Text(tr(if(run.lap==1)"TRACK CLEARED." else "ALL CROWNS COLLECTED."),color=Color.White,fontSize=26.sp,fontWeight=FontWeight.Black)
                        if(spectrum)RhythmMedalPanel(3,if(run.lap==1)0 else 3,"MEDALS / THIS RUN",30.dp)
                        else if(run.lap==1)RhythmMedalGlyph(crown=true,earned=true,side=40.dp)
                        Text(label,color=palette.accent,fontWeight=FontWeight.Black)
                        Text(tr("NEXT ROUND")+" · "+max(1,ceil(stageRemaining).toInt()),color=Color.White)
                        LinearProgressIndicator(progress={(1-stageRemaining/SoloRoundTime.STAGE_SECONDS).toFloat().coerceIn(0f,1f)},
                            modifier=Modifier.fillMaxWidth(),color=palette.accent)
                    }
                }
            }
            mode=="roundDone" -> Text("Waiting for results…",modifier=Modifier.align(Alignment.Center),color=Gold,fontSize=28.sp)
            match!=null && run.failed && lastMatchState=="continue" -> Button(onClick={revive()},modifier=Modifier.align(Alignment.Center)){Text("Continue · −50")}
            match!=null && host()<startAt -> Text(max(1,ceil(startAt-host()).toInt()).toString(),modifier=Modifier.align(Alignment.Center),color=Gold,fontSize=72.sp,fontWeight=FontWeight.Black)
            countdown>0 -> Text(countdown.toString(),modifier=Modifier.align(Alignment.Center),color=Gold,fontSize=72.sp,fontWeight=FontWeight.Black)
        }
    }
}
