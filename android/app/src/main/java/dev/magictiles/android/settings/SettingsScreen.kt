package dev.magictiles.android.settings
import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.layout.*
import androidx.compose.ui.platform.*
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.*
import androidx.compose.ui.unit.*
import dev.magictiles.android.model.*
import kotlinx.coroutines.*
import org.json.JSONObject
import kotlin.math.*

internal class Skin(a:Appearance){
    val apple=a!=Appearance.Spectrum; val glass=a==Appearance.IOS26
    private fun c(s:Long,i:Long,g:Long)=Color(if(glass)g else if(apple)i else s)
    val base=c(0xff111310,0xff000000,0xff09090d);val panel=c(0xff242721,0xff1c1c1e,0xff302e34)
    val ink=c(0xfff5f4ed,0xfffafafa,0xfffafafa);val muted=c(0xffb3b6ae,0xffafafb6,0xffd2ced6)
    val accent=c(0xffdcf8a5,0xffff526f,0xffff8098);val radius=(if(glass)27 else if(apple)16 else 0).dp
}
@Composable internal fun skin()=Skin(LocalAppearance.current)
@Composable internal fun Title(s:String,size:Int=20){val k=skin();Text(tr(s),color=k.ink,fontSize=size.sp,fontWeight=FontWeight.Bold)}
@Composable internal fun Hint(s:String){Text(tr(s),color=skin().muted,fontSize=13.sp,lineHeight=18.sp)}
@Composable internal fun Choice(text:String,detail:String="",onClick:()->Unit){val k=skin();Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(k.radius)).background(k.panel).clickable(onClick=onClick).heightIn(min=50.dp).padding(horizontal=14.dp,vertical=7.dp),verticalAlignment=Alignment.CenterVertically){Column(Modifier.weight(1f)){Text(tr(text),color=k.ink,fontSize=16.sp);if(detail.isNotEmpty())Hint(detail)};Text("›",color=k.muted,fontSize=24.sp)}}
@Composable internal fun prefBool(p:SharedPreferences,key:String,init:Boolean):MutableState<Boolean>{
    val v=remember(key){mutableStateOf(p.getBoolean(key,init))}
    DisposableEffect(p,key){val l=SharedPreferences.OnSharedPreferenceChangeListener{_,s->if(s==key)v.value=p.getBoolean(key,init)};p.registerOnSharedPreferenceChangeListener(l);onDispose{p.unregisterOnSharedPreferenceChangeListener(l)}}
    return v
}
@Composable internal fun Sw(title:String,value:Boolean,change:(Boolean)->Unit){val k=skin();Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(k.radius)).background(k.panel).clickable{change(!value)}.heightIn(min=54.dp).padding(horizontal=14.dp),verticalAlignment=Alignment.CenterVertically){Text(tr(title),color=k.ink,modifier=Modifier.weight(1f));Switch(value,onCheckedChange=change,colors=SwitchDefaults.colors(checkedTrackColor=if(k.apple) Color(0xff32c759) else k.accent,checkedThumbColor=if(k.apple)Color.White else Color.Black))}}
@Composable private fun Toggle(p:SharedPreferences,key:String,title:String,default:Boolean){val v by prefBool(p,key,default);Sw(title,v){p.edit().putBoolean(key,it).apply()}}
@Composable private fun Level(p:SharedPreferences,key:String,title:String,default:Float,range:ClosedFloatingPointRange<Float> =0f..1f){var n by remember(key){mutableFloatStateOf(p.getFloat(key,default).coerceIn(range))};Column{Title(title,15);Text(if(range.endInclusive==1f)"${(n*100).roundToInt()}%" else "%.1f".format(n),color=skin().muted);Slider(n,onValueChange={n=it;p.edit().putFloat(key,it).apply()},valueRange=range)}}
@Composable internal fun Segments(labels:List<String>,selected:Int,change:(Int)->Unit,animate:Boolean=true){
    val k=skin()
    BoxWithConstraints(Modifier.fillMaxWidth().clip(RoundedCornerShape(if(k.glass)28.dp else if(k.apple)12.dp else 0.dp)).background(k.panel).padding(3.dp)){
        val slot=maxWidth/labels.size
        val x by animateDpAsState(slot*selected,if(animate)tween(310,easing=FastOutSlowInEasing)else snap(),label="stable selection marker")
        Box(Modifier.offset(x=x).width(slot).height(44.dp).clip(RoundedCornerShape(if(k.glass)24.dp else if(k.apple)9.dp else 0.dp)).background(if(k.apple)Color(0xff56565b)else Color.White))
        Row{labels.forEachIndexed{i,s->Box(Modifier.weight(1f).height(44.dp).selectable(selected==i,role=Role.RadioButton){change(i)},contentAlignment=Alignment.Center){Text(tr(s),fontSize=13.sp,fontWeight=FontWeight.SemiBold,maxLines=1,color=if(!k.apple && selected==i)Color.Black else k.ink)}}}
    }
}
@Composable fun SettingsScreen(onAppearance:(Appearance)->Unit,onSources:()->Unit,onRecapVisibility:(Boolean)->Unit={},onGuide:()->Unit={},onLanguage:(String)->Unit={},contentBottomPadding:Dp=0.dp,onRecapTravel:(Float)->Unit={}){
    val ctx=LocalContext.current
    val p=remember(ctx){ctx.getSharedPreferences("magic.settings",Context.MODE_PRIVATE)}
    val a=remember(ctx){AccountClient.get(ctx)};val profile by a.profile.collectAsState()
    LaunchedEffect(a){runCatching{a.initialize()}}
    val reduced=Settings.Global.getFloat(ctx.contentResolver,Settings.Global.ANIMATOR_DURATION_SCALE,1f)==0f
    val editorial=ctx.getSharedPreferences("interface",Context.MODE_PRIVATE).getString("style","Spectrum")!="Legacy"
    SettingsContent(profile,p,reduced,onAppearance,onSources,onRecapVisibility,onGuide,onLanguage,contentBottomPadding,
        onRecapTravel=onRecapTravel,profileEditorial=editorial)
}

