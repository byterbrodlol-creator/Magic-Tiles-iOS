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
@Composable private fun ProfileBanner(profile:JSONObject?,onClick:()->Unit,modifier:Modifier=Modifier,avatarHidden:Boolean=false,avatarBounds:(Offset,Float)->Unit){
    val k=skin();val shape=RoundedCornerShape(if(k.glass)32.dp else k.radius)
    Box(modifier.fillMaxWidth().height(168.dp).clip(shape).background(Brush.linearGradient(listOf(Color(0xff393939),Color(0xff101010),Color.Black))).border(1.dp,Color.White.copy(alpha=.2f),shape).clickable(onClick=onClick)){
        if(!k.apple||k.glass)Canvas(Modifier.matchParentSize()){val rnd=java.util.Random(305);repeat(36){drawCircle(Color.White.copy(alpha=(.15f+.55f*rnd.nextFloat())),.5.dp.toPx()+rnd.nextFloat(),Offset(rnd.nextFloat()*size.width,rnd.nextFloat()*size.height))};repeat(10){i->val path=Path().apply{moveTo(size.width*.12f,size.height*(1.1f+i*.006f));cubicTo(size.width*.35f,size.height*.52f,size.width*.72f,size.height*.87f,size.width,size.height*(.16f+i*.025f))};drawPath(path,Color.LightGray.copy(alpha=.1f),style=androidx.compose.ui.graphics.drawscope.Stroke(.7.dp.toPx()))}}
        Row(Modifier.matchParentSize().padding(16.dp),verticalAlignment=Alignment.CenterVertically){
            if(k.apple&&!k.glass){Box(Modifier.onGloballyPositioned{avatarBounds(it.positionInRoot(),it.size.width.toFloat())}
                .graphicsLayer{alpha=if(avatarHidden)0f else 1f}.testTag("weekly.reveal.avatar.banner")){Avatar(profile,82)};Spacer(Modifier.width(14.dp))}
            Column(Modifier.weight(1f)){if(!k.apple)Hint("Player profile");Text(profile?.optString("nickname")?:tr("Profile"),color=Color.White,fontWeight=FontWeight.Bold,fontSize=29.sp,maxLines=1);profile?.let{Hint("@"+it.optString("username"))};Spacer(Modifier.height(10.dp));Text(tr("My profile")+" ↗",color=if(k.apple&&!k.glass)k.accent else Color.White,fontWeight=FontWeight.SemiBold)}
            if(!k.apple||k.glass)Box(Modifier.onGloballyPositioned{avatarBounds(it.positionInRoot(),it.size.width.toFloat())}
                .graphicsLayer{alpha=if(avatarHidden)0f else 1f}.testTag("weekly.reveal.avatar.banner")){Avatar(profile,88)}
        }
    }
}
@Composable fun SettingsScreen(onAppearance:(Appearance)->Unit,onSources:()->Unit,onRecapVisibility:(Boolean)->Unit={},onGuide:()->Unit={},onLanguage:(String)->Unit={},contentBottomPadding:Dp=0.dp){
    val ctx=LocalContext.current
    val p=remember(ctx){ctx.getSharedPreferences("magic.settings",Context.MODE_PRIVATE)}
    val a=remember(ctx){AccountClient.get(ctx)};val profile by a.profile.collectAsState()
    LaunchedEffect(a){runCatching{a.initialize()}}
    val reduced=Settings.Global.getFloat(ctx.contentResolver,Settings.Global.ANIMATOR_DURATION_SCALE,1f)==0f
    SettingsContent(profile,p,reduced,onAppearance,onSources,onRecapVisibility,onGuide,onLanguage,contentBottomPadding)
}

