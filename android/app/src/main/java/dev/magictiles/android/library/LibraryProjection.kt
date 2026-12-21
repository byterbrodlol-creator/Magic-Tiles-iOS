package dev.magictiles.android.library

import dev.magictiles.android.model.Track
import java.text.Collator
import java.util.Locale

internal fun albumKey(t:Track):String = if(t.album.isBlank()) "track:"+t.id else t.artist.trim().lowercase(Locale.ROOT)+"\u001f"+t.album.trim().lowercase(Locale.ROOT)
internal fun albumTitle(t:Track)=t.album.ifBlank{t.title}
internal data class AlbumCard(val key:String,val title:String,val representative:Track,val playlistId:Long?=null)
internal fun groupedAlbums(tracks:List<Track>,lists:List<LibraryPlaylist>,added:Map<String,Long>):List<AlbumCard>{
    val tracksById=tracks.associateBy{it.id}
    val ownerByTrack=mutableMapOf<String,MutableList<AlbumCard>>()
    for(list in lists) {
        if(!list.isAlbum) continue
        val first=list.trackIds.firstNotNullOfOrNull{tracksById[it]} ?: continue
        val card=AlbumCard("list:"+list.id,list.name,first,list.id)
        list.trackIds.forEach{id->ownerByTrack.getOrPut(id){mutableListOf()}.add(card)}
    }
    val seen=hashSetOf<String>()
    return buildList{
        for(t in tracks.sortedByDescending{added[it.id]?:0L}){
            val rows=ownerByTrack[t.id] ?: listOf(AlbumCard(albumKey(t),albumTitle(t),t))
            for(row in rows) if(seen.add(row.key)) add(row)
        }
    }
}
internal enum class TrackSort(val label:String){ Queue("Queue"), Added("Date added"), Title("Title"), Artist("Artist"), Album("Album"), Duration("Duration") }
internal fun projectTracks(base:List<Track>,query:String,sort:TrackSort,reverse:Boolean,added:Map<String,Long>):List<Track>{
    val q=query.trim()
    val matching=if(q.isEmpty())base else base.filter{t->listOf(t.title,t.artist,t.album).any{it.contains(q,ignoreCase=true)}}
    val collator=Collator.getInstance().apply{strength=Collator.PRIMARY}
    val ordered=when(sort){
        TrackSort.Queue->matching
        TrackSort.Added->matching.sortedBy{added[it.id]?:0}
        TrackSort.Title->matching.sortedWith{a,b->collator.compare(a.title,b.title)}
        TrackSort.Artist->matching.sortedWith{a,b->collator.compare(a.artist,b.artist)}
        TrackSort.Album->matching.sortedWith{a,b->collator.compare(a.album,b.album).takeUnless{it==0}?:collator.compare(a.title,b.title)}
        TrackSort.Duration->matching.sortedBy{it.durationMs}
    }
    return if(reverse && sort!=TrackSort.Queue)ordered.asReversed() else ordered
}
