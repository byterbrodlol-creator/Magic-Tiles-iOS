package dev.magictiles.android

import android.content.Context
import androidx.activity.compose.BackHandler
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import dev.magictiles.android.game.*
import dev.magictiles.android.settings.AccountClient
import dev.magictiles.android.settings.WeeklyProfileAvatar
import dev.magictiles.android.settings.tr
import kotlinx.coroutines.delay

internal val introSteps=listOf("language","welcome","account","profile","engine","appearance","ready")

@Composable internal fun Introduction(language:String,onLanguage:(String)->Unit,openAccount:()->Unit,finish:(Boolean)->Unit) {
    val context=LocalContext.current
    val prefs=remember(context){context.getSharedPreferences("interface",Context.MODE_PRIVATE)}
    val profile by remember(context){AccountClient.get(context)}.profile.collectAsState()
    IntroScene(language,onLanguage,openAccount,finish,profile,
        initialTips=!prefs.getBoolean("intro.v1",false) || prefs.getBoolean("tips",false),
        initialEngine=prefs.getString("engine","Adaptive").takeIf{it=="Phonon"} ?: "Adaptive",
        initialStyle=prefs.getString("style","Spectrum") ?: "Spectrum",
        initialTheme=prefs.getString("theme","Classic") ?: "Classic",
        saved=remember(context){GameLooks.all(context)},reduced=introReducedMotion(),
        save={key,value->prefs.edit().putString(key,value).apply()})
}

