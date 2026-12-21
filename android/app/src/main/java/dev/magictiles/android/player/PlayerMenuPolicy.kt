package dev.magictiles.android.player

internal enum class PlayerMenuItem(val key:String){
    Mix("Offline shuffle queue"),Fade("Smart Crossfade"),Playlist("Add to playlist"),
    Favorite("Favorites"),Edit("Edit song"),Library("Music library"),Settings("Settings")
}
internal data class PlayerMenuEntry(val action:PlayerMenuItem,val enabled:Boolean=true)

/** Matches the non-Archive action order in MusicAppearance.swift. Online previews are never persisted by these rows. */
internal fun applePlayerActions(upcoming:Int,canEdit:Boolean,canFade:Boolean,temporary:Boolean,
    hasLibrary:Boolean,hasSettings:Boolean,verifiedWave:Boolean=false):List<PlayerMenuEntry> = buildList{
    fun entry(action:PlayerMenuItem,enabled:Boolean=true){add(PlayerMenuEntry(action,enabled))}
    if(!temporary){
        entry(PlayerMenuItem.Mix,upcoming>=2)
        if(canFade)entry(PlayerMenuItem.Fade)
        if(canEdit){entry(PlayerMenuItem.Playlist);entry(PlayerMenuItem.Favorite);entry(PlayerMenuItem.Edit)}
    }else if(verifiedWave)entry(PlayerMenuItem.Favorite)
    if(hasLibrary)entry(PlayerMenuItem.Library)
    if(hasSettings)entry(PlayerMenuItem.Settings)
}
