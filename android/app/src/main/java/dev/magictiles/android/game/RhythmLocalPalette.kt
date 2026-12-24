package dev.magictiles.android.game

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.util.Base64
import androidx.compose.runtime.*
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import coil.Coil
import coil.request.CachePolicy
import coil.request.ImageRequest
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.player.LyricTimeline
import dev.magictiles.android.settings.tr
import androidx.compose.ui.platform.LocalConfiguration
import kotlin.math.max

private val profileID=Regex("[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}")
private val colorHex=Regex("#[0-9a-fA-F]{6}")

/** Only project the already verified local profile the existing account state has supplied. */
@Composable internal fun rhythmProfilePalette(profile:JSONObject?):GamePalette?{
    val owner=profile?.optString("id")?.takeIf{profileID.matches(it)}?:return null
    val revision=profile.optInt("revision")
    val appearance=profile.optString("appearance").take(2048)
    val symbol=profile.optString("avatar","music.note")
    val jpeg=profile.optString("avatarJpeg").takeIf{it.length in 1..32768}
    val result by key(owner,revision,appearance,symbol,jpeg){
        produceState<GamePalette?>(null,owner,revision,appearance,symbol,jpeg){
            value=withContext(Dispatchers.Default){
                val fields=runCatching{JSONObject(appearance)}.getOrNull()
                fun savedColor(name:String):Color?=fields?.optString(name)?.takeIf{colorHex.matches(it)}?.let{
                    Color(android.graphics.Color.parseColor(it))
                }
                val image=jpeg?.let(::paletteAvatar)
                try{GameLooks.settingsProfilePalette(owner,symbol,image,savedColor("primary"),savedColor("secondary"))}
                finally{image?.recycle()}
            }
        }
    }
    return result
}

private fun paletteAvatar(value:String):Bitmap?=runCatching{
    val raw=Base64.decode(value,Base64.DEFAULT)
    if(raw.size !in 3..24576 || raw[0]!=0xff.toByte() || raw[1]!=0xd8.toByte())return null
    val opt=BitmapFactory.Options().apply{inJustDecodeBounds=true}
    BitmapFactory.decodeByteArray(raw,0,raw.size,opt)
    if(opt.outWidth !in 1..4096||opt.outHeight !in 1..4096)return null
    opt.inJustDecodeBounds=false
    opt.inSampleSize=1
    while(max(opt.outWidth,opt.outHeight)/opt.inSampleSize>64)opt.inSampleSize*=2
    BitmapFactory.decodeByteArray(raw,0,raw.size,opt)
}.getOrNull()

/** Preview palette from an existing device cover only. Never fetch song metadata or a provider cover. */
@Composable internal fun rhythmSettingsArtwork(uri:String?,active:Boolean):GamePalette?{
    val context=LocalContext.current
    val source=remember(uri,active){uri?.takeIf{active}?.let(Uri::parse)?.takeIf{it.scheme=="file"}}
    val palette by key(source){produceState<GamePalette?>(null,source){
        if(source!=null){
            val request=ImageRequest.Builder(context).data(source).size(64).allowHardware(false)
                .networkCachePolicy(CachePolicy.DISABLED).build()
            val thumbnail=(Coil.imageLoader(context).execute(request).drawable as? android.graphics.drawable.BitmapDrawable)?.bitmap
            if(thumbnail!=null)value=withContext(Dispatchers.Default){GameLooks.artwork(thumbnail)}
        }
    }}
    return palette
}


internal data class RhythmLocalLyricNotice(val timing:String,val count:Int)
private data class LocalLyricStats(val timed:Boolean,val linked:Int,val total:Int,val highlights:Int)

/** Settings reads only the selected entry already in the device's library. */
@Composable internal fun rhythmLocalLyricsNotice(store:LibraryStore,trackId:String?):RhythmLocalLyricNotice?{
    if(trackId==null)return null
    val context=LocalContext.current
    val source by remember(store,trackId){store.observeLyrics(trackId)}.collectAsState(null)
    val raw=source?.takeIf{it.isNotBlank()}?:return null
    val stats by key(trackId,raw){produceState<LocalLyricStats?>(null,trackId,raw){
        value=withContext(Dispatchers.Default){
            val score=GameLyricScore(LyricTimeline.parse(raw))
            val timed=score.lines.any{it.at!=null}
            val linked=if(timed)score.lines.mapIndexed{index,line->
                score.words[index].count{word->
                    line.cues.lastOrNull{cue->word.first>=cue.start&&word.first<cue.end}?.linked==true
                }
            }.sum() else 0
            LocalLyricStats(timed,linked,score.words.sumOf{it.size},semanticLyricNoticeCount(context,score))
        }
    }}
    val sample=stats?:return null
    val summary=when{
        !sample.timed->tr("Plain lyrics need timestamps before playback.")
        sample.linked==0->tr("Line timing only · original visual word sequence, not recognized word times. Improve timing locally to link audio.")
        LocalConfiguration.current.locales[0].language=="ru"->"Метки слов: ${sample.linked}/${sample.total} · остальные слова показываются по визуальной последовательности."
        else->"Word timestamps: ${sample.linked}/${sample.total} · unlinked lines use original visual sequence."
    }
    return RhythmLocalLyricNotice(summary,sample.highlights)
}
