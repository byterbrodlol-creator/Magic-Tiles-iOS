package dev.magictiles.android.game

import android.content.Context
import android.content.SharedPreferences
import android.media.AudioAttributes as PlatformAudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.AudioRouting
import android.media.AudioTrack
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.annotation.RequiresApi
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import kotlinx.coroutines.flow.MutableStateFlow
import java.util.concurrent.atomic.AtomicReference

internal object GameAudioRoute {
    val attributes=PlatformAudioAttributes.Builder().setUsage(PlatformAudioAttributes.USAGE_GAME)
        .setContentType(PlatformAudioAttributes.CONTENT_TYPE_MUSIC).build()
    fun preferences(context:Context)=context.getSharedPreferences("rhythm-game",Context.MODE_PRIVATE)
    fun offset(prefs:SharedPreferences,route:TimingRoute?,legacy:Float=prefs.getFloat(RouteOffset.LEGACY,0f))=
        RouteOffset.offset(route,legacy){key->if(prefs.contains(key))prefs.getFloat(key,legacy)else null}
    fun save(prefs:SharedPreferences,route:TimingRoute?,offset:Float){
        prefs.edit().putFloat(RouteOffset.key(route) ?: RouteOffset.LEGACY,RouteOffset.normalize(offset)).apply()
    }
    fun describe(device:AudioDeviceInfo?):TimingRoute?=describe(listOfNotNull(device))
    private fun describe(devices:List<AudioDeviceInfo>):TimingRoute?=TimingRoute.from(devices.map{d->
        val address=if(Build.VERSION.SDK_INT>=28)stableAddress(d).takeIf{it.isNotBlank()}else null
        val token=when(d.type){
            // Built-in logical ports and analogue jacks do not expose a peripheral serial.
            AudioDeviceInfo.TYPE_BUILTIN_SPEAKER,AudioDeviceInfo.TYPE_BUILTIN_EARPIECE,
            AudioDeviceInfo.TYPE_WIRED_HEADSET,AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
            AudioDeviceInfo.TYPE_BUILTIN_SPEAKER_SAFE->"port"
            else->address
        }
        TimingPort(d.type,token,d.id,d.productName.toString())
    })
    @RequiresApi(28) private fun stableAddress(device:AudioDeviceInfo)=runCatching{device.address}.getOrDefault("")
    fun expected(manager:AudioManager):TimingRoute?{
        if(Build.VERSION.SDK_INT>=33)return runCatching{describe(predicted(manager))}.getOrNull()
        // Before API 33 the device list is availability, not routing. Only use it
        // when there is no competing external output. The real AudioTrack is
        // observed when the user explicitly starts the game or calibration.
        val ports=runCatching{manager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)}.getOrDefault(emptyArray())
        val speakers=ports.filter{it.type==AudioDeviceInfo.TYPE_BUILTIN_SPEAKER || it.type==AudioDeviceInfo.TYPE_BUILTIN_SPEAKER_SAFE}
        return if(speakers.size==1 && ports.all{it in speakers || it.type==AudioDeviceInfo.TYPE_BUILTIN_EARPIECE})describe(speakers)else null
    }
    @RequiresApi(33) private fun predicted(manager:AudioManager)=manager.getAudioDevicesForAttributes(attributes)
    fun watch(manager:AudioManager,handler:Handler,onUpdate:()->Unit):AudioDeviceCallback{
        val callback=object:AudioDeviceCallback(){
            override fun onAudioDevicesAdded(addedDevices:Array<AudioDeviceInfo>)=onUpdate()
            override fun onAudioDevicesRemoved(removedDevices:Array<AudioDeviceInfo>)=onUpdate()
        }
        manager.registerAudioDeviceCallback(callback,handler)
        return callback
    }
}

/** Observe the real Media3 output through the published AudioTrackProvider hook, not reflection. */
@OptIn(UnstableApi::class)
internal class GameRouteMonitor {
    private val live=AtomicReference<AudioTrack?>()
    private val main=Handler(Looper.getMainLooper())
    private var registered:AudioTrack?=null
    private var closed=false
    val actual=MutableStateFlow<TimingRoute?>(null)
    private val listener=AudioRouting.OnRoutingChangedListener{update()}
    fun update(){
        if(closed)return
        val track=live.get() ?: return
        val route=GameAudioRoute.describe(runCatching{track.routedDevice}.getOrNull())
        if(route!=null)actual.value=route
    }
    private fun watch(track:AudioTrack){
        live.set(track)
        main.post{
            if(closed || live.get()!==track)return@post
            registered?.let{runCatching{it.removeOnRoutingChangedListener(listener)}}
            registered=track
            runCatching{track.addOnRoutingChangedListener(listener,main)}
            update()
        }
    }
    fun renderer(context:Context)=object:DefaultRenderersFactory(context){
        override fun buildAudioSink(context:Context,enableFloatOutput:Boolean,enableAudioTrackPlaybackParams:Boolean):AudioSink =
            DefaultAudioSink.Builder(context).setEnableFloatOutput(enableFloatOutput)
                .setEnableAudioTrackPlaybackParams(enableAudioTrackPlaybackParams)
                .setAudioTrackProvider{config,attributes,id->
                    DefaultAudioSink.AudioTrackProvider.DEFAULT.getAudioTrack(config,attributes,id).also(::watch)
                }.build()
    }
    fun close(){
        closed=true;live.set(null)
        registered?.let{runCatching{it.removeOnRoutingChangedListener(listener)}};registered=null
    }
}
