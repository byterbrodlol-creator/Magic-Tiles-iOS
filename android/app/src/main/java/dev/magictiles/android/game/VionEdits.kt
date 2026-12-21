package dev.magictiles.android.game

/** Group operations never split a chord. Invalid gestures leave the entire selection unchanged. */
internal object VionEdits {
    private val order=compareBy<Tile>{it.time}.thenBy{it.lane}
    private fun Tile.path()=bends.ifEmpty{listOf(0.0,0.0)}.map{if(it==0.0)0.0 else it}
    private fun Tile.inside()=lane in 0..3 && path().all{it.isFinite()&&lane+it in 0.0..3.0}
    fun group(notes:List<Tile>,ids:Set<Int>):Set<Int>{
        val paired=notes.filter{it.id in ids && it.chord}.mapTo(hashSetOf()){it.time}
        return notes.filter{it.id in ids || it.chord && it.time in paired}.mapTo(linkedSetOf()){it.id}
    }
    fun matches(candidate:List<Tile>,reference:List<Tile>):Boolean {
        if(reference.isEmpty() || candidate.size!=reference.size)return false
        return candidate.sortedWith(order).zip(reference.sortedWith(order)).all{(a,b)->
            a.time==b.time && a.lane==b.lane && a.hold==b.hold && a.chord==b.chord && a.path()==b.path()
        }
    }
    private fun patch(notes:List<Tile>,ids:Set<Int>,transform:(Tile)->Tile?):List<Tile>? {
        val selected=group(notes,ids)
        if(selected.isEmpty())return null
        return notes.map{n->if(n.id in selected)transform(n)?:return null else n}
    }
    fun move(notes:List<Tile>,ids:Set<Int>,seconds:Double,lanes:Int,duration:Double)=patch(notes,ids){n->
        n.copy(time=n.time+seconds,lane=n.lane+lanes).takeIf{it.inside()&&it.time>=0 && it.time+it.hold<=duration+1e-8}
    }
    fun resize(notes:List<Tile>,ids:Set<Int>,seconds:Double,duration:Double)=patch(notes,ids){n->
        n.copy(hold=n.hold+seconds).takeIf{n.hold>0 && it.hold>=.12-1e-8 && it.time+it.hold<=duration+1e-8}
    }
    fun mirror(notes:List<Tile>,ids:Set<Int>)=patch(notes,ids){n->n.copy(lane=3-n.lane,bends=n.bends.map{-it}).takeIf{it.inside()}}
    fun bends(notes:List<Tile>,ids:Set<Int>,offsets:List<Double>):List<Tile>?{
        if(offsets.size !in 2..64 || offsets.first()!=0.0 || offsets.any{!it.isFinite()})return null
        val path=if(offsets.all{it==0.0})emptyList() else offsets
        return patch(notes,ids){n->n.copy(bends=path).takeIf{it.hold>0 && it.inside()}}
    }
    fun paste(notes:List<Tile>,copied:List<Tile>,at:Double,duration:Double):List<Tile>? {
        if(copied.isEmpty() || notes.size+copied.size>30000 || at<0)return null
        val start=copied.minOf{it.time};var id=notes.maxOfOrNull{it.id}?:-1
        val appended=copied.map{n->n.copy(id=++id,time=at+(n.time-start))}
        if(appended.any{!it.time.isFinite() || it.time+it.hold>duration+1e-8})return null
        return notes+appended
    }
}
