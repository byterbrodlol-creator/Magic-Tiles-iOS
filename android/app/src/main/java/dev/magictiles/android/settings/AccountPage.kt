package dev.magictiles.android.settings
import android.content.Context
import android.content.SharedPreferences
import android.provider.Settings
import android.graphics.*
import android.net.Uri
import android.util.Base64
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.*
import androidx.compose.ui.unit.*
import kotlinx.coroutines.*
import org.json.*
import androidx.lifecycle.repeatOnLifecycle
import dev.magictiles.android.game.SocialRoomEntry
import dev.magictiles.android.game.MatchScreen
import dev.magictiles.android.game.GameProgress
import dev.magictiles.android.game.GameLooks
import dev.magictiles.android.sources.SourceSurface
import dev.magictiles.android.sources.SourceBase
import dev.magictiles.android.game.Difficulty
import dev.magictiles.android.library.LibraryStore
import java.io.ByteArrayOutputStream
import kotlin.math.*

private val symbols=linkedMapOf("music.note" to "♫","star.fill" to "★","bolt.fill" to "ϟ","moon.fill" to "☾","heart.fill" to "♥","flame.fill" to "♨")
@Composable internal fun Avatar(profile:JSONObject?,size:Int,modifier:Modifier=Modifier){
    val k=skin();val base=profile?.optString("avatarJpeg").orEmpty()
    val bmp=remember(base){decodeProfileAvatarForDisplay(base)?.asImageBitmap()}
    Box(modifier.size(size.dp).clip(CircleShape).border(1.dp,Color.White,CircleShape).background(k.panel),contentAlignment=Alignment.Center){if(bmp!=null)Image(bmp,null,Modifier.fillMaxSize(),contentScale=ContentScale.Crop)else Text(symbols[profile?.optString("avatar")]?:"♫",color=k.accent,fontSize=(size*.44).sp)}
}
private fun safePhoto(ctx:Context,uri:Uri):String {
    val b=ByteArrayOutputStream();checkNotNull(ctx.contentResolver.openInputStream(uri)).use{input->val buf=ByteArray(32768);while(true){val n=input.read(buf);if(n<0)break;require(b.size()+n<=25*1024*1024){"Choose a readable photo smaller than 25 MB."};b.write(buf,0,n)}}
    val bytes=b.toByteArray();val opts=BitmapFactory.Options().apply{inJustDecodeBounds=true};BitmapFactory.decodeByteArray(bytes,0,bytes.size,opts);require(opts.outWidth>0&&opts.outHeight>0)
    opts.inJustDecodeBounds=false;opts.inSampleSize=1;while(max(opts.outWidth,opts.outHeight)/opts.inSampleSize>512)opts.inSampleSize*=2
    val bmp=checkNotNull(BitmapFactory.decodeByteArray(bytes,0,bytes.size,opts));val ratio=min(1f,256f/max(bmp.width,bmp.height));val tiny=Bitmap.createScaledBitmap(bmp,max(1,(bmp.width*ratio).toInt()),max(1,(bmp.height*ratio).toInt()),true)
    try{for(q in listOf(80,65,50,35)){val out=ByteArrayOutputStream();tiny.compress(Bitmap.CompressFormat.JPEG,q,out);if(out.size()<=24576)return Base64.encodeToString(out.toByteArray(),Base64.NO_WRAP)}}finally{if(tiny!==bmp)tiny.recycle();bmp.recycle()};error("Choose a smaller photo.")
}
@Composable private fun Field(label:String,v:String,secret:Boolean=false,change:(String)->Unit){
    OutlinedTextField(v,change,label={Text(tr(label))},singleLine=true,modifier=Modifier.fillMaxWidth(),visualTransformation=if(secret)PasswordVisualTransformation()else VisualTransformation.None,keyboardOptions=androidx.compose.foundation.text.KeyboardOptions(keyboardType=if(secret)KeyboardType.Password else KeyboardType.Text))
}
@Composable fun AccountPage(onBack:()->Unit){
    val ctx=LocalContext.current
    val prefs=remember(ctx){ctx.getSharedPreferences("magic.settings",Context.MODE_PRIVATE)}
    val reduced=Settings.Global.getFloat(ctx.contentResolver,Settings.Global.ANIMATOR_DURATION_SCALE,1f)==0f
    ProfileAccountContent(onBack,null,prefs,reduced)
}
@Composable internal fun EmbeddedAccountPage(portal:ProfilePortalBinding,onBack:()->Unit,prefs:SharedPreferences,
    reduced:Boolean,weeklyReader:WeeklyReportReader?=null,account:AccountClient?=null){
    ProfileAccountContent(onBack,portal,prefs,reduced,weeklyReader,account)
}
@Composable internal fun ProfileAccountContent(onBack:()->Unit,portal:ProfilePortalBinding?,prefs:SharedPreferences,
    reduced:Boolean,weeklyReader:WeeklyReportReader?=null,account:AccountClient?=null){
    val ctx=LocalContext.current;val client=remember(ctx,account){account?:AccountClient.get(ctx)}
    val profile by client.profile.collectAsState();val sync by client.stats.collectAsState()
    val scope=rememberCoroutineScope();var sub by rememberSaveable{mutableStateOf("Profile")};var busy by remember{mutableStateOf(false)};var message by remember{mutableStateOf("")}
    var codes by remember{mutableStateOf(emptyList<String>())};var selectedUser by remember{mutableStateOf<JSONObject?>(null)}
    fun run(f:suspend()->Unit){if(busy)return;busy=true;message="";scope.launch{try{f()}catch(e:Exception){if(e is CancellationException)throw e;message=e.localizedMessage?:"Request failed"}finally{busy=false}}}
    LaunchedEffect(Unit){runCatching{client.initialize();client.profile.value?.optString("id")?.let{GameProgress.get(ctx).drainClaims(it);client.sync()}}.onFailure{message=it.localizedMessage.orEmpty()}}
    fun back(){when{codes.isNotEmpty()->Unit;selectedUser!=null->selectedUser=null;sub!="Profile"->sub="Profile";else->onBack()}}
    BackHandler(onBack=::back)
    val k=skin()
    var socialRoom by remember{mutableStateOf<SocialRoomEntry?>(null)}
    socialRoom?.let{entry->
        val stream=remember{LibraryStore.get(ctx).observeTracks()};val tracks by stream.collectAsState(initial=emptyList())
        val preferences=remember{ctx.getSharedPreferences("rhythm-game",0)}
        MatchScreen(tracks,runCatching{Difficulty.valueOf(preferences.getString("difficulty","NORMAL")?:"NORMAL")}.getOrDefault(Difficulty.NORMAL),preferences.getBoolean("haptics",true),preferences.getFloat("latency",0f)/1000.0,entry){socialRoom=null}
        return
    }
    if(codes.isNotEmpty()){RecoveryPage(codes,profile?.optString("username").orEmpty()){codes=emptyList()};return}
    val gamePreferences=remember(ctx){ctx.getSharedPreferences("interface",Context.MODE_PRIVATE)}
    val editorial=portal?.editorial ?: (gamePreferences.getString("style","Spectrum")!="Legacy")
    val gameTheme=gamePreferences.getString("theme","Classic")?:"Classic"
    val gamePalette=remember(ctx,gameTheme){GameLooks.resolve(gameTheme,GameLooks.all(ctx))}
    val guest=profile==null && selectedUser==null && sub=="Profile"
    val title=if(selectedUser!=null)"Player profile"
        else if(editorial&&guest)"ACCOUNT" else sub
    val base=if(guest&&editorial)SourceBase else if(portal?.editorial==true)Color(0xff111310)else k.base
    // Apple's own signed-in/guest overview has a local recap. A visitor, editing
    // form, or account submenu must never expose the device's report.
    val privateOverview=sub=="Profile"&&selectedUser==null
    key(profile?.optString("id")){
      WeeklyRecapSurface(profile,prefs,reduced,privateOverview,weeklyReader,handleTag="profile.weekly.handle",
          launchAvatarInset=0.dp,launchAvatarRing=if(portal==null&&profile!=null)1.dp else 0.dp){weekly->
       Column(Modifier.fillMaxSize().then(if(guest&&!editorial)Modifier.background(androidx.compose.ui.graphics.Brush.linearGradient(gamePalette.menu)) else Modifier.background(base))){
        if(guest&&editorial)EmbeddedProfileToolbar(title,editorial,portal?.entrance?:1f,guest=true,close=::back)
        else if(!guest&&portal!=null)EmbeddedProfileToolbar(title,editorial,portal.entrance,close=::back)
        Column(Modifier.fillMaxWidth().weight(1f).verticalScroll(rememberScrollState(),enabled=!weekly.front).imePadding(),
          horizontalAlignment=Alignment.CenterHorizontally){
       Column(Modifier.widthIn(max=if(guest||portal!=null)580.dp else Dp.Infinity).fillMaxWidth()
           .padding(if(guest||portal!=null)20.dp else 16.dp),verticalArrangement=Arrangement.spacedBy(if(guest||portal!=null)16.dp else 10.dp)){
        if(guest&&!editorial)EmbeddedProfileToolbar(title,false,portal?.entrance?:1f,guest=true,close=::back)
        if(portal==null&&!guest){
            TextButtonCompat("‹  "+tr("Back"),::back)
            Title(title,29)
        }
        if(busy&&!guest)LinearProgressIndicator(Modifier.fillMaxWidth())
        if(!guest&&message.isNotEmpty())Hint(message)
        val me=profile
        if(me==null){
            if(privateOverview)Column {
                Row(Modifier.then(weekly.bannerBounds).fillMaxWidth()
                    .background(SourceSurface).padding(16.dp),
                    horizontalArrangement=Arrangement.spacedBy(12.dp),verticalAlignment=Alignment.CenterVertically){
                    Text(tr("Weekly music statistics"),Modifier.weight(1f),color=Color.White,fontSize=17.sp,
                        fontWeight=androidx.compose.ui.text.font.FontWeight.SemiBold)
                    WeeklyProfileAvatar(null,52.dp,0.dp,modifier=weekly.avatarBounds.alpha(if(weekly.hideLaunchedAvatar)0f else 1f))
                }
                Spacer(Modifier.height(44.dp))
            }
            GuestProfileEntry(editorial,gamePalette.accent,gamePalette.panel,busy,reduced,portal?.entrance){flow,user,pass,nick,recovery,importGuest->
                run{
                    val result=client.signIn(flow.operation,user,pass,nick,recovery)
                    codes=result
                    client.profile.value?.optString("id")?.let{owner->
                        if(flow==GuestFlow.Register&&importGuest)GameProgress.get(ctx).transferGuest(owner) else GameProgress.get(ctx).drainClaims(owner)
                    }
                    client.sync()
                }
            }
            if(message.isNotEmpty())Hint(message)
            Box(Modifier.fillMaxWidth().height(20.dp),contentAlignment=Alignment.Center){
                if(busy)GuestProfileProgress(gamePalette.accent,reduced)
            }
        }else if(selectedUser!=null){
            val obj=selectedUser!!;val who=obj.optJSONObject("profile")?:JSONObject()
            ProfileIdentity(who);ProfileStats(obj.optJSONObject("stats"))
        }else when(sub){
            "Profile"->{
                Column{
                    Box(Modifier.then(weekly.bannerBounds).fillMaxWidth()){
                        if(portal!=null)EmbeddedProfileIdentity(me,portal,weekly){sub="Edit profile"}
                        else ProfileIdentity(me,weekly.avatarBounds.alpha(if(weekly.hideLaunchedAvatar)0f else 1f))
                    }
                    Spacer(Modifier.height(44.dp))
                }
                ProfileStats(sync?.optJSONObject("stats"));WeeklyPersonal(weeklyReader)
                val controls=if(portal?.editorial==true)listOf("Friends","Notifications","Security")
                    else listOf("Edit profile","Friends","Notifications","Security")
                for(s in controls)Choice(s){sub=s}
                Choice("Sync now"){run{GameProgress.get(ctx).drainClaims(me.getString("id"));client.sync()}}
                val history=sync?.optJSONArray("matches").items();if(history.isNotEmpty()){Title("Recent matches",16);history.take(10).forEach{m->Hint(m.optString("difficulty")+" · "+m.optInt("score")+" · #"+m.optInt("place"))}}
            }
            "Edit profile"->{EditAccount(me,busy){user,nick,avatar,photo,appearance->run{client.saveProfile(user,nick,avatar,photo,appearance,me.getInt("revision"));sub="Profile"}}}
            "Security"->{
                var old by remember{mutableStateOf("")};var next by remember{mutableStateOf("")};var act by remember{mutableStateOf("")};Field("Password",old,true){old=it};Field("New password",next,true){next=it}
                listOf("password" to "Change password","codes" to "Generate recovery codes","delete" to "Delete account","logout" to "Sign out").forEach{(key,title)->Choice(title){if(key=="logout"||old.isNotBlank())act=key}}
                if(act.isNotEmpty())AlertDialog(onDismissRequest={act=""},title={Text(tr(when(act){"delete"->"Delete account?";"logout"->"Sign out?";"codes"->"Generate recovery codes?";else->"Change password?"}))},text={if(act=="codes")Text(tr("Previous recovery codes will stop working."))},confirmButton={TextButton(onClick={val key=act;act="";run{if(key=="logout")client.signOut()else codes=client.secure(key,old,next);old="";next="";sub="Profile"}}){Text(tr("Confirm"))}},dismissButton={TextButton(onClick={act=""}){Text(tr("Cancel"))}})
            }
            "Friends","Notifications"->SocialPage(client,sub=="Notifications",{selectedUser=it},{socialRoom=it})
        }
        Spacer(Modifier.height(20.dp))
       }
      }
     }
    }
   }
}
@Composable private fun ProfileStats(stats:JSONObject?){
    stats?:return
    Title("Statistics",17)
    val xp=stats.optInt("xp")
    val milestones=listOf(1 to 0,2 to 100,5 to 700,10 to 2700,20 to 11200,50 to 73500,100 to 297000)
    fun threshold(level:Int):Int{for(i in 1 until milestones.size){val (a,x)=milestones[i-1];val (b,y)=milestones[i];if(level<=b)return x+(y-x)*(level-a)/(b-a)};return 297000}
    val level=(1..100).lastOrNull{threshold(it)<=xp}?:1
    val progress=if(level==100)1f else ((xp-threshold(level)).toFloat()/(threshold(level+1)-threshold(level))).coerceIn(0f,1f)
    Title(tr("Level")+" "+level+"   ·   "+xp+" XP",18);LinearProgressIndicator(progress={progress},modifier=Modifier.fillMaxWidth())
    if(stats.has("xpToday"))Hint(stats.optInt("xpToday").toString()+"/600 "+tr("today"))
    val cards=listOf("Time in game" to ((stats.optInt("seconds")/60).toString()+" "+tr("min")),"Played" to stats.optInt("played").toString(),"Completed" to stats.optInt("completed").toString(),"Online wins" to stats.optInt("wins").toString(),"Accuracy" to "%.1f%%".format(stats.optDouble("accuracy",0.0)*100),"Best combo" to stats.optInt("bestCombo").toString(),"XP" to stats.optInt("xp").toString())
    cards.chunked(2).forEach{row->Row(horizontalArrangement=Arrangement.spacedBy(8.dp)){row.forEach{(s,v)->Column(Modifier.weight(1f).background(skin().panel).padding(10.dp)){Hint(s);Title(v)}}}}
}
@Composable private fun EditAccount(me:JSONObject,busy:Boolean,save:(String,String,String,String?,String)->Unit){
    val ctx=LocalContext.current;val scope=rememberCoroutineScope();var nick by remember{mutableStateOf(me.optString("nickname"))};var user by remember{mutableStateOf(me.optString("username"))}
    var symbol by remember{mutableStateOf(me.optString("avatar","music.note"))};var photo by remember{mutableStateOf(me.optString("avatarJpeg").takeUnless{it.isBlank()||it=="null"})}
    var message by remember{mutableStateOf("")};var processing by remember{mutableStateOf(false)}
    val style=remember{runCatching{JSONObject(me.getString("appearance"))}.getOrElse{obj("preset" to "Classic","density" to .35,"speed" to .5,"opacity" to .65,"size" to .5)}}
    var styleRev by remember{mutableIntStateOf(0)};var edit by rememberSaveable{mutableStateOf(false)}
    val pick=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()){uri->if(uri!=null)scope.launch{processing=true;try{photo=withContext(Dispatchers.IO){safePhoto(ctx,uri)}}catch(e:Exception){message=e.localizedMessage.orEmpty()}finally{processing=false}}}
    Avatar(obj("avatar" to symbol,"avatarJpeg" to photo),80)
    Field("Username",user){user=it};Field("Nickname",nick){nick=it}
    Row{symbols.forEach{(s,g)->TextButtonCompat(g){symbol=s;photo=null}}}
    Choice("Choose photo"){pick.launch(arrayOf("image/*"))};photo?.let{Choice("Remove photo"){photo=null}}
    Choice("Profile appearance"){edit=!edit}
    if(edit){key(styleRev){for(key in listOf("primary","secondary","particleColor")){var input by remember{mutableStateOf(style.optString(key).takeIf{it!="null"}.orEmpty())};Field(key,input){input=it;if(it.isBlank())style.remove(key)else if(it.matches(Regex("#[0-9A-Fa-f]{6}")))style.put(key,it)}}
        Row(Modifier.horizontalScroll(rememberScrollState())){listOf("Classic","Mixed","Sparkles","Dust","Confetti","Orbits","Auto","Off").forEach{v->TextButtonCompat((if(v==style.optString("preset"))"✓ " else "")+tr(v)){style.put("preset",v);styleRev++}}}
        listOf("density","speed","opacity","size").forEach{key->var v by remember{mutableFloatStateOf(style.optDouble(key,.5).toFloat())};Hint(key);Slider(v,{v=it;style.put(key,it.toDouble())})}}}
    if(message.isNotEmpty())Hint(message)
    Button(enabled=!busy&&!processing,onClick={save(user,nick,symbol,photo,style.toString())}){Text(tr("Save profile"))}
}
@Composable private fun SocialPage(client:AccountClient,notices:Boolean,visit:(JSONObject)->Unit,room:(SocialRoomEntry)->Unit){
    val scope=rememberCoroutineScope();var current by remember{mutableStateOf(JSONObject())};var results by remember{mutableStateOf(emptyList<JSONObject>())}
    var search by rememberSaveable{mutableStateOf("")};var tab by rememberSaveable{mutableIntStateOf(0)};var err by remember{mutableStateOf("")};var busy by remember{mutableStateOf(false)}
    var confirm by remember{mutableStateOf<Pair<String,JSONObject>?>(null)}
    suspend fun refresh(){current=client.social("snapshot",obj("playing" to false))}
    fun run(f:suspend()->Unit){if(busy)return;busy=true;scope.launch{try{f();err=""}catch(e:Exception){if(e is CancellationException)throw e;err=e.localizedMessage.orEmpty()}finally{busy=false}}}
    fun action(s:String,p:JSONObject){run{client.social(s,p);refresh();if(tab==3 && search.isNotBlank())results=client.social("search",obj("username" to search)).optJSONArray("people").items()}}
    val lifecycle=androidx.lifecycle.compose.LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(notices,lifecycle){lifecycle.repeatOnLifecycle(androidx.lifecycle.Lifecycle.State.RESUMED){
        while(kotlinx.coroutines.currentCoroutineContext().isActive){
            try{refresh()}catch(e:Exception){if(e is CancellationException)throw e;err=e.localizedMessage.orEmpty()}
            delay(30000)
        }
    }}
    if(busy)LinearProgressIndicator(Modifier.fillMaxWidth());if(err.isNotBlank())Hint(err)
    if(notices){val list=current.optJSONArray("notices").items()
        if(list.any{!it.optBoolean("read")})Choice("Mark all as read"){action("read",obj("through" to list.maxOf{it.optDouble("createdMs")}))}
        if(list.isEmpty())Hint("No notifications")
        list.forEach{n->val actor=n.optJSONObject("actor")?:return@forEach
            Choice(actor.optString("nickname"),n.optString("kind")+" · "+n.optString("state")){run{visit(client.publicProfile(actor.getString("id")))}}
            if(n.optString("state")=="pending"){if(n.optString("kind")=="request"){Row{listOf("accept","decline").forEach{s->TextButtonCompat(tr(s.replaceFirstChar{it.uppercase()})){action(s,obj("target" to actor.getString("id")))}}}}else{val targetCode=n.optString("roomCode");Hint(tr("Room")+" "+targetCode)
                if(n.optDouble("expiresMs",0.0)>System.currentTimeMillis()&&targetCode.matches(Regex("[0-9]{6}")))TextButtonCompat(tr("Join room")){room(SocialRoomEntry(code=targetCode,notice=n.optString("id")))}
                TextButtonCompat(tr("Decline")){action("dismiss-invite",obj("id" to n.getString("id")))}}}
        }
    }else{
        Segments(listOf("Friends","Requests","Blocked","Search"),tab,{tab=it})
        if(tab==3){Field("Username",search){search=it};Button(enabled=!busy&&search.isNotBlank(),onClick={run{results=client.social("search",obj("username" to search)).optJSONArray("people").items()}}){Text(tr("Search"))}}
        val people=current.optJSONArray("people").items()
        val rows=when(tab){0->people.filter{it.optString("relationship")=="friend"};1->people.filter{it.optString("relationship") in listOf("incoming","outgoing")};2->current.optJSONArray("blocked").items();else->results}
        rows.forEach{person->val id=person.getString("id")
            Choice(person.optString("nickname"),"@"+person.optString("username")+"  ·  "+person.optString("presence")){run{visit(client.publicProfile(id))}}
            if(person.optString("relationship")=="friend"&&person.optString("presence")=="Online")TextButtonCompat(tr("Invite")){room(SocialRoomEntry(target=id))}
            val controls=when(if(tab==2)"blocked"else person.optString("relationship")){"friend"->listOf("remove","block","report");"blocked"->listOf("unblock");"incoming"->listOf("accept","decline","block");"outgoing"->listOf("cancel","block");else->listOf("request","block","report")}
            Row(Modifier.horizontalScroll(rememberScrollState())){controls.forEach{s->TextButtonCompat(tr(when(s){"request"->"Add friend";"report"->"Report profile";else->s.replaceFirstChar{it.uppercase()}})){val body=obj("target" to id);if(s in listOf("report","block","remove"))confirm=s to body else action(s,body)}}}
        }
        if(rows.isEmpty()&&tab!=3)Hint("No results")
    }
    confirm?.let{(s,body)->var reason by remember{mutableStateOf("other")};AlertDialog(onDismissRequest={confirm=null},title={Text(tr(s.replaceFirstChar{it.uppercase()}))},text={if(s=="report")Column{listOf("name","avatar","harassment","other").forEach{r->TextButtonCompat((if(reason==r)"✓ "else "")+r){reason=r}}}},confirmButton={TextButton(onClick={if(s=="report")body.put("reason",reason);confirm=null;action(s,body)}){Text(tr("Confirm"))}},dismissButton={TextButton(onClick={confirm=null}){Text(tr("Cancel"))}})}
}


