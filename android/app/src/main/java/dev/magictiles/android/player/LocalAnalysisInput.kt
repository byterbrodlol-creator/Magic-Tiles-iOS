package dev.magictiles.android.player

import android.content.Context
import android.net.Uri
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import dev.magictiles.android.model.Track
import dev.magictiles.android.sources.CloudStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File

/**
 * Analysis never opens the app's cloud ContentProvider or its transient range cache.
 * Catalog identity is kept separately from the verified, complete local decoder input.
 */
internal object LocalAnalysisInput {
    suspend fun resolve(context:Context,raw:String,id:String):Uri? {
        val ctx=context.applicationContext
        if(supportsLocalCrossfade(raw,id,ctx.packageName))return Uri.parse(raw)
        if(!indexedPinCandidate(raw,id,ctx.packageName))return null
        return withContext(Dispatchers.IO){
            runCatching{
                val store=CloudStore.get(ctx)
                val index=store.byId(id) ?: return@runCatching null
                if(index.uri!=raw || store.slot(index.slot)==null || index.entry.size<=0)return@runCatching null
                val verified=completeOfflinePin(File(ctx.noBackupFilesDir,"cloud-pins"),store.pinned(index),index.entry.size)
                // A re-index/disconnect in flight should not promote an obsolete path.
                if(verified!=null && store.byId(id)==index && store.slot(index.slot)!=null)Uri.fromFile(verified) else null
            }.getOrNull()
        }
    }
}

/** Cloud I/O is look-up only, off the UI thread, and occurs only when showing an action menu. */
@Composable internal fun rememberLocalAnalysisAvailable(track:Track?,whenNeeded:Boolean):Boolean{
    if(track==null)return false
    val ctx=LocalContext.current.applicationContext
    if(supportsLocalCrossfade(track.uri,track.id,ctx.packageName))return true
    if(!whenNeeded || !indexedPinCandidate(track.uri,track.id,ctx.packageName))return false
    var available by remember(ctx,track.id,track.uri){mutableStateOf(false)}
    LaunchedEffect(ctx,track.id,track.uri){available=LocalAnalysisInput.resolve(ctx,track.uri,track.id)!=null}
    return available
}
