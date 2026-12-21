package dev.magictiles.android.player

import dev.magictiles.android.model.isEphemeralTrackId

import java.io.File
import java.net.URI
import java.util.Locale

/** Single predicate for deck, player menu, and library action. The deck never probes streaming audio. */
internal fun supportsLocalCrossfade(raw:String,trackId:String,appPackage:String):Boolean {
    if(trackId.isEphemeralTrackId() || trackId.startsWith("cloud-"))return false
    val parsed=runCatching{URI(raw)}.getOrNull() ?: return false
    if(parsed.rawPath.isNullOrBlank())return false
    return when(parsed.scheme?.lowercase(Locale.ROOT)){
        "file" -> parsed.rawAuthority.isNullOrEmpty() && parsed.rawPath.startsWith("/")
        "content" -> parsed.authority?.substringAfterLast('@')?.let{it.isNotBlank() && !it.equals("$appPackage.cloud",true)}==true
        "android.resource" -> !parsed.rawAuthority.isNullOrBlank()
        else -> false
    }
}


/** Only this app's exact indexed URI is eligible for a separately verified offline pin. */
internal fun indexedPinCandidate(raw:String,trackId:String,appPackage:String):Boolean {
    if(!trackId.startsWith("cloud-"))return false
    val inUri=runCatching{URI(raw)}.getOrNull() ?: return false
    return inUri.scheme=="content" && inUri.rawAuthority=="$appPackage.cloud" &&
        inUri.rawPath=="/track/$trackId" && inUri.rawQuery==null && inUri.rawFragment==null
}
internal fun completeOfflinePin(root:File,candidate:File?,expectedBytes:Long):File?{
    if(candidate==null || expectedBytes<=0)return null
    return runCatching{
        val file=candidate.canonicalFile
        file.takeIf{it.parentFile==root.canonicalFile && it.isFile && it.canRead() && it.length()==expectedBytes}
    }.getOrNull()
}