/** Private device listening history is never attached to a visitor profile or sent to account sync. */
@Composable private fun WeeklyPersonal(reader:WeeklyReportReader?){
    val ctx=LocalContext.current;val history=remember(ctx,reader){if(reader==null)HistoryStore.get(ctx)else null}
    val revision by (reader?.version?:checkNotNull(history).version).collectAsState()
    var rows by remember(reader){mutableStateOf(emptyList<TopEntry>())}
    val art=if(reader!=null)reader.artwork else {
        val stream=remember(ctx){LibraryStore.get(ctx).observeTracks()};val tracks by stream.collectAsState(initial=emptyList())
        rememberWeeklyArtwork(tracks)
    }
    LaunchedEffect(reader,revision){
        try{
            rows=(if(reader==null)checkNotNull(history).report(monday())else reader.report(reader.referenceMonday?:monday())).tracks.take(3)
        }catch(e:Exception){if(e is CancellationException)throw e;rows=emptyList()}
    }
    if(rows.isNotEmpty()){
        Title("Latest week",18)
        rows.forEach{r->
            Row(Modifier.fillMaxWidth().padding(vertical=4.dp),verticalAlignment=Alignment.CenterVertically){
                WeeklyArt(art[coverKey(r.artworkId)],44.dp)
                Spacer(Modifier.width(10.dp));Column(Modifier.weight(1f)){Text(r.title,color=skin().ink,maxLines=1);Hint(r.subtitle)}
                Hint((r.seconds/60).roundToInt().toString()+" "+tr("min"))
            }
        }
    }
}
