package dev.magictiles.android.player

import kotlin.math.max

/** Prepared once per lyric revision. This timing is presentation-only; never saved to an LRC. */
internal class PlaybackLyrics private constructor(val lines:List<LyricLine>,private val ends:LongArray,val words:List<List<WordCue>>){
    val hasVisualWords=words.any{row->row.isNotEmpty() && row.none{it.linked}}
    fun visibleAt(position:Long):Int {
        val i=LyricTimeline.active(lines,position)
        return if(i>=0 && lines[i].text.isNotBlank() && position<ends[i])i else -1
    }
    fun highlightedEnd(index:Int,position:Long):Int{
        val cues=words.getOrNull(index) ?: return 0
        var lo=0;var hi=cues.size
        while(lo<hi){val mid=(lo+hi) ushr 1;if(cues[mid].at<=position)lo=mid+1 else hi=mid}
        return cues.getOrNull(lo-1)?.end ?: 0
    }

    companion object{
        private val token=Regex("""[^\p{Z}\s]+""")
        fun parse(source:String):PlaybackLyrics{
            val lines=LyricTimeline.parse(source)
            val ends=LongArray(lines.size){i->displayEnd(lines,i)}
            return PlaybackLyrics(lines,ends,lines.mapIndexed{i,line->prepare(line,ends[i])})
        }
        private fun displayEnd(lines:List<LyricLine>,i:Int):Long{
            val line=lines[i];val start=line.at ?: return 0
            if(line.text.isBlank())return start
            val count=token.findAll(line.text).count()
            val next=lines.getOrNull(i+1)?.at
            val bound=minOf(start+30_000,next ?: Long.MAX_VALUE)
            var lastWord=start
            for(cue in line.cues)if(cue.linked && cue.at in lastWord until bound)lastWord=cue.at
            val estimate=max((1800L+count*460L).coerceIn(3000,8000),lastWord-start+350)
            return if(next==null || next-start>max(8000,estimate+3000))start+estimate else next
        }
        private fun prepare(line:LyricLine,end:Long):List<WordCue>{
            val start=line.at ?: return emptyList()
            if(end<=start || line.text.isBlank())return emptyList()
            val ranges=token.findAll(line.text).map{it.range}.toList()
            val cues=line.cues
            fun blank(from:Int,to:Int)=from<=to && line.text.substring(from,to).isBlank()
            // Preserve explicit, monotonic ranges even for scripts without word spaces.
            if(cues.any{it.linked} && cues.all{it.at in start until end} &&
                cues.zipWithNext().all{(a,b)->a.at<=b.at && blank(a.end,b.start)} &&
                blank(0,cues.first().start) && blank(cues.last().end,line.text.length)){
                var last=start
                return cues.map{cue->
                    // A shared tag is never promoted to an independent word onset.
                    if(cue.linked){last=cue.at;cue}else cue.copy(at=last)
                }
            }
            // Partial/malformed timings must not drop words or fabricate aligned onsets.
            // Retain a confirmed group only when it bounds the beginning of a real token.
            val safe=mutableListOf<WordCue>()
            var last=start
            for(r in ranges){
                val cue=cues.firstOrNull{
                    it.linked && it.at>=last && it.at<end && it.start<=r.first && it.end>r.first && blank(it.start,r.first)
                }
                if(cue!=null)last=cue.at
                safe+=WordCue(last,r.first,r.last+1,cue!=null)
            }
            if(safe.any{it.linked})return safe
            // The iOS line-only musical stagger is cosmetic and labelled as such.
            val weights=ranges.map{r->line.text.codePointCount(r.first,r.last+1).coerceIn(2,12)}
            val span=end-start;val total=weights.sum().coerceAtLeast(1)
            var elapsed=0
            return ranges.mapIndexed{i,r->
                val at=start+span*elapsed/total;elapsed+=weights[i]
                WordCue(at,r.first,r.last+1,linked=false)
            }
        }
    }
}
