package dev.magictiles.android.library

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.SystemClock
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import dev.magictiles.android.model.LocalAppearance
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.Track
import dev.magictiles.android.player.LocalWaveform
import dev.magictiles.android.player.rememberPlayback
import dev.magictiles.android.settings.AccountClient
import dev.magictiles.android.sources.TelegramSource
import dev.magictiles.android.wave.*
import kotlinx.coroutines.*

@Composable internal fun LibraryWave(
    tracks:List<Track>,favorites:Set<String>,play:(List<Track>,Int)->Unit,online:()->Unit,paneActive:Boolean=true
){
    val ctx=LocalContext.current
    val accounts=remember(ctx){AccountClient.get(ctx)}
    var restored by remember(accounts){mutableStateOf(false)}
    var failed by remember(accounts){mutableStateOf(false)}
    LaunchedEffect(accounts){try{accounts.restoreLocal();restored=true}catch(e:CancellationException){throw e}catch(_:Exception){failed=true}}
    if(!restored){if(failed)Text(if(LocalConfiguration.current.locales[0].language=="ru")"Не удалось открыть локальный профиль" else "Cannot read local profile") else LinearProgressIndicator();return}
    val owner by accounts.profile.collectAsState()
    key(owner?.optString("id")?:"guest"){
        WavePanel(tracks,favorites,owner?.optString("id").orEmpty(),online,paneActive)
    }
}

@Suppress("MissingPermission")
private fun networkPermits(c:Context):Boolean=runCatching{
    val m=c.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    val cap=m.getNetworkCapabilities(m.activeNetwork)?:return false
    cap.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)&&cap.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)&&
        (!m.isActiveNetworkMetered||cap.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR))&&
        (!m.isActiveNetworkMetered||m.restrictBackgroundStatus!=ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED)
}.getOrDefault(false)

