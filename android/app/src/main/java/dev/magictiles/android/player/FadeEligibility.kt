package dev.magictiles.android.player

import java.net.URI
import java.util.Locale

/** Single predicate for deck, player menu, and library action. The deck never probes streaming audio. */
internal fun supportsLocalCrossfade(raw:String,trackId:String,appPackage:String):Boolean {
    if(trackId.startsWith("wave-temp:"))return false
    val parsed=runCatching{URI(raw)}.getOrNull() ?: return false
    if(parsed.rawPath.isNullOrBlank())return false
    return when(parsed.scheme?.lowercase(Locale.ROOT)){
        "file" -> parsed.rawAuthority.isNullOrEmpty() && parsed.rawPath.startsWith("/")
        "content" -> !parsed.rawAuthority.isNullOrBlank() && !parsed.rawAuthority.equals("$appPackage.cloud",true)
        "android.resource" -> !parsed.rawAuthority.isNullOrBlank()
        else -> false
    }
}