/** The actual Settings UI; profile lookup is kept outside so device checks can use a fictional profile. */
@Composable internal fun SettingsContent(profile:JSONObject?,p:SharedPreferences,reduced:Boolean,onAppearance:(Appearance)->Unit,
    onSources:()->Unit,onRecapVisibility:(Boolean)->Unit={},onGuide:()->Unit={},onLanguage:(String)->Unit={},
    contentBottomPadding:Dp=0.dp,weeklyReader:WeeklyReportReader?=null){
    val k=skin();val ap=LocalAppearance.current
    var page by rememberSaveable{mutableStateOf("Settings")}
    var savedOpen by rememberSaveable{mutableStateOf(false)}
    val anim by prefBool(p,"weeklyMotion",true)
    val motion=anim&&!reduced
    val progress=remember{Animatable(if(savedOpen)1f else 0f)}
    var reveal by remember{mutableStateOf(WeeklyRevealState(savedOpen))}
    var appliedEpoch by remember{mutableLongStateOf(reveal.command.epoch)}
    val command=reveal.command
    val dragging=reveal.drag!=null
    fun currentFrame()=reveal.presentation(progress.value,appliedEpoch)
    fun update(next:WeeklyRevealState){reveal=next;savedOpen=next.command.open}
    fun closeRecap(){update(reveal.settle(false,currentFrame()))}
    LaunchedEffect(command,motion,dragging){
        if(!dragging){
            if(appliedEpoch!=command.epoch){
                command.start?.let{progress.snapTo(it)}
                appliedEpoch=command.epoch
            }
            progress.animateTo(if(command.open)1f else 0f,if(!motion)snap() else
                spring(dampingRatio=1f,stiffness=if(command.open&&k.glass)260f else if(command.open)330f else 590f,visibilityThreshold=.001f))
        }
    }
    val u=currentFrame()
    val open=command.open
    val revealOwnsBack=page=="Settings"&&reveal.ownsBack(u)
    val visibility by rememberUpdatedState(onRecapVisibility)
    SideEffect{visibility(page=="Profile"||open||u>0f)}
    DisposableEffect(Unit){onDispose{visibility(false)}}
    if(page=="Profile"){AccountPage{page="Settings"};return}
    val density=LocalDensity.current
    BackHandler(enabled=revealOwnsBack||page!="Settings"){
        if(revealOwnsBack)closeRecap() else page="Settings"
    }
    var rawEdge by remember{mutableStateOf<Dp?>(null)}
    var rootOffset by remember{mutableStateOf(Offset.Zero)}
    var face by remember{mutableStateOf<Offset?>(null)}
    var faceSize by remember{mutableFloatStateOf(0f)}
    BoxWithConstraints(Modifier.fillMaxSize().background(k.base).onGloballyPositioned{rootOffset=it.positionInRoot()}){
        val measured=rawEdge?:0.dp
        val edge=measured.coerceIn(0.dp,(maxHeight-70.dp).coerceAtLeast(0.dp))
        val end=(maxHeight-47.dp).coerceAtLeast(0.dp)
        val fade=(((u-.10f)/.9f).coerceIn(0f,1f)).let{it*it*(3f-2f*it)}
        val startAt=edge+(end-edge)*u
        val reportReady=u>=.999f && !dragging && open
        val front=page=="Settings"&&u>0f
        val span=(end-edge).value.coerceAtLeast(1f)
        val drag=Modifier.draggable(
            orientation=Orientation.Vertical,
            state=rememberDraggableState{px->update(reveal.move(with(density){px.toDp().value}))},
            onDragStarted={update(reveal.begin(currentFrame(),span))},
            onDragStopped={pxPerSecond->update(reveal.release(with(density){pxPerSecond.toDp().value}))},
        )
        val rootScroll=rememberScrollState()
        key(page){
            val sc=if(page=="Settings")rootScroll else rememberScrollState()
            Column(Modifier.fillMaxSize().graphicsLayer{alpha=1f-(fade*1.45f).coerceAtMost(1f)}.then(if(front)Modifier.clearAndSetSemantics{} else Modifier).verticalScroll(sc,enabled=!front).padding(start=16.dp,end=16.dp,top=10.dp,bottom=10.dp+contentBottomPadding),verticalArrangement=Arrangement.spacedBy(8.dp)){
                if(page!="Settings")TextButtonCompat("‹  "+tr("Back")){page="Settings"}
                if(!k.apple)Hint("MAGIC TILES / SPECTRUM")
                Title(page,if(page=="Settings")34 else 28)
                if(page=="Settings"){
                    ProfileBanner(profile,{page="Profile"},Modifier.onGloballyPositioned{c->rawEdge=with(density){(c.positionInRoot().y-rootOffset.y+c.size.height).toDp()}},avatarHidden=front&&face!=null){xy,sz->face=xy;faceSize=sz}
                    Spacer(Modifier.height(44.dp));TextButtonCompat(tr("Appearance")+"  ›"){page="Appearance"}
                    Segments(Appearance.entries.map{it.label},ap.ordinal,{onAppearance(Appearance.entries[it])},motion)
                    Spacer(Modifier.height(4.dp));Title("Weekly music statistics",18)
                    Toggle(p,"weeklyCompare","Weekly compare weeks",true);Toggle(p,"weeklyHours","Weekly time in hours",false)
                    if(reduced)Hint("Weekly system animations off")else Toggle(p,"weeklyMotion","Weekly animations",true)
                    BackupActions()
                    for((group,options) in listOf("Personalize" to listOf("Lyrics"),"Playback" to listOf("Smart Crossfade","Offline sleep timer","Audio & haptics"),"System" to (listOf("Startup","Lock Screen")+(if(!k.apple)listOf("Performance")else emptyList())+listOf("CLOUD","Telegram","Language","Help")))){
                        Title(group,17);options.forEach{s->Choice(s){if(s=="CLOUD"||s=="Telegram")onSources()else page=s}}
                    }
                } else SettingsDetail(page,p,k,onGuide,onLanguage)
                Spacer(Modifier.height(28.dp))
            }
        }
        if(front) {
            val shield=Modifier.matchParentSize().clickable(remember{MutableInteractionSource()},indication=null){}.clearAndSetSemantics{}
            if(reportReady)Box(shield)
            val top=edge*(1f-fade)
            val corner=k.radius*(1f-fade)
            val inset=16.dp*(1f-fade)
            Box(Modifier.matchParentSize().background(k.base.copy(alpha=fade)).clearAndSetSemantics{})
            Column(Modifier.fillMaxWidth().padding(horizontal=inset).offset(y=top)
                .height((startAt-top).coerceAtLeast(1.dp))
                .clip(RoundedCornerShape(corner)).background(k.base)
                .graphicsLayer{alpha=fade}
                .then(if(!reportReady)Modifier.clearAndSetSemantics{}else Modifier)){
                WeeklyPanel(profile,p,::closeRecap,systemMotionAllowed=!reduced,headerDrag=drag,reader=weeklyReader)
            }
            face?.let{original->
                val originalSize=(with(density){faceSize.toDp()}).value.coerceAtLeast(1f)
                val first=original-rootOffset
                val xCentre=with(density){first.x.toDp().value}+originalSize/2
                val yCentre=with(density){first.y.toDp().value}+originalSize/2
                val endX=31.5f
                val endY=30.5f
                val x=xCentre+(endX-xCentre)*fade-originalSize/2
                val y=yCentre+(endY-yCentre)*fade-originalSize/2
                val factor=(originalSize+(35f-originalSize)*fade)/originalSize
                Box(Modifier.offset(x=x.dp,y=y.dp).graphicsLayer{scaleX=factor;scaleY=factor}
                    .clearAndSetSemantics{testTag="weekly.reveal.avatar.moving"}){Avatar(profile,originalSize.roundToInt())}
            }
            if(!reportReady)Box(shield)
        }
        if(page=="Settings"&&(front||(rawEdge!=null&&measured in 0.dp..maxHeight))){
            val startWidth=if(k.apple)132.dp else 148.dp
            val w=startWidth+((if(k.apple)96.dp else 74.dp)-startWidth)*fade
            val shape=RoundedCornerShape(topStart=(18*fade).dp,topEnd=(18*fade).dp,
                bottomStart=if(k.apple)21.dp else (18*fade).dp,bottomEnd=if(k.apple)21.dp else (18*fade).dp)
            Box(Modifier.align(Alignment.TopCenter).offset(y=startAt).size(width=148.dp,height=48.dp)
                .testTag("weekly.reveal.handle")
                .semantics{contentDescription=if(open)"Close recap handle" else "Open recap"}
                .clickable{update(reveal.settle(!reveal.command.open,currentFrame()))}.then(drag),
                contentAlignment=Alignment.TopCenter){
                val height=(44-24*fade).dp
                Box(Modifier.offset(y=(12*fade).dp).size(w,height).clip(shape).background(Color.White)){
                    Text("≋  "+tr("Recap")+"  ⌄",Modifier.align(Alignment.TopCenter).offset(y=(7-5*fade).dp)
                        .graphicsLayer{alpha=(1f-fade/.75f).coerceAtLeast(0f)},color=Color.Black,fontWeight=FontWeight.Bold,fontSize=14.sp,maxLines=1)
                    Box(Modifier.align(Alignment.TopCenter).offset(y=(31-22.5f*fade).dp)
                        .width((34+10*fade).dp).height(3.dp).background(Color.DarkGray,CircleShape))
                }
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
@Composable private fun BackupActions(){
    val ctx=LocalContext.current;val scope=rememberCoroutineScope();val store=remember{HistoryStore.get(ctx)}
    var pending by remember{mutableStateOf<Uri?>(null)};var confirm by remember{mutableStateOf(false)};var message by remember{mutableStateOf("")};var busy by remember{mutableStateOf(false)}
    val save=rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/zip")){uri->if(uri!=null)scope.launch{busy=true;message="Weekly preparing backup";message=runCatching{withContext(Dispatchers.IO){checkNotNull(ctx.contentResolver.openOutputStream(uri,"wt")).use{store.export(it)}};"Weekly backup saved"}.getOrElse{"Weekly backup failed"};busy=false}}
    val load=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()){pending=it}
    fun restore(replace:Boolean){val uri=pending?:return;pending=null;confirm=false;scope.launch{busy=true;message="Weekly checking backup";message=runCatching{withContext(Dispatchers.IO){checkNotNull(ctx.contentResolver.openInputStream(uri)).use{store.restore(it,replace)}};if(replace)"Weekly history replaced" else "Weekly history merged"}.getOrElse{"Weekly import failed"};busy=false}}
    Title("Weekly history backup",18);Choice("Weekly export ZIP"){if(!busy)save.launch("SpectrumStatistics-Backup.zip")};Choice("Weekly import ZIP"){if(!busy)load.launch(arrayOf("application/zip","application/x-zip-compressed"))};Hint(message.ifBlank{"Weekly history explanation"})
    if(pending!=null)AlertDialog(onDismissRequest={pending=null;confirm=false},title={Text(tr(if(confirm)"Weekly replace question"else "Weekly import method"))},text={Text(tr(if(confirm)"Weekly replace warning"else "Weekly merge explanation"))},confirmButton={TextButton(onClick={if(confirm)restore(true)else restore(false)}){Text(tr(if(confirm)"Cloud replace"else "Cloud merge"))}},dismissButton={Row{if(!confirm)TextButton(onClick={confirm=true}){Text(tr("Cloud replace"))};TextButton(onClick={pending=null;confirm=false}){Text(tr("Cancel"))}}})
}

