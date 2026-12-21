package dev.magictiles.android.sources

internal enum class OAuthIntent { NEW_SOURCE, RECONNECT_READ, ALLOW_WRITE }

/** Decide only after a provider-supplied identity has been obtained from the successful exchange. */
internal object CloudRenewal {
    fun confirm(
        target:CloudSlot, provider:String, retainedPrincipal:String,
        verifiedPrincipal:String, retainedClientId:String?, responseClientId:String?,
        intent:OAuthIntent, writeGranted:Boolean
    ):Boolean {
        require(intent!=OAuthIntent.NEW_SOURCE){"No local source to reconnect"}
        require(provider==target.kind){"Sign in with the provider for this source"}
        require(retainedPrincipal.isNotBlank() && verifiedPrincipal==retainedPrincipal){
            "Use the same cloud account. The existing source and offline copies were not changed."
        }
        if(provider!="Google Drive") require(!retainedClientId.isNullOrBlank() && responseClientId==retainedClientId){
            "Use the registered client for this source. The authorization was not saved."
        }
        if(intent==OAuthIntent.ALLOW_WRITE)require(writeGranted){"Write access was not granted"}
        // Reconnecting read access never silently restores previously granted backup writes.
        return intent==OAuthIntent.ALLOW_WRITE
    }
}
