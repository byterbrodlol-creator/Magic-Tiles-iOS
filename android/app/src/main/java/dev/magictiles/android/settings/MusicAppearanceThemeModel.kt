package dev.magictiles.android.settings

internal const val MUSIC_THEME_KEY="spectrumTheme"
internal const val MUSIC_THEME_DEFAULT="Classic"
internal const val MUSIC_SWATCH_COLUMNS=3

/** UI identity does not depend on localization, colors or selection. */
internal data class MusicThemeChoice(val key:String,val label:String,val isCustom:Boolean)
internal fun musicThemeChoices(builtIns:List<String>,saved:List<Pair<String,String>>):List<MusicThemeChoice>{
    return builtIns.map{MusicThemeChoice(it,it,false)}+
        saved.distinctBy{it.first.uppercase(java.util.Locale.ROOT)}.take(40).map{(id,title)->MusicThemeChoice("Custom:$id",title,true)}
}
internal fun MusicThemeChoice.matches(value:String):Boolean = if(isCustom)key.equals(value,true)else key==value
