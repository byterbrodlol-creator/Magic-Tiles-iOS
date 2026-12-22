package dev.magictiles.android

/** Port of the six FirstExperienceGuide modules and FirstExperienceState's sorted pipe protocol. */
internal object GuideProgress {
    val topics=linkedMapOf(
        "song" to listOf("import","files","analysis","results","edit","source","find","recognize","save","lyricmode","difficulty","play"),
        "studio" to listOf("studio","tools","map","chartSave","lrc","vion"),
        "multi" to listOf("multi","room","modes","matchsong","share","ready"),
        "appearance" to listOf("appearance","themeStudio","beat","highlights"),
        "profile" to listOf("profile","security","friends"),
        "advanced" to listOf("audio","library","performance","cloud","language"))
    fun parse(value:String)=value.split('|').filter{it.isNotEmpty()}.toSet()
    private fun encode(items:Set<String>)=items.sorted().joinToString("|")
    fun mark(id:String,value:String)=encode(parse(value)+id)
    fun remove(ids:List<String>,value:String)=encode(parse(value)-ids.toSet())
    fun count(ids:List<String>,value:String)=ids.count{it in parse(value)}
    const val storageKey="MT.firstExperience.seen.v1"
}
