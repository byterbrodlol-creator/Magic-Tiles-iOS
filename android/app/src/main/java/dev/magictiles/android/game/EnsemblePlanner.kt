package dev.magictiles.android.game

import kotlin.math.abs

/** One performer per song part. Alternating row shards do not duplicate any attack. */
internal object EnsemblePlanner {
    private val instruments=setOf("vocals","drums","bass","other")
    private data class Shard(val stem:String,val rows:List<List<Tile>>,val part:String?=null) {
        val count get()=rows.sumOf{it.size}
        val time get()=rows.first().first().time
    }
    fun assign(stems:Map<String,List<Tile>>,players:List<String>,combine:(Set<String>)->List<Tile>):List<AssignedChart> {
        require(players.size in 2..4 && players.distinct()==players)
        val active=stems.entries.filter{it.key in instruments&&it.value.isNotEmpty()}
            .sortedWith(compareByDescending<Map.Entry<String,List<Tile>>>{it.value.size}.thenBy{it.key})
        require(active.isNotEmpty()){"No playable instruments were detected."}
        if(active.size>=players.size){
            val groups=List(players.size){mutableSetOf<String>()};val weights=IntArray(players.size)
            active.forEach{stem->
                val idx=weights.indices.minBy{weights[it]}
                groups[idx]+=stem.key;weights[idx]+=stem.value.size
            }
            return players.indices.map{i->
                val tags=groups[i].sorted()
                val notes=if(tags.size==1)stems.getValue(tags[0]) else combine(groups[i])
                require(notes.size in 1..20000){"A performer chart is not playable."}
                AssignedChart(MatchRole(players[i],tags,notes.size),notes)
            }
        }
        val shards=active.map{Shard(it.key,it.value.groupBy{n->n.time}.values.toList())}.toMutableList()
        val byWeight=compareByDescending<Shard>{it.count}.thenBy{it.stem}.thenBy{it.time}
        while(shards.size<players.size){
            val shard=shards.filter{it.rows.size>=2}.minWithOrNull(byWeight)?:error("Not enough distinct playable notes for all performers.")
            val idx=shards.indexOf(shard)
            shards.removeAt(idx)
            shards.add(idx,shard.copy(rows=shard.rows.filterIndexed{i,_->i%2==0}))
            shards.add(idx+1,shard.copy(rows=shard.rows.filterIndexed{i,_->i%2==1}))
        }
        val numbered=shards.groupBy{it.stem}.values.flatMap{same->
            if(same.size==1)same else same.sortedWith(compareBy<Shard>{it.time}.thenByDescending{it.count})
                .mapIndexed{i,shard->shard.copy(part="${i+1}/${same.size}")}
        }.sortedWith(byWeight)
        return numbered.zip(players).map{(shard,id)->
            val notes=reorder(shard.rows)
            require(notes.size in 1..20000)
            AssignedChart(MatchRole(id,listOf(shard.stem),notes.size,shard.part),notes)
        }
    }
    private fun reorder(rows:List<List<Tile>>):List<Tile> {
        val result=ArrayList<Tile>()
        var previous=emptyList<Int>()
        var previousDoubleShort=false
        var previousDouble=false
        for(row in rows) {
            val first=row.first()
            val chord=row.size==2 && !(previousDouble&&(first.hold<=0||previousDoubleShort))
            val pairs=if(chord)listOf(listOf(0,2),listOf(1,3)).filter{p->p.none{it in previous}} else emptyList()
            val lanes=pairs.minByOrNull{p->p.minOf{abs(it-first.lane)}} ?:
                listOf((0..3).filter{it !in previous}.minBy{abs(it-first.lane)})
            val motion=first.bends
            val bends=listOf(motion,motion.map{-it}).firstOrNull{m->lanes.all{l->m.all{l+it in 0.0..3.0}}}.orEmpty()
            lanes.forEach{lane->result+=first.copy(id=result.size,lane=lane,chord=lanes.size==2,bends=bends)}
            previous=lanes;previousDouble=lanes.size==2;previousDoubleShort=previousDouble&&first.hold==0.0
        }
        return result
    }
}