// Scene accepts local state: offline tests never instantiate accounts, write device preferences, or open a provider.
@Composable internal fun IntroScene(language:String,onLanguage:(String)->Unit,openAccount:()->Unit,
    finish:(Boolean)->Unit,profile:org.json.JSONObject?,initialTips:Boolean,initialEngine:String,initialStyle:String,
    initialTheme:String,saved:List<SavedGameLook>,reduced:Boolean,save:(String,String)->Unit){
    var page by rememberSaveable { mutableIntStateOf(0) }
    var tips by rememberSaveable { mutableStateOf(initialTips) }
    var engine by rememberSaveable { mutableStateOf(initialEngine) }
    var style by rememberSaveable { mutableStateOf(initialStyle) }
    var theme by rememberSaveable { mutableStateOf(initialTheme) }
    val accent=remember(theme,saved){RhythmSpectrum.accent(GameLooks.resolve(theme,saved).accent)}
    var confirming by rememberSaveable { mutableStateOf(false) }
    val journey=IntroJourney(page,confirming)
    fun move(to:IntroJourney){page=to.page;confirming=to.confirming}
    val confirmation by animateFloatAsState(if(confirming) 1f else 0f,if(!confirming || reduced)snap() else tween(540,easing=EaseInOut),label="Language confirmation")
    LaunchedEffect(confirming,reduced){
        if(confirming){if(!reduced)delay(540);move(journey.afterConfirmation())}
    }
    fun next(){
        if(journey.canFinish)finish(tips) else move(journey.next(reduced))
    }
    BackHandler(enabled=page>0 || confirming){move(journey.back())}
    val skipLabel=if(androidx.compose.ui.platform.LocalConfiguration.current.locales[0].language=="en") "Skip introduction" else tr("onboard.skip")
    val pageOffset=with(LocalDensity.current){16.dp.roundToPx()}
    Column(Modifier.fillMaxSize().background(RhythmSpectrum.Base),horizontalAlignment=Alignment.CenterHorizontally){
        Column(Modifier.fillMaxWidth().padding(start=16.dp,end=16.dp,bottom=4.dp),verticalArrangement=Arrangement.spacedBy(10.dp)){
            Row(Modifier.fillMaxWidth().heightIn(min=44.dp),verticalAlignment=Alignment.CenterVertically){
                IntroText("MAGIC TILES / SPECTRUM",11,FontWeight.Bold,modifier=Modifier.weight(1f),tracking=1.sp)
                Box(Modifier.heightIn(min=44.dp).testTag("intro.skip").rhythmTap(!confirming,label=skipLabel){finish(false)},contentAlignment=Alignment.Center){
                    IntroText(tr("onboard.skip"),12,FontWeight.Bold,if(confirming) Color.Gray else accent)
                }
            }
            Row(Modifier.fillMaxWidth().clearAndSetSemantics{},horizontalArrangement=Arrangement.spacedBy(4.dp)){
                introSteps.indices.forEach { Box(Modifier.weight(1f).height(4.dp).background(if(it<=page) accent else RhythmSpectrum.Surface,RhythmSlant(.15f,.15f))) }
            }
        }
        AnimatedContent(page,modifier=Modifier.weight(1f).widthIn(max=560.dp).fillMaxWidth(),label="First experience page",
            transitionSpec={
                if(reduced)EnterTransition.None.togetherWith(ExitTransition.None)
                else (fadeIn(tween(380,easing=RhythmSpectrum.Motion))+slideInHorizontally(tween(380,easing=RhythmSpectrum.Motion)){pageOffset})
                    .togetherWith(fadeOut(tween(380,easing=RhythmSpectrum.Motion))+slideOutHorizontally(tween(380,easing=RhythmSpectrum.Motion)){pageOffset})
                    .using(null)
            }){index->
            val key="onboard."+introSteps[index]
            Column(Modifier.fillMaxSize().testTag("intro.page."+introSteps[index]).verticalScroll(rememberScrollState()).padding(16.dp),
                verticalArrangement=Arrangement.spacedBy(12.dp)){
                IntroText(tr(key).uppercase(),32,FontWeight.Black,italic=true,modifier=Modifier.semantics{heading()})
                IntroText(tr(key+".detail"),15,color=IntroQuiet)
                when(index){
                    0->{IntroGlobe(accent,confirmation,reduced);IntroLanguages(language,accent,!confirming,reduced,onLanguage)}
                    1->{
                        IntroEmblem(IntroGlyph.Music,accent)
                        listOf("account" to IntroGlyph.Person,"engine" to IntroGlyph.Wave,"appearance" to IntroGlyph.Palette).forEach{(key,icon)->
                            Row(Modifier.fillMaxWidth().background(RhythmSpectrum.Surface).heightIn(min=52.dp).padding(12.dp),
                                verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)){
                                Box(Modifier.width(32.dp),contentAlignment=Alignment.Center){IntroIcon(icon,accent,20.dp)}
                                IntroText(tr("onboard."+key),17,FontWeight.SemiBold)
                            }
                        }
                    }
                    2->{
                        IntroEmblem(IntroGlyph.Person,accent)
                        if(profile!=null)IntroText(tr("onboard.account.signed"),17,FontWeight.SemiBold,accent)
                        IntroAction("account.open",accent,action=openAccount)
                        if(profile==null) IntroAction("account.guest",accent,primary=false){move(journey.guestProfile())}
                    }
                    3->{val person=profile
                        if(person!=null){
                            Row(Modifier.fillMaxWidth().background(RhythmSpectrum.Surface).padding(16.dp),verticalAlignment=Alignment.CenterVertically){
                                Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(6.dp)){
                                    IntroText(person.optString("nickname"),22,FontWeight.Bold)
                                    IntroText("@"+person.optString("username"),12,color=IntroQuiet)
                                }
                                WeeklyProfileAvatar(person,84.dp,0.dp)
                            }
                            IntroAction("profile.open",accent,action=openAccount)
                        }else{
                            IntroEmblem(IntroGlyph.Person,accent)
                            IntroText(tr("onboard.profile.guest"),15,color=IntroQuiet)
                            IntroAction("account.open",accent,primary=false,action=openAccount)
                        }
                    }
                    4->Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(12.dp)){
                        listOf("Adaptive" to R.drawable.onboard_adaptive_engine,"Phonon" to R.drawable.phonon_icon).forEach{(name,art)->
                            val active=engine==name
                            Column(Modifier.weight(1f).testTag("intro.engine."+name).semantics{selected=active}.rhythmTap{
                                engine=name;save("engine",name)
                            }.background(RhythmSpectrum.Surface).then(if(active)Modifier.border(1.dp,accent) else Modifier).padding(12.dp),
                                verticalArrangement=Arrangement.spacedBy(8.dp)){
                                Image(painterResource(art),null,Modifier.fillMaxWidth().aspectRatio(1f))
                                Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
                                    IntroText(name,17,FontWeight.SemiBold,italic=true,modifier=Modifier.weight(1f))
                                    if(active)IntroIcon(IntroGlyph.Check,Color.White,17.dp)
                                }
                                IntroText(tr("onboard.engine."+name.lowercase()),12,color=IntroQuiet)
                            }
                        }
                    }
                    5->{
                        IntroText(tr("onboard.style"),12,FontWeight.Bold)
                        RhythmSegments(listOf("Spectrum","Legacy"),if(style=="Legacy")1 else 0,accent,Modifier.testTag("intro.styles"),52.dp){idx->
                            style=if(idx==1)"Legacy" else "Spectrum";save("style",style)
                        }
                        IntroText(tr("onboard.theme"),12,FontWeight.Bold)
                        val names=GameLooks.modes+saved.map{"Custom:"+it.id}
                        Column(verticalArrangement=Arrangement.spacedBy(8.dp)){
                            names.chunked(3).forEach{row->
                                Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(8.dp)){
                                    row.forEach{name->
                                        val p=remember(name,saved){GameLooks.resolve(name,saved)}
                                        val active=theme==name
                                        Column(Modifier.weight(1f).testTag("intro.theme."+name).semantics{selected=active}
                                            .rhythmTap{theme=name;save("theme",name)}
                                            .heightIn(min=88.dp).background(RhythmSpectrum.Surface)
                                            .then(if(active)Modifier.border(1.dp,accent) else Modifier).padding(8.dp),verticalArrangement=Arrangement.spacedBy(8.dp)){
                                            Row(Modifier.fillMaxWidth().height(60.dp).background(p.screen).padding(8.dp),
                                                verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(4.dp)){
                                                repeat(3){bar->Box(Modifier.weight(1f).height(if(bar==1)30.dp else 44.dp)
                                                    .background(p.tile.firstOrNull() ?: p.accent,RoundedCornerShape(2.dp)))}
                                            }
                                            IntroText(saved.firstOrNull{"Custom:"+it.id==name}?.name ?: tr(name),12,FontWeight.Bold,maxLines=2)
                                        }
                                    }
                                    repeat(3-row.size){Spacer(Modifier.weight(1f))}
                                }
                            }
                        }
                        IntroText(tr("onboard.appearance.preview"),12,FontWeight.Bold)
                        Row(Modifier.fillMaxWidth().testTag("intro.preview").background(RhythmSpectrum.Plate).padding(12.dp),
                            horizontalArrangement=Arrangement.spacedBy(6.dp)){
                            listOf("BPM","BEST","TILES").forEach{label->
                                Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(2.dp)){
                                    IntroText(tr(label),11,FontWeight.Bold,Color.Black)
                                    IntroText("—",20,FontWeight.Bold,Color.Black,italic=true)
                                }
                            }
                        }
                        Box(Modifier.fillMaxWidth().heightIn(min=52.dp).clearAndSetSemantics{}.background(accent,
                            if(style=="Legacy")RoundedCornerShape(9.dp) else RhythmSlant(0f,.20f)).padding(horizontal=12.dp),
                            contentAlignment=Alignment.CenterStart){IntroText(tr("PLAY"),17,FontWeight.SemiBold,RhythmSpectrum.ink(accent),italic=true)}
                    }
                    6->{IntroEmblem(IntroGlyph.Check,accent);IntroTips(tips,accent,reduced){tips=!tips}}
                }
            }
        }
        Row(Modifier.fillMaxWidth().background(RhythmSpectrum.Base).padding(16.dp),horizontalArrangement=Arrangement.spacedBy(8.dp)){
            if(page>0){
                val back=tr("onboard.back")
                Box(Modifier.size(52.dp).testTag("intro.back").rhythmTap(label=back){move(journey.back())}.background(RhythmSpectrum.Surface),
                    contentAlignment=Alignment.Center){IntroIcon(IntroGlyph.Left,Color.White,20.dp)}
            }
            IntroAction(if(page==6)"finish" else "next",accent,Modifier.weight(1f).testTag("intro.next"),enabled=!confirming){next()}
        }
    }
}