/** The actual Settings UI; profile lookup is kept outside so device checks can use a fictional profile. */
@Composable internal fun SettingsContent(profile:JSONObject?,p:SharedPreferences,reduced:Boolean,onAppearance:(Appearance)->Unit,
    onSources:()->Unit,onRecapVisibility:(Boolean)->Unit={},onGuide:()->Unit={},onLanguage:(String)->Unit={},
    contentBottomPadding:Dp=0.dp,weeklyReader:WeeklyReportReader?=null,onRecapTravel:(Float)->Unit={},
    profileEditorial:Boolean=true,profileFixture:(@Composable (ProfilePortalBinding,()->Unit)->Unit)?=null,
    profileAccount:AccountClient?=null){
    val k=skin();val ap=LocalAppearance.current
    var page by rememberSaveable{mutableStateOf("Settings")}
    var profileRequested by rememberSaveable{mutableStateOf(false)}
    var profileMounted by remember{mutableStateOf(profileRequested)}
    var restoredProfile by remember{mutableStateOf(profileRequested)}
    var profileSource by remember{mutableStateOf<ProfileAnchor?>(null)}
    val visibility by rememberUpdatedState(onRecapVisibility)
    val travel by rememberUpdatedState(onRecapTravel)
    DisposableEffect(Unit){onDispose{visibility(false);travel(0f)}}
    BackHandler(enabled=page!="Settings"){page="Settings"}
    var rootOffset by remember{mutableStateOf(Offset.Zero)}
    var face by remember{mutableStateOf<Offset?>(null)}
    var faceSize by remember{mutableFloatStateOf(0f)}
    val anim by prefBool(p,"weeklyMotion",true)
    val compare by prefBool(p,"weeklyCompare",true)
    val hours by prefBool(p,"weeklyHours",false)
    val rootScroll=rememberScrollState()
    Box(Modifier.fillMaxSize().background(k.base).onGloballyPositioned{rootOffset=it.positionInRoot()}){
      WeeklyRecapSurface(profile,p,reduced,page=="Settings"&&!profileMounted,weeklyReader,onTravel={active,u->visibility(profileMounted||active);travel(u)}){doorway->
        key(page){
            val sc=if(page=="Settings")rootScroll else rememberScrollState()
            Column(Modifier.fillMaxSize().then(if(profileMounted)Modifier.clearAndSetSemantics{} else Modifier)
                .verticalScroll(sc,enabled=!doorway.front&&!profileMounted)
                .padding(start=16.dp,end=16.dp,top=16.dp,bottom=16.dp+contentBottomPadding),verticalArrangement=Arrangement.spacedBy(10.dp)){
                Column{
                    WeeklySettingsTitle(page,k){page="Settings"}
                    Spacer(Modifier.height(8.dp))
                }
                if(page=="Settings"){
                    Column {
                        WeeklyProfileBanner(profile,k,doorway.compact,doorway.motion&&!profileMounted,
                            avatarHidden=doorway.hideLaunchedAvatar||(!reduced&&profileMounted&&profile!=null&&profileSource!=null),
                            modifier=doorway.bannerBounds,onClick={
                                if(!profileMounted&&!doorway.front){
                                    profileSource=face?.takeIf{faceSize>0f}?.let{ProfileAnchor(it.x,it.y,faceSize)}
                                    restoredProfile=false;profileMounted=true;profileRequested=true
                                }
                            }){xy,sz->doorway.onAvatarBounds(xy,sz);face=xy;faceSize=sz}
                        Spacer(Modifier.height(44.dp))
                    }
                    WeeklyAppearanceLink{page="Appearance"}
                    WeeklyAppearanceChoices(ap.ordinal,doorway.compact,doorway.motion){onAppearance(Appearance.entries[it])}
                    Column{
                        WeeklyPreferenceGroup(compare,hours,anim,reduced,doorway.compact,k){key,v->p.edit().putBoolean(key,v).apply()}
                        BackupActions(k,doorway.compact)
                    }
                    for((group,options) in listOf("Personalize" to listOf("Lyrics"),"Playback" to listOf("Smart Crossfade","Offline sleep timer","Audio & haptics"),"System" to (listOf("Startup","Lock Screen")+(if(!k.apple)listOf("Performance")else emptyList())+listOf("CLOUD","Telegram","Language","Help")))){
                        Title(group,17);options.forEach{s->Choice(s){if(s=="CLOUD"||s=="Telegram")onSources()else page=s}}
                    }
                } else SettingsDetail(page,p,k,onGuide,onLanguage)
                Spacer(Modifier.height(28.dp))
            }
        }
      }
        if(profileMounted){
            val close={profileRequested=false}
            SettingsProfilePortal(profile,profileRequested,profileSource,rootOffset,reduced,profileEditorial,restoredProfile,
                onClose=close,onClosed={profileMounted=false;profileSource=null;restoredProfile=false}){binding->
                if(profileFixture!=null)profileFixture(binding,close)
                else EmbeddedAccountPage(binding,close,p,reduced,weeklyReader,profileAccount)
            }
        }
    }
}

