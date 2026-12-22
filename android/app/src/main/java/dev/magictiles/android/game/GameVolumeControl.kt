package dev.magictiles.android.game

import android.content.Context
import android.content.SharedPreferences
import android.os.Handler
import android.os.Looper
import androidx.compose.foundation.layout.*
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.media3.exoplayer.ExoPlayer
import dev.magictiles.android.settings.tr
import java.text.NumberFormat

/** Same app-owned float as SettingsDetailLevel and FadeDeck; not STREAM_MUSIC. */
internal class GameVolumePreference(context:Context):GamePlaybackGain.Source {
    private val prefs=context.applicationContext.getSharedPreferences("magic.settings",Context.MODE_PRIVATE)

    override fun read():Float {
        val raw=try{prefs.getFloat("volume",1f)}catch(_:ClassCastException){1f}
        return GamePlaybackGain.normalize(raw)
    }
    fun write(value:Float){
        val gain=GamePlaybackGain.normalize(value)
        if(gain!=read())prefs.edit().putFloat("volume",gain).apply()
    }
    override fun watch(onChanged:Runnable):Runnable{
        val listener=SharedPreferences.OnSharedPreferenceChangeListener{_,key->
            if(key=="volume"||key==null)onChanged.run()
        }
        prefs.registerOnSharedPreferenceChangeListener(listener)
        return Runnable{prefs.unregisterOnSharedPreferenceChangeListener(listener)}
    }
}

@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
internal fun observeGamePlayerGain(player:ExoPlayer,prefs:GameVolumePreference):GamePlaybackGain{
    val owner=player.applicationLooper
    check(Looper.myLooper()===owner)
    val handler=Handler(owner)
    return GamePlaybackGain.attach(prefs,object:GamePlaybackGain.Owner{
        override fun isCurrent()=Looper.myLooper()===owner
        override fun post(action:Runnable){handler.post(action)}
    },{player.volume=it},player.volume)
}

@Composable internal fun GameMusicVolume(spectrum:Boolean,accent:Color){
    val app=LocalContext.current.applicationContext
    val gain=remember(app){GameVolumePreference(app)}
    var value by remember(gain){mutableFloatStateOf(gain.read())}
    val title=tr("Music volume")
    val locale=LocalConfiguration.current.locales[0]
    val percent=remember(locale){NumberFormat.getPercentInstance(locale).apply{maximumFractionDigits=0}}
    DisposableEffect(gain){
        val remove=gain.watch(Runnable{value=gain.read()})
        value=gain.read()
        onDispose{remove.run()}
    }
    Column(Modifier.fillMaxWidth(),verticalArrangement=Arrangement.spacedBy(4.dp)){
        Row(verticalAlignment=Alignment.CenterVertically){
            Text(title,Modifier.weight(1f),fontSize=15.sp,color=Color.White,fontWeight=FontWeight.SemiBold)
            Text(percent.format(value.toDouble()),Modifier.clearAndSetSemantics{},fontSize=13.sp,color=Color.White.copy(alpha=.65f))
        }
        GameFxSlider(title,value,0f..1f,accent,spectrum,{next->
            gain.write(next)
            value=gain.read()
        },{})
    }
}
