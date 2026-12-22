package dev.magictiles.android.settings

internal enum class SettingsCategory(val key:String,val title:String) {
    Lyrics("lyrics","Lyrics"), Crossfade("crossfade","Smart Crossfade"),
    Timer("timer","Offline sleep timer"), Audio("audio","Audio & haptics"),
    Startup("launch","Startup"), LockScreen("lockScreen","Lock Screen"),
    Performance("performance","Performance"), Cloud("cloud","CLOUD"),
    Telegram("telegram","Telegram"), Help("help","Help"), Language("language","Language");
    val opensSources get()=this==Cloud||this==Telegram
}

internal data class SettingsSection(val title:String,val rows:List<SettingsCategory>)
internal fun settingsSections(apple:Boolean):List<SettingsSection> {
    return listOf(
        SettingsSection("Personalize",listOf(SettingsCategory.Lyrics)),
        SettingsSection("Playback",listOf(SettingsCategory.Crossfade,SettingsCategory.Timer,SettingsCategory.Audio)),
        SettingsSection("System",buildList{
            add(SettingsCategory.Startup);add(SettingsCategory.LockScreen)
            if(!apple)add(SettingsCategory.Performance)
            add(SettingsCategory.Cloud);add(SettingsCategory.Telegram)
            add(SettingsCategory.Language) // Android uses an in-app language selector.
            add(SettingsCategory.Help)
        })
    )
}

internal val settingsSleepPresets=listOf(0,5,15,30,60)
internal fun settingsTimerMinutes(deadline:Long,now:Long,selectionDeadline:Long,selected:Int):Int{
    if(deadline<=now)return 0
    // Keep the configured preset highlighted while its timer is running.
    // Other playback surfaces only persist a deadline: show the estimated remaining minutes there.
    if(deadline==selectionDeadline&&selected in settingsSleepPresets&&selected!=0)return selected
    val millis=(deadline-now).coerceIn(1,3_600_000L)
    return ((millis+59_999L)/60_000L).toInt()
}