@Composable private fun WavePanel(tracks:List<Track>,favorites:Set<String>,account:String,online:()->Unit,paneActive:Boolean){
    val ctx=LocalContext.current
    val ru=LocalConfiguration.current.locales[0].language=="ru"
    fun t(en:String,rus:String)=if(ru)rus else en
    val profile=remember(account){WaveProfile(ctx,account)}
    val source=remember{TelegramSource.get(ctx)}
    val tg by source.state.collectAsState()
    val engine=remember(profile){WaveDiscovery(ctx,profile)}
    val saves=remember(ctx){WavePreviewSaves.get(ctx)}
    val saveSession=remember(account){Any()}
    val player=rememberPlayback()
    val owner=LocalLifecycleOwner.current
    val scope=rememberCoroutineScope()
    var history by remember{mutableStateOf(profile.flag("history"))}
    var automatic by remember{mutableStateOf(profile.flag("automatic"))}
    var metadata by remember{mutableStateOf(profile.flag("musicbrainz"))}
    var neighbors by remember{mutableStateOf(profile.flag("listenbrainz"))}
    var dark by remember{mutableStateOf(profile.flag("dark"))}
    var wave by rememberSaveable{mutableStateOf(profile.flag("waveform"))}
    var selected by rememberSaveable{mutableStateOf(Mood.entries.firstOrNull{it.name==profile.text("mood")}?:Mood.Any)}
    var search by rememberSaveable{mutableStateOf("")}
    var controls by rememberSaveable{mutableStateOf(!history)}
    var verifiedOwner by remember{mutableStateOf("")}
    var foreground by remember{mutableStateOf(owner.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED))}
    val active=foreground&&paneActive
    var phase by remember{mutableStateOf("")};var notice by remember{mutableStateOf("")}
    var operation by remember{mutableStateOf<Job?>(null)};var saving by remember{mutableStateOf<Job?>(null)}
    val entries=remember{mutableStateListOf<ReadyWave>()}
    val exposures=remember{mutableSetOf<String>()}
    val evidence=remember{HeardEvidence()}
    var explicit by remember{mutableStateOf(false)}
    var shownId by remember{mutableStateOf("")}
    fun learn(row:ReadyWave,value:Double){engine.record(row,value)}
    fun invalidate(stop:Boolean){
        operation?.cancel();operation=null;saving?.cancel();saving=null;phase=""
        if(stop){
            saves.forget(saveSession)
            if(player.track?.id?.startsWith("wave-temp:")==true)player.stop()
            entries.clear();exposures.clear();engine.resetSession();shownId="";evidence.pause();notice=""
        }
    }
    DisposableEffect(owner.lifecycle){
        val obs=LifecycleEventObserver{_,event->when(event){
            Lifecycle.Event.ON_START->foreground=true
            Lifecycle.Event.ON_STOP->{foreground=false;invalidate(false);evidence.pause()}
            else->Unit}}
        owner.lifecycle.addObserver(obs)
        onDispose{owner.lifecycle.removeObserver(obs);invalidate(true)}
    }
    LaunchedEffect(paneActive){if(!paneActive)invalidate(true)}
    val bot=source.lastBot()
    val offeredIds=entries.map{it.track.id}.toSet()
    LaunchedEffect(offeredIds){saves.retain(saveSession,offeredIds)}
    fun fill(q:String=""){
        if(!active||!history||tg.phase!="Ready"||profile.text("bot")!=bot||verifiedOwner.isEmpty()||profile.text("tgOwner")!=verifiedOwner)return
        if(!networkPermits(ctx)){notice=t("No eligible network. Already prepared tracks are still available.","Нет подходящего соединения. Подготовленные треки доступны.");return}
        operation?.cancel()
        if(player.track?.id?.startsWith("wave-temp:")!=true)entries.clear()
        val currentIndex=entries.indexOfFirst{it.track.id==player.track?.id}
        if(currentIndex>0)repeat(currentIndex){entries.removeAt(0)}
        val reserved=if(currentIndex>=0)entries.drop(1) else entries.toList()
        val slots=3-reserved.size
        if(slots<=0){notice=t("Three tracks are already prepared.","Три трека уже готовы.");return}
        notice=""
        val authority=WaveSaveAuthority(account,verifiedOwner,bot)
        val job=scope.launch{
            try{
                engine.fill(bot,selected,tracks,if(account.isBlank())favorites else emptySet(),q,entries.firstOrNull{it.track.id==player.track?.id}?.song?.artist.orEmpty(),reserved,slots,{phase=it}){ready->
                    if(entries.none{it.song.identity==ready.song.identity}){
                        saves.offer(saveSession,authority,ready)
                        entries+=ready
                        if(player.track?.id?.startsWith("wave-temp:")==true&&player.queue.none{it.id==ready.track.id})player.enqueue(ready.track)
                    }
                }
                if(entries.isEmpty())notice=t("No new eligible recordings. Try another artist or mood.","Нет новых подходящих записей. Попробуй другого исполнителя или настроение.")
            }catch(e:CancellationException){throw e}
            catch(e:Exception){notice=e.localizedMessage.orEmpty().ifBlank{t("Discovery unavailable","Поиск недоступен")}}
            finally {if(operation===coroutineContext[Job]){phase="";operation=null}}
        };operation=job
    }
    fun setAccess(id:String,value:Boolean){
        if(id=="history"&&value&&verifiedOwner.isEmpty()){
            scope.launch{try{val which=source.waveAccountIdentity()
                if(active&&source.lastBot()==bot&&source.state.value.phase=="Ready"){
                    invalidate(true);verifiedOwner=which;profile.store("tgOwner",which);profile.store("bot",bot);profile.set("history",true);history=true
                }
            }catch(e:CancellationException){throw e}catch(e:Exception){notice=e.localizedMessage.orEmpty()}};return
        }
        invalidate(true);profile.set(id,value);when(id){
            "history"->{history=value;profile.store("bot",if(value)bot else "");profile.store("tgOwner",if(value)verifiedOwner else "");if(!value){automatic=false;metadata=false;neighbors=false
                for(k in listOf("automatic","musicbrainz","listenbrainz"))profile.set(k,false)}}
            "automatic"->{automatic=value;if(!value){metadata=false;neighbors=false;profile.set("musicbrainz",false);profile.set("listenbrainz",false)}}
            "musicbrainz"->{metadata=value;if(!value){neighbors=false;profile.set("listenbrainz",false)}}
            "listenbrainz"->neighbors=value
        }}
    LaunchedEffect(paneActive,tg.phase,bot,history){
        if(!paneActive){verifiedOwner="";return@LaunchedEffect}
        if(tg.phase!="Ready"){verifiedOwner="";invalidate(true);if(history&&tg.phase in setOf("Closing","Phone","Code"))setAccess("history",false)}
        else if(history){
            if(profile.text("bot")!=bot){setAccess("history",false);return@LaunchedEffect}
            try{val which=source.waveAccountIdentity();if(profile.text("tgOwner")==which)verifiedOwner=which else{verifiedOwner="";setAccess("history",false)}}
            catch(e:CancellationException){throw e}catch(_:Exception){verifiedOwner="";invalidate(true)}
        }
    }
    LaunchedEffect(active,selected,automatic,history,tg.phase,verifiedOwner){if(active&&automatic&&history&&entries.isEmpty()&&tg.phase=="Ready")fill()}
    val current=entries.firstOrNull{it.track.id==player.track?.id}
    val display=current?:entries.firstOrNull()
    val saveRevision by saves.changes.collectAsState()
    val saveState=remember(display?.track,saveRevision){display?.track?.let(saves::state)}
    val now=player.positionMs;val duration=player.durationMs
    LaunchedEffect(paneActive,player.track?.id){
        if(!paneActive)return@LaunchedEffect
        val row=current
        if(shownId.isNotBlank()&&shownId!=row?.track?.id&&!explicit){
            val old=entries.firstOrNull{it.track.id==shownId};if(old!=null)evidence.outcome(old.song.seconds.toDouble(),false)?.let{learn(old,it)}
        }
        if(shownId!=row?.track?.id){evidence.reset();explicit=false}
        shownId=row?.track?.id.orEmpty()
        if(row!=null&&exposures.add(row.track.id))profile.listen(row.song)
    }
    LaunchedEffect(now,player.playing,player.buffering,current?.track?.id,active){
        if(active&&current!=null&&player.playing&&!player.buffering)evidence.sample(now/1000.0,SystemClock.elapsedRealtime()/1000.0)else evidence.pause()
    }
    val colors=when(display?.song?.mood?:selected){Mood.Joy->listOf(Color(0xff9e4f20),Color(0xff60284b));Mood.Sad->listOf(Color(0xff384b82),Color(0xff312344));Mood.Calm->listOf(Color(0xff2e6559),Color(0xff273b63));Mood.Energy->listOf(Color(0xff9e2c57),Color(0xff6a359b));else->listOf(Color(0xff533e83),Color(0xff286575))}
    val waveformUri = current?.track?.uri?.takeIf { wave }
    var waveform by remember(waveformUri) { mutableStateOf<FloatArray?>(null) }
    LaunchedEffect(ctx,waveformUri) {
        waveform = waveformUri?.let { LocalWaveform.load(ctx,it) }
    }
    var cursor by remember(current?.track?.id){mutableStateOf<Float?>(null)}
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(bottom=24.dp),verticalArrangement=Arrangement.spacedBy(10.dp)){
        Column(Modifier.fillMaxWidth().background(Brush.linearGradient(if(dark)colors.map{it.copy(alpha=.35f)} else colors),RoundedCornerShape(18.dp)).padding(18.dp),verticalArrangement=Arrangement.spacedBy(8.dp)){
            WavePoster(display?.song?.mood?:selected,dark,active,LocalAppearance.current!=Appearance.Spectrum,display?.song?.identity.orEmpty(),Modifier.fillMaxWidth().height(170.dp).clip(RoundedCornerShape(if(LocalAppearance.current==Appearance.Spectrum)0.dp else 16.dp)))
            Text("WAVE",color=Color.White,style=MaterialTheme.typography.headlineMedium,fontWeight=FontWeight.Black)
            Text(display?.song?.title?:t("Discover a new recording","Найди новую запись"),color=Color.White,style=MaterialTheme.typography.titleLarge)
            Text(display?.song?.artist?:t("Your library is the starting point, not the queue.","Библиотека задаёт вкус, но не попадает в очередь."),color=Color.White)
            if(display!=null){
                Text(t("From the verified Telegram bot","Из проверенного Telegram-бота")+" @$bot",color=Color.White)
                Row(horizontalArrangement=Arrangement.spacedBy(6.dp)){
                    Button(onClick={if(current!=null)player.toggle() else player.play(entries.map{it.track},0)}){Text(if(current!=null&&player.playing)t("Pause","Пауза")else t("Play","Играть"))}
                    OutlinedButton(onClick={
                        if(current!=null&&!explicit){evidence.outcome(current.song.seconds.toDouble(),true)?.let{learn(current,it)};explicit=true}
                        val idx=entries.indexOf(display);if(idx>=0&&idx+1<entries.size)player.play(entries.drop(idx+1).map{it.track},0)else{if(current!=null)player.stop();entries.clear();fill()}
                    }){Text(t("Next","Далее"))}
                }
            }
            if(wave){
                val peaks=waveform
                if(peaks!=null&&peaks.isNotEmpty())Canvas(Modifier.fillMaxWidth().height(38.dp)){
                    for(i in 0 until 96){val x=size.width*(i+.5f)/96f;val h=peaks[i*peaks.size/96].coerceIn(0f,1f)*size.height
                        drawLine(Color.White,Offset(x,size.height),Offset(x,size.height-h),size.width/160)}
                }else Text(t("Waveform appears when audio is ready.","Форма волны появится, когда аудио будет готово."),color=Color.White)
            }
            if(current!=null){
                Slider(modifier=Modifier.pointerInput(wave){var dy=0f
                    detectVerticalDragGestures(onDragStart={dy=0f},onDragEnd={if(kotlin.math.abs(dy)>18.dp.toPx()){wave=dy<0;profile.set("waveform",wave)}}){change,delta->dy+=delta;change.consume()}
                },value=cursor?:if(duration>0)(now.toDouble()/duration).toFloat().coerceIn(0f,1f)else 0f,onValueChange={cursor=it},onValueChangeFinished={
                    cursor?.let{evidence.seek();player.seek((duration*it).toLong())};cursor=null
                },enabled=duration>0)
            }
            TextButton(onClick={wave=!wave;profile.set("waveform",wave)}){Text(t("Waveform","Форма волны"),color=Color.White)}
        }
        Row(Modifier.horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(6.dp)){Mood.entries.forEach{m->
            FilterChip(selected==m,onClick={if(selected!=m){invalidate(true);selected=m;profile.store("mood",m.name)}},label={Text(if(ru)listOf("Любое","Радость","Грусть","Покой","Энергия")[m.ordinal] else m.name)})}}
        if(display!=null){
            Row(Modifier.horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(6.dp)){
                TextButton(onClick={learn(display,5.0);explicit=true;notice=t("Liked","Добавлено в понравившиеся")}){Text(t("Like","Нравится"))}
                TextButton(onClick={learn(display,-5.0);explicit=true;val idx=entries.indexOf(display);entries.remove(display);if(current!=null){if(entries.isNotEmpty())player.play(entries.map{it.track},idx.coerceIn(entries.indices))else player.stop()}}){Text(t("Never play","Не играть"))}
                TextButton(enabled=active&&saving?.isActive!=true,onClick={if(active)saving=scope.launch{try{
                    val saved=saves.save(display.track,favorite=false)
                    notice=if(saved!=null)t("Saved to library","Сохранено в библиотеку")else t("This preview is not ready to save","Это превью пока нельзя сохранить")
                }catch(e:CancellationException){throw e}catch(e:Exception){notice=e.localizedMessage.orEmpty()}}}){Text(t("Save to library","В библиотеку"))}
            }
        }
        if(display!=null){
            var reasons by remember(display.song.id){mutableStateOf(false)}
            TextButton(onClick={reasons=!reasons}){Text(t("Why this recording?","Почему этот трек?"))}
            if(reasons){
                val why=when(display.arm){
                    Arm.Familiar->t("This artist is among your local listening seeds.","Этот исполнитель входит в твои музыкальные ориентиры.")
                    Arm.Adjacent->t("The recording shares a genre with your local favorites.","Жанр совпадает с твоими предпочтениями.")
                    Arm.Discovery->t("A new artist from the verified bot, outside your usual rotation.","Новый для тебя исполнитель из проверенного бота.")}
                Text(why)
                when(display.reason){
                    WaveContextReason.Daypart->Text(t("This matches what you’ve enjoyed around this time of day.","Похоже на музыку, которую ты обычно слушаешь в это время суток."))
                    WaveContextReason.Continuation->Text(t("This fits what followed in similar listening sessions.","Похоже на музыку, которая звучала дальше в похожих сеансах."))
                    null->Unit
                }
                Row(Modifier.horizontalScroll(rememberScrollState())){
                    listOf(Directive.Artist to t("More by this artist","Больше этого исполнителя"),Directive.Sound to t("More like this","Похожее звучание"),
                        Directive.LessGenre to t("Less of this genre","Меньше этого жанра"),Directive.Later to t("Not now","Не сейчас"),Directive.Tired to t("Rest this artist","Пауза для артиста")).forEach{(kind,title)->
                        TextButton(enabled=kind!=Directive.LessGenre||display.song.genre.isNotEmpty(),onClick={engine.directive(kind,display.song);reasons=false
                            notice=t("Preference saved for upcoming searches.","Предпочтение учтено для следующего поиска.")
                            if(kind==Directive.Later||kind==Directive.Tired){entries.remove(display);if(current!=null){if(entries.isEmpty())player.stop()else player.play(entries.map{it.track},0)}}
                        }){Text(title)}
                    }
                }
            }
        }
        if(phase.isNotBlank()){
            Text(if(ru)mapOf("Reading bot history" to "Чтение истории бота","Searching verified bot" to "Поиск у бота","Matching public metadata" to "Сверка метаданных","Ranking on this device" to "Подбор на устройстве","Resolving selected track" to "Проверка трека","Downloading preview" to "Загрузка для прослушивания")[phase]?:phase else phase)
            val fraction=tg.fraction
            if(phase=="Downloading preview"&&fraction!=null && tg.busy)LinearProgressIndicator(progress={fraction},modifier=Modifier.fillMaxWidth())
            else LinearProgressIndicator(modifier=Modifier.fillMaxWidth())
            TextButton(onClick={invalidate(false)}){Text(t("Cancel","Отмена"))}
        }
        if(notice.isNotEmpty())Text(notice,style=MaterialTheme.typography.bodyMedium)
        if(history){OutlinedTextField(search,{search=it.take(160)},singleLine=true,label={Text(t("Artist or track","Исполнитель или трек"))},modifier=Modifier.fillMaxWidth())
            Button(enabled=phase.isEmpty()&&active&&tg.phase=="Ready"&&verifiedOwner.isNotEmpty(),onClick={fill(search.trim())}){Text(t("Find recordings","Найти записи"))}}
        if(entries.size>1){Text(t("Ready queue","Готовы к прослушиванию"),fontWeight=FontWeight.Bold)
            entries.toList().forEachIndexed{i,r->TextButton(onClick={player.play(entries.map{it.track},i)}){Text(r.song.title+" · "+r.song.artist)}}}
        TextButton(onClick={controls=!controls}){Text(t("Wave settings","Настройки Wave"))}
        if(controls){
            Text(t("Telegram source","Источник Telegram")+": @$bot")
            AccessRow(t("Read music history from this bot","Читать историю музыки этого бота"),history,tg.phase=="Ready"){setAccess("history",it)}
            Text(t("Automatic search sends artist or track names and may post a selected result in your private chat with this bot.","Автопоиск передаёт боту имя исполнителя или трека и может отправить выбранный результат в личный чат."))
            AccessRow(t("Allow automatic bot searches","Разрешить автоматический поиск у бота"),automatic,history){setAccess("automatic",it)}
            AccessRow(t("Look up artist and title on MusicBrainz","Сверять исполнителя и трек с MusicBrainz"),metadata,history&&automatic){setAccess("musicbrainz",it)}
            AccessRow(t("Send a public artist ID to ListenBrainz to find similar artists","Передавать публичный ID исполнителя в ListenBrainz для поиска похожих"),neighbors,metadata&&automatic){setAccess("listenbrainz",it)}
            AccessRow(t("Darker Wave","Тёмный Wave"),dark,true){dark=it;profile.set("dark",it)}
            TextButton(onClick=online){Text(t("Configure Telegram source","Настроить Telegram"))}
        }
    }
}
@Composable private fun AccessRow(title:String,enabled:Boolean,available:Boolean,change:(Boolean)->Unit){
    Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){Text(title,Modifier.weight(1f));Switch(enabled,change,enabled=available)}
}