private val IntroQuiet=Color.White.copy(alpha=.62f)
@Composable internal fun IntroText(value:String,size:Int,weight:FontWeight=FontWeight.Normal,color:Color=Color.White,
    italic:Boolean=false,modifier:Modifier=Modifier,maxLines:Int=Int.MAX_VALUE,tracking:TextUnit=0.sp){
    Text(value,modifier,color=color,fontSize=size.sp,lineHeight=(size*1.23f).sp,letterSpacing=tracking,
        fontWeight=weight,fontStyle=if(italic)FontStyle.Italic else FontStyle.Normal,maxLines=maxLines,
        style=TextStyle(platformStyle=PlatformTextStyle(includeFontPadding=false)))
}

@Composable private fun IntroAction(key:String,accent:Color,modifier:Modifier=Modifier,enabled:Boolean=true,primary:Boolean=true,action:()->Unit){
    val ink=if(primary)RhythmSpectrum.ink(accent) else Color.White
    Row(modifier.fillMaxWidth().heightIn(min=52.dp).rhythmTap(enabled,onClick=action).graphicsLayer{alpha=if(enabled)1f else .50f}
        .background(if(primary) accent else RhythmSpectrum.Surface,RhythmSlant(0f,.20f)).padding(horizontal=14.dp),
        verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)){
        IntroText(tr("onboard."+key).uppercase(),15,FontWeight.Black,ink,italic=true,modifier=Modifier.weight(1f))
        IntroIcon(IntroGlyph.Right,ink,18.dp)
    }
}
