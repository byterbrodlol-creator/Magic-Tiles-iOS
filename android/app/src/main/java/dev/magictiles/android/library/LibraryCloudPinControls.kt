package dev.magictiles.android.library

import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import dev.magictiles.android.model.Track
import dev.magictiles.android.sources.CloudPinTarget
import dev.magictiles.android.sources.CloudStore
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

internal enum class LibraryPinAction(val label:String){
    Keep("Cloud pin"),Remove("Cloud unpin"),Cancel("Cloud cancel pin")
}
internal fun libraryPinAction(pinned:Boolean,active:Boolean)=when{
    active->LibraryPinAction.Cancel
    pinned->LibraryPinAction.Remove
    else->LibraryPinAction.Keep
}
internal data class LibraryPinControl(
    val action:LibraryPinAction?,val enabled:Boolean,val active:Boolean,val failed:Boolean,
    val activate:()->Unit,val dismissError:()->Unit
)

/** UI reuses the provider's existing pin/unpin entry points and never fetches on discovery. */
@Composable internal fun rememberLibraryPinControl(track:Track):LibraryPinControl {
    val context=LocalContext.current
    val store=remember(context){CloudStore.get(context)}
    val scope=rememberCoroutineScope()
    var target by remember(track.id,track.uri){mutableStateOf<CloudPinTarget?>(null)}
    var running by remember(track.id){mutableStateOf<Job?>(null)}
    var failed by remember(track.id){mutableStateOf(false)}
    LaunchedEffect(track.id,track.uri){
        target=try{store.libraryPinTarget(track)}catch(e:CancellationException){throw e}
        catch(_:Exception){null}
    }
    fun activate(){
        if(running!=null){running?.cancel();return}
        val expected=target?:return
        failed=false
        val job=scope.launch(start=CoroutineStart.LAZY){
            try{
                val actual=store.libraryPinTarget(track)?:error("Cloud track changed")
                if(actual!=expected){target=actual;return@launch}
                if(actual.pinned)store.releaseOffline(actual.slot,track.id)
                else {
                    require(actual.canKeep)
                    store.keepOffline(actual.slot,track.id)
                }
                // Files may have just changed from raw document to app provider or back.
                target=store.libraryPinTarget(LibraryStore.get(context).findTrack(track.id)?:track)
            }catch(e:CancellationException){throw e}
            catch(_:Exception){failed=true}
            finally{running=null}
        }
        running=job
        job.start()
    }
    val pinned=target
    return LibraryPinControl(
        action=if(running!=null)LibraryPinAction.Cancel else pinned?.let{libraryPinAction(it.pinned,false)},
        enabled=running!=null||pinned?.let{it.pinned||it.canKeep}==true,
        active=running!=null,failed=failed,activate=::activate,dismissError={failed=false}
    )
}