@Composable internal fun TextButtonCompat(text:String,onClick:()->Unit){TextButton(onClick=onClick){Text(text,color=skin().accent)}}
@Composable private fun SettingsDetail(s:String,p:SharedPreferences,k:Skin,onGuide:()->Unit,onLanguage:(String)->Unit){
    when(s){
        "Appearance"->{if(k.apple)Toggle(p,"miniProgress","Show progress in mini player",false)else{Toggle(p,"vinylStyle","Offline vinyl style",true);Toggle(p,"vinylMotion","Offline vinyl animations",true)}
            Level(p,"waveDarkness","Wave darkness",0f);if(!k.apple)StringChoices(p,"spectrumTheme","Theme",listOf("Classic","Neon","Glass","Minimal","Adaptive","Profile Adaptive"),"Classic")}
        "Startup"->Toggle(p,"startupMusic","Open music player at launch",false)
        "Lock Screen"->{Toggle(p,"lockFavorite","Favorite button",true);Hint(if(androidx.compose.ui.platform.LocalConfiguration.current.locales[0].language=="ru")"Оформление медиакарточки и размер обложки на экране блокировки выбирает Android." else "Android controls the lock-screen media card and artwork size.")}
        "Audio & haptics"->{Level(p,"volume","Volume",1f);Level(p,"vibration","Vibration",1f)}
        "Lyrics"->Toggle(p,"wordMode","Sync to word timestamps",false)
        "Performance"->Toggle(p,"vinylMotion","Offline vinyl animations",true)
        "Offline sleep timer"->{var millis by remember{mutableLongStateOf(p.getLong("sleepUntil",0))}
            listOf(0,5,15,30,60).forEach{n->val current=if(millis<=System.currentTimeMillis())0 else ceil((millis-System.currentTimeMillis())/60000.0).toInt()
                Choice(if(n==0)tr("Off")else "$n "+tr("min"),if(n==current)"✓"else ""){millis=if(n==0)0 else System.currentTimeMillis()+n*60000L;p.edit().putLong("sleepUntil",millis).apply()}}}
        "Smart Crossfade"->{Toggle(p,"crossfade","Smart Crossfade",false);Level(p,"crossfadeSeconds","Duration",5f,.1f..12f);StringChoices(p,"crossfadeCurve","Curve",listOf("linear","equalPower","sCurve"),"equalPower");StringChoices(p,"crossfadePoint","Fade point",listOf("start","middle","end","beats"),"end");Toggle(p,"beatSync","Beat sync",false);Level(p,"silenceDB","Silence threshold",-55f,-80f..0f)}
        "Language"->{listOf("" to "System", "en" to "English", "ru" to "Русский").forEach{(tag,title)->Choice(title){onLanguage(tag)}}}
        else->{Choice("Getting started",onClick=onGuide);Hint("Hold Play to switch modes");Hint("Swipe up or down on the timeline to change its style")}
    }
}
@Composable private fun StringChoices(p:SharedPreferences,key:String,title:String,opts:List<String>,default:String){var current by remember(key){mutableStateOf(p.getString(key,default)?:default)};Title(title,16);opts.forEach{n->Choice(n,if(n==current)"✓"else ""){current=n;p.edit().putString(key,n).apply()}}}
@Composable private fun BackupActions(k:Skin,compact:Boolean){
    val ctx=LocalContext.current;val scope=rememberCoroutineScope();val store=remember{HistoryStore.get(ctx)}
    var pending by remember{mutableStateOf<Uri?>(null)};var confirm by remember{mutableStateOf(false)};var message by remember{mutableStateOf("")};var busy by remember{mutableStateOf(false)}
    val save=rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/zip")){uri->if(uri!=null)scope.launch{busy=true;message="Weekly preparing backup";message=runCatching{withContext(Dispatchers.IO){checkNotNull(ctx.contentResolver.openOutputStream(uri,"wt")).use{store.export(it)}};"Weekly backup saved"}.getOrElse{"Weekly backup failed"};busy=false}}
    val load=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()){pending=it}
    fun restore(replace:Boolean){val uri=pending?:return;pending=null;confirm=false;scope.launch{busy=true;message="Weekly checking backup";message=runCatching{withContext(Dispatchers.IO){checkNotNull(ctx.contentResolver.openInputStream(uri)).use{store.restore(it,replace)}};if(replace)"Weekly history replaced" else "Weekly history merged"}.getOrElse{"Weekly import failed"};busy=false}}
    WeeklySectionLabel("Weekly history backup",k,compact)
    Column(Modifier.fillMaxWidth().then(if(k.apple)Modifier.weeklyShellSurface(k,k.radius,k.panel)else Modifier),
        verticalArrangement=Arrangement.spacedBy(if(k.apple)0.dp else if(compact)5.dp else 10.dp)){
        WeeklyBackupRow("Weekly export ZIP",WeeklyGlyph.Upload,k,compact,!busy){save.launch("SpectrumStatistics-Backup.zip")}
        WeeklyGroupDivider(k)
        WeeklyBackupRow("Weekly import ZIP",WeeklyGlyph.Download,k,compact,!busy){load.launch(arrayOf("application/zip","application/x-zip-compressed"))}
    }
    Column(Modifier.padding(top=12.dp).padding(horizontal=if(k.apple)14.dp else 0.dp)){
        if(busy)LinearProgressIndicator(Modifier.fillMaxWidth())
        Hint(message.ifBlank{"Weekly history explanation"})
    }
    if(pending!=null)AlertDialog(onDismissRequest={pending=null;confirm=false},title={Text(tr(if(confirm)"Weekly replace question"else "Weekly import method"))},text={Text(tr(if(confirm)"Weekly replace warning"else "Weekly merge explanation"))},confirmButton={TextButton(onClick={if(confirm)restore(true)else restore(false)}){Text(tr(if(confirm)"Cloud replace"else "Cloud merge"))}},dismissButton={Row{if(!confirm)TextButton(onClick={confirm=true}){Text(tr("Cloud replace"))};TextButton(onClick={pending=null;confirm=false}){Text(tr("Cancel"))}}})
}

