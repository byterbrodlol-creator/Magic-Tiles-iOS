package dev.magictiles.android

import android.net.Uri
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import dev.magictiles.android.game.VionDocuments
import dev.magictiles.android.game.VionImport
import dev.magictiles.android.library.LibraryStore
import kotlinx.coroutines.*

/** The bridge receives only granted content URIs. An external intent never commits
 * library changes unless the recipient explicitly confirms here. */
@Composable internal fun IncomingDocuments(uris:List<Uri>,type:String,onClose:()->Unit) {
    val context=LocalContext.current;val scope=rememberCoroutineScope()
    val isVion=type=="application/vnd.magictiles.vion"
    var candidate by remember(uris){mutableStateOf<VionImport?>(null)}
    var status by remember(uris){mutableStateOf("")};var busy by remember(uris){mutableStateOf(false)}
    var complete by remember(uris){mutableStateOf(false)}
    DisposableEffect(candidate){val item=candidate;onDispose{item?.clean()}}
    AlertDialog(onDismissRequest={if(!busy)onClose()}, title={Text(if(isVion)"Open Vion file" else "Import audio")},
        text={Text(when{
            status.isNotBlank()->status
            candidate!=null -> candidate!!.header.getString("title")+"\n"+(candidate!!.signer?.let{"Signed · $it"}?:"Unsigned legacy file")+"\nImport a local, unranked custom chart?"
            isVion -> "Inspect this file and verify its integrity before importing it."
            else -> "Copy ${uris.size} shared audio file(s) into the local music library?"
        })},confirmButton={TextButton(enabled=!busy,onClick={
            if(complete){onClose();return@TextButton}
            scope.launch{
                busy=true
                try{
                    if(isVion && candidate==null){candidate=VionDocuments.inspect(context,uris.first());status=""}
                    else{
                        if(isVion)VionDocuments.install(context,requireNotNull(candidate))
                        else{
                            val store=LibraryStore.get(context);var imported=0;var failed=0
                            uris.forEach{ try{store.importFile(it);imported++}catch(e:CancellationException){throw e}catch(_:Exception){failed++} }
                            status="Imported: $imported; failed: $failed"
                        }
                        if(isVion)status="Vion chart imported";complete=true
                    }
                }catch(e:CancellationException){throw e}catch(e:Exception){status=e.localizedMessage?:"Could not read the file";complete=true}
                finally{busy=false}
            }
        }){Text(if(complete)"Done" else if(isVion && candidate==null)"Inspect" else "Import")}},
        dismissButton={if(!complete)TextButton(onClose,enabled=!busy){Text("Cancel")}})
}
