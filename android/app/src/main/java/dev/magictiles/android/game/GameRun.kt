package dev.magictiles.android.game

import kotlin.math.*

internal class GameRun(val tiles: List<Tile>, val duration:Double,private val matchMode:MatchMode?=null) {
    // Output-only UI events: never consulted by chart selection, timing or judgment.
    val boardImpacts = BoardImpactLog()
    var clock = -1.3
        private set
    var score = 0
        private set
    var combo = 0
        private set
    var chain = 0
        private set
    var misses = 0
        private set
    var skipped=0;private set
    var contacts=0;private set
    var timingSum=0.0;private set
    var timingCount=0;private set
    val hasValidHold get()=holds.isNotEmpty()
    var perfect = 0
        private set
    var great = 0
        private set
    var cool = 0
        private set
    var continues = 0
        private set
    var maxCombo = 0
        private set
    var lap = 0
        private set
    var failed = false
        private set
    var failedNote:Int?=null
        private set
    var feedback=""
        private set
    var feedbackTime=-10.0
        private set
    var judgmentCue:RhythmJudgmentCue?=null
        private set
    var shield=0.0
        private set
    private var next=0
    private val judged=HashSet<Int>()
    private data class Contact(val note:Tile,var start:Double,val end:Double,val rating:Int,val timingMs:Double,var x:Double,var y:Double,var tracked:Double)
    private val holds=HashMap<Long,Contact>()
    private data class SuspendedHold(val hold:Contact,val at:Double)
    private val suspended=HashMap<Int,SuspendedHold>()
    private var missedAtAudioEnd=false
    val rate get() = when(lap){0->1.0;1->1.25;else->min(2.0,1.40+(lap-2)*.15+(clock/duration).coerceIn(0.0,1.0)*.15)}
    val progress get() = ((lap+(clock/duration).coerceIn(0.0,1.0))/2).coerceIn(0.0,1.0)
    val stage get() = when(lap){0->"STARS";1->"CROWNS";else->"ENDLESS · ${lap-1}"}
    private fun nearby():Sequence<Tile> {
        var start=0
        var end=tiles.size
        while(start<end){
            val midpoint=start+(end-start)/2
            if(tiles[midpoint].time<clock-8)start=midpoint+1 else end=midpoint
        }
        return tiles.subList(start,tiles.size).asSequence().takeWhile{it.time<clock+8}
    }
    fun visible():List<Tile> = nearby()
        .filter{(it.id !in judged || it.id==failedNote) && it.bottom(clock)>=0 && it.top(clock)<=1}.toList()
    fun held(id:Int) = holds.values.firstOrNull{it.note.id==id}?.let{it.note.fraction(clock,it.y)}
        ?:suspended[id]?.let{it.hold.note.fraction(it.at,it.hold.y)}
    private fun label(s:String,cue:RhythmJudgmentCue?=null){feedback=s;feedbackTime=clock;judgmentCue=cue}
    private fun resetCombo(){combo=0;chain=0}
    private fun fail(id:Int?) {
        if(failed) return
        failed=true;failedNote=id;misses++;resetCombo()
        if(matchMode!=null){id?.let(judged::add);holds.values.forEach{judged.add(it.note.id)}}
        holds.clear();suspended.clear();label("MISS")
    }
    private fun award(tile:Tile,rating:Int,timingMs:Double,x:Double,y:Double,bonus:Int=0) {
        if(!judged.add(tile.id)) return
        suspended.remove(tile.id)
        score+=rating+bonus;combo++;maxCombo=max(maxCombo,combo)
        timingSum+=timingMs;timingCount++
        when(rating){3->perfect++;2->great++;else->cool++}
        chain=if(rating==3) chain+1 else 0
        label(when(rating){3->"PERFECT";2->"GREAT";else->"COOL"},RhythmJudgmentCue(timingMs,rating+bonus,clock,rate))
        boardImpacts.record(tile.lane, x, y, clock, rate, feedback)
    }
    fun step(t:Double,elapsed:Double) {
        if(failed&&matchMode==null) return
        clock=t
        val protected=shield>0
        if(clock>=0) shield=max(0.0,shield-elapsed)
        for((finger,h) in holds.toMap()) {
            val at=min(clock,h.end)
            if(!h.note.contains(at,h.x,h.y,.004)) finishHold(finger,true)
            else {
                h.tracked=max(h.tracked,h.note.fraction(at,h.y))
                if(clock>=h.end) finishHold(finger,false)
            }
        }
        while(next<tiles.size) {
            val tile=tiles[next]
            if(tile.id in judged){next++;continue}
            if(tile.top(clock)<1 || holds.values.any{it.note.id==tile.id}) break
            if(protected||failed){judged+=tile.id;suspended.remove(tile.id);misses++;if(protected)skipped++;next++}
            else {fail(tile.id);break}
        }
    }
    fun down(finger:Long,x:Double,y:Double,delay:Double) {
        if(failed) return
        // Preserve the iOS distinction between open board and the footprint of an
        // already resolved/held note: double taps on the latter don't count as misses.
        val hit=nearby().filter{it.contains(clock,x,y)}.toList()
        val tile=hit.firstOrNull{t->t.id !in judged && holds.values.none{it.note.id==t.id}}
        if(tile==null) {if(hit.isEmpty()&&shield<=0) fail(null);return}
        val eventClock=clock-delay.coerceIn(0.0,.05)*rate
        val offset=abs(eventClock-tile.time)
        contacts++
        val saved=suspended.remove(tile.id)
        if(saved!=null){
            val held=saved.hold
            held.start+=max(0.0,clock-saved.at)
            held.x=x;held.y=y;holds[finger]=held
            label(if(tile.bends.isEmpty())"HOLD" else "SLIDE")
            return
        }
        val timingMs=(eventClock-tile.time)/rate.coerceAtLeast(.01)*1000
        val points=if(offset<.11) 3 else if(offset<.26) 2 else 1
        if(tile.hold<=0) award(tile,points,timingMs,x,y) else {
            val tail=clock+max(.10,(y-tile.top(clock))/tile.speed)
            holds[finger]=Contact(tile,clock,min(duration,tail),points,timingMs,x,y,tile.fraction(clock,y))
            label(if(tile.bends.isEmpty()) "HOLD" else "SLIDE",RhythmJudgmentCue(timingMs,0,clock,rate))
            boardImpacts.record(tile.lane, x, y, clock, rate, feedback)
        }
    }
    fun move(finger:Long,x:Double,y:Double) {
        val h=holds[finger]?:return
        if(clock>=h.end) {finishHold(finger,false);return}
        if(!h.note.contains(clock,x,y,.004)) {finishHold(finger,true);return}
        h.x=x;h.y=y;h.tracked=max(h.tracked,h.note.fraction(clock,y))
    }
    fun up(finger:Long) { val h=holds[finger]?:return;finishHold(finger,clock+.075<h.end) }
    fun releaseAll() {holds.keys.toList().forEach(::up)}
    fun suspendSoloHolds(){
        if(matchMode!=null)return
        for(h in holds.values)suspended[h.note.id]=SuspendedHold(h,clock)
        holds.clear()
    }
    fun finishSoloAudio(){
        if(matchMode!=null || failed)return
        clock=duration
        for((finger,hold) in holds.toMap()){
            val valid=hold.note.contains(min(clock,hold.end),hold.x,hold.y,.004)
            finishHold(finger,!valid || clock<hold.end)
        }
        suspended.clear()
        val remaining=tiles.filter{it.id !in judged}
        if(shield>0){for(n in remaining){judged+=n.id;misses++;skipped++}}
        else if(remaining.isNotEmpty()){
            missedAtAudioEnd=true
            fail(remaining.first().id);misses+=remaining.size-1
        }
    }
    private fun finishHold(finger:Long,partial:Boolean) {
        val h=holds.remove(finger)?:return
        val fraction=if(partial) ((clock-h.start)/max(.01,h.end-h.start)).coerceIn(0.0,1.0) else 1.0
        val held=((clock-h.start)/max(.01,h.note.hold)).coerceIn(0.0,1.0)
        val accuracy=if(h.note.bends.isEmpty()) 1.0 else h.tracked
        val bonus=(max(2,(h.note.hold*4).toInt())*min(fraction,held)*accuracy).toInt()
        if(min(held,accuracy)<.75) {
            if(matchMode==MatchMode.ENSEMBLE){fail(h.note.id);return}
            if(judged.add(h.note.id)){score+=bonus;misses++;resetCombo();label("MISS")}
        } else award(h.note,h.rating,h.timingMs,h.x,h.y,bonus)
    }
    fun continueRun() {
        if(!failed) return
        if(matchMode==null) score=0 else {score=max(0,score-50);continues++}
        resetCombo()
        failedNote?.let(judged::add)
        if(missedAtAudioEnd){tiles.forEach{judged.add(it.id)};missedAtAudioEnd=false}
        while(next<tiles.size && (tiles[next].id in judged || tiles[next].top(clock)>=1)) {
            if(judged.add(tiles[next].id)) misses++
            next++
        }
        boardImpacts.clear()
        failed=false;failedNote=null;shield=2.0;label("SHIELD")
    }
    fun nextLap() {
        boardImpacts.clear()
        lap++;clock=-1.3*rate;next=0;holds.clear();suspended.clear();judged.clear();missedAtAudioEnd=false;failed=false;failedNote=null;label(stage)
    }
}

internal class SmoothClock {
    private var host=0.0
    private var value=0.0
    fun reset(audio:Double,at:Double){value=audio;host=at}
    fun advance(audio:Double,at:Double,rate:Double):Double {
        val dt=max(0.0,at-host);host=at
        val prediction=value+dt*rate
        val error=audio-prediction
        value=max(value,if(abs(error)>.22) audio else prediction+(error*.045).coerceIn(-dt*rate*.10,dt*rate*.10))
        return value
    }
}
