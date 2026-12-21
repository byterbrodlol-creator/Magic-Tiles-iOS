package dev.magictiles.android.player

import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import dev.magictiles.android.model.Track
import dev.magictiles.android.settings.AccountClient
import dev.magictiles.android.wave.WavePreviewSaves
import dev.magictiles.android.wave.WaveSaveState

/** Do not infer export permission from a Media3 media ID, title or URI alone. */
@Composable internal fun wavePlayerSaveState(track:Track?):WaveSaveState?{
    if(track==null||!track.id.startsWith("wave-temp:telegram:"))return null
    val context=LocalContext.current.applicationContext
    val saves=remember(context){WavePreviewSaves.get(context)}
    // One flow invalidates grant/alias changes, the second removes old account state even if the player is still mounted.
    val change by saves.changes.collectAsState()
    val owner by remember(context){AccountClient.get(context).profile}.collectAsState()
    return remember(saves,track.id,track.uri,change,owner){saves.state(track)}
}
