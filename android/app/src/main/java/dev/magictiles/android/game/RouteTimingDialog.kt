package dev.magictiles.android.game

import android.content.Context
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import dev.magictiles.android.settings.tr
import kotlin.math.*
import kotlinx.coroutines.delay

private class TimingMetronome(private val manager:AudioManager,onFocusLost:()->Unit) {
    private val request=AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
        .setAudioAttributes(GameAudioRoute.attributes)
        .setOnAudioFocusChangeListener({focus->if(focus<0)onFocusLost()},Handler(Looper.getMainLooper())).build()
    private var ownsFocus=false
    private var audio:AudioTrack?=null
    private var started=0L
    fun start():Boolean=runCatching{
        ownsFocus=manager.requestAudioFocus(request)==AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        check(ownsFocus)
        val track=AudioTrack.Builder().setAudioAttributes(GameAudioRoute.attributes)
            .setAudioFormat(AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setSampleRate(sampleRate).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
            .setBufferSizeInBytes(pcm.size*2).setTransferMode(AudioTrack.MODE_STATIC).build()
        audio=track
        check(track.write(pcm,0,pcm.size,AudioTrack.WRITE_BLOCKING)==pcm.size)
        started=SystemClock.elapsedRealtimeNanos()
        track.play()
        true
    }.getOrElse{close();false}
    fun route()=GameAudioRoute.describe(runCatching{audio?.routedDevice}.getOrNull())
    fun elapsed()=(SystemClock.elapsedRealtimeNanos()-started)/1e9
    fun close(){
        audio?.let{runCatching{it.stop()};runCatching{it.release()}};audio=null
        if(ownsFocus){manager.abandonAudioFocusRequest(request);ownsFocus=false}
    }
    companion object {
        const val sampleRate=22_050
        val pcm:ShortArray by lazy {
            val beat=sampleRate/2
            val click=ShortArray(sampleRate/30){i->
                val t=i.toDouble()/sampleRate
                (sin(2*PI*1100*t)*exp(-t*125)*.38*Short.MAX_VALUE).roundToInt().toShort()
            }
            ShortArray(sampleRate*12){i->click.getOrElse(i%beat){0}}
        }
    }
}

@Composable internal fun RouteTimingDialog(onClose:()->Unit) {
    val context=LocalContext.current
    val isRu=LocalConfiguration.current.locales[0].language=="ru"
    fun message(en:String,ru:String)=if(isRu)ru else en
    val prefs=remember(context){GameAudioRoute.preferences(context)}
    val manager=remember(context){context.getSystemService(Context.AUDIO_SERVICE) as AudioManager}
    val lifecycle=LocalLifecycleOwner.current.lifecycle
    var route by remember(manager){mutableStateOf(GameAudioRoute.expected(manager))}
    var draft by remember(manager){mutableFloatStateOf(GameAudioRoute.offset(prefs,route))}
    var status by remember{mutableStateOf("")}
    var player by remember{mutableStateOf<TimingMetronome?>(null)}
    var trial by remember{mutableStateOf(RouteTapTrial())}
    var sampleCount by remember{mutableIntStateOf(0)}
    val handler=remember{Handler(Looper.getMainLooper())}

    fun stop(){
        player?.close();player=null
    }
    fun setRoute(next:TimingRoute?){
        if(route?.fingerprint==next?.fingerprint && route?.key==next?.key)return
        route=next;draft=GameAudioRoute.offset(prefs,next)
    }
    fun discard(next:TimingRoute?){
        stop();trial=RouteTapTrial();sampleCount=0;setRoute(next)
        // Discard both the taps and any unsaved estimate for the previous output.
        draft=GameAudioRoute.offset(prefs,next)
        status=message("Audio output changed. Start a new test.","Аудиовыход изменился. Начни новый тест.")
    }
    fun sampleRoute(next:TimingRoute?):Boolean {
        if(next==null)return false
        if(!trial.observe(next.fingerprint)){discard(next);return false}
        setRoute(next);return true
    }
    fun finish(){
        val result=trial.result();stop()
        if(result!=null){
            draft=result
            status=message("Estimated from $sampleCount taps. Save or adjust manually.","Оценка по нажатиям: $sampleCount. Сохрани или скорректируй вручную.")
        }else status=message("Not enough taps. Try again.","Слишком мало нажатий. Попробуй ещё раз.")
    }
    fun begin(){
        sampleCount=0;trial=RouteTapTrial()
        lateinit var metronome:TimingMetronome
        metronome=TimingMetronome(manager){
            if(player===metronome){
                stop();trial=RouteTapTrial();sampleCount=0
                status=message("Audio was interrupted. Start a new test.","Воспроизведение прервано. Начни новый тест.")
            }
        }
        if(metronome.start()){
            player=metronome
            status=message("Listen to the clicks. Tap once per beat.","Слушай щелчки и нажимай один раз на каждый удар.")
        }else status=message("Unable to play the metronome.","Не удалось запустить метроном.")
    }

    val deviceUpdate by rememberUpdatedState<()->Unit>{
        val current=player;val next=current?.route() ?: GameAudioRoute.expected(manager)
        if(current!=null){
            if(next!=null)sampleRoute(next)
            else if(sampleCount>0)discard(null)
        }else if(route?.fingerprint!=next?.fingerprint)discard(next)
    }
    DisposableEffect(manager,lifecycle){
        val callback=GameAudioRoute.watch(manager,handler){deviceUpdate()}
        val lifecycleObserver=LifecycleEventObserver{_,event->
            if(event==Lifecycle.Event.ON_PAUSE || event==Lifecycle.Event.ON_STOP){
                if(player!=null)status=message("Audio was interrupted. Start a new test.","Воспроизведение прервано. Начни новый тест.")
                stop();trial=RouteTapTrial();sampleCount=0
            }
        }
        lifecycle.addObserver(lifecycleObserver)
        onDispose{manager.unregisterAudioDeviceCallback(callback);lifecycle.removeObserver(lifecycleObserver);stop()}
    }
    LaunchedEffect(player){
        val current=player ?: return@LaunchedEffect
        var lastRouted=-1.0
        while(player===current){
            delay(65)
            if(player!==current)return@LaunchedEffect
            val elapsed=current.elapsed()
            val reported=current.route()
            if(sampleRoute(reported))lastRouted=elapsed
            else if(player===current && lastRouted>=0 && elapsed-lastRouted>.18)discard(GameAudioRoute.expected(manager))
            if(player===current && elapsed>11.8)finish()
        }
    }
    val running=player!=null
    AlertDialog(
        modifier=Modifier.testTag("route-timing"),
        onDismissRequest={stop();onClose()},
        title={Text(tr("Audio timing"))},
        text={Column(verticalArrangement=Arrangement.spacedBy(10.dp)){
            Text(route?.label?.ifBlank{null} ?: tr("Current output"),style=MaterialTheme.typography.titleMedium)
            if(route?.key!=null)
                Text(message("Saved for this output. Positive values delay the tiles.","Сохраняется для этого выхода. Положительное смещение задерживает плитки."))
            else
                Text(message("Output identity unavailable. Save uses the original global fallback.","Выход не определён однозначно. Изменение сохранится как общее смещение."))
            Text(message("Audio offset: ${draft.roundToInt()} ms","Смещение звука: ${draft.roundToInt()} мс"))
            Slider(value=draft,onValueChange={draft=(it/5).roundToInt()*5f},enabled=!running,valueRange=-250f..350f,steps=119)
            Text(status.ifBlank{message("Tap along to the clicks, not the screen.","Нажимай в такт щелчкам, не ориентируясь на экран.")})
            LinearProgressIndicator(progress={sampleCount/16f},modifier=Modifier.fillMaxWidth())
            Button(modifier=Modifier.fillMaxWidth().testTag("route-timing-metronome"),onClick={
                val current=player
                if(current==null)begin() else{
                    val next=current.route()
                    if(sampleRoute(next) && trial.tap(next?.fingerprint,current.elapsed())){
                        sampleCount=trial.count
                        if(sampleCount>=16)finish()
                    }
                }
            }){Text(if(running)message("Tap · $sampleCount/16","Нажми · $sampleCount/16")else tr("START METRONOME"))}
            if(running)TextButton(onClick={stop();trial=RouteTapTrial();sampleCount=0;status=""}){Text(tr("Cancel test"))}
            else TextButton(onClick={draft=0f}){Text(tr("Reset to 0 ms"))}
        }},
        confirmButton={TextButton(enabled=!running,onClick={
            val expected=GameAudioRoute.expected(manager)
            if(expected!=null && route?.fingerprint!=expected.fingerprint){discard(expected);return@TextButton}
            GameAudioRoute.save(prefs,route,draft);onClose()
        }){Text(tr("Save calibration"))}},
        dismissButton={TextButton(onClick={stop();onClose()}){Text(tr("Close"))}}
    )
}
