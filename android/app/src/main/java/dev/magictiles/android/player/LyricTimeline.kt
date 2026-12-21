package dev.magictiles.android.player

internal data class WordCue(val at:Long,val start:Int,val end:Int,val linked:Boolean=true)
internal data class LyricLine(val at:Long?,val text:String,val cues:List<WordCue> = emptyList())
internal object LyricTimeline {
    private val tag=Regex("""\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]""")
    private val offset=Regex("""\[offset\s*:\s*([+-]?\d+)\]""",RegexOption.IGNORE_CASE)
    private val info=Regex("""^\[[a-zA-Z]+:.*\]$""")
    private val word=Regex("""<~?(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?>""")
    private fun time(match:MatchResult):Long {val (m,s,f)=match.destructured
        return m.toLong()*60_000+s.toLong()*1000+f.padEnd(3,'0').take(3).toLong()}
    fun parse(source:String):List<LyricLine>{
        val shift=offset.find(source)?.groupValues?.get(1)?.toLongOrNull()?.takeIf{it in -86_400_000L..86_400_000L} ?: 0L
        val lines=source.trimStart('\uFEFF').lineSequence().map{it.trim()}.filter{it.isNotBlank()}.toList()
        val timed=lines.flatMap { line ->
            val tags=tag.findAll(line).filter{it.groupValues[2].toInt()<60}.toList();if(tags.isEmpty())return@flatMap emptyList()
            val raw=tag.replace(line,"")
            val inline=word.findAll(raw).filter{it.groupValues[2].toInt()<60}.toList();val text=StringBuilder();val markers=ArrayList<Pair<Long,Int>>()
            var at=0
            for(mark in inline){text.append(raw.substring(at,mark.range.first));markers.add(time(mark) to text.length);at=mark.range.last+1}
            text.append(raw.substring(at))
            val display=text.toString();val original=time(tags.first())
            tags.map{position->
                val ms=time(position)
                val cues=markers.mapIndexedNotNull{i,(start,index)->
                    val end=markers.getOrNull(i+1)?.second ?: text.length
                    if(end<=index)null else WordCue((start+ms-original+shift).coerceAtLeast(0),index,end,!inline[i].value.startsWith("<~"))
                }
                LyricLine((ms+shift).coerceAtLeast(0),display,cues)
            }
        }
        return if(timed.isNotEmpty())timed.sortedBy{it.at} else lines.filterNot(info::matches).map{LyricLine(null,it)}
    }
    fun active(lines:List<LyricLine>, position:Long):Int{
        var lo=0;var hi=lines.size
        while(lo<hi){val mid=(lo+hi) ushr 1;val at=lines[mid].at ?: return -1;if(at<=position)lo=mid+1 else hi=mid}
        return lo-1
    }
}
