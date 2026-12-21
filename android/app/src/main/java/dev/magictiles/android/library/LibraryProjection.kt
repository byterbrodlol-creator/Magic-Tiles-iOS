package dev.magictiles.android.library

import dev.magictiles.android.model.Track
import java.text.Collator
import java.util.Locale

internal fun albumKey(t:Track):String = if(t.album.isBlank()) "track:"+t.id else t.artist.trim().lowercase(Locale.ROOT)+"\u001f"+t.album.trim().lowercase(Locale.ROOT)
internal fun albumTitle(t:Track)=t.album.ifBlank{t.title}
internal data class AlbumCard(val key:String,val title:String,val representative:Track,val playlistId:Long?=null)
/** Only explicitly imported albums claim songs; ordinary playlists and metadata matches do not. */
internal data class LibrarySongItem(val track:Track,val collection:LibraryPlaylist?=null) {
    val key get()=collection?.let{"collection:"+it.id}?:"track:"+track.id
}
internal fun groupedSongRows(tracks:List<Track>,lists:List<LibraryPlaylist>):List<LibrarySongItem> {
    val tracksById=tracks.associateBy{it.id}
    val ownerByTrack=mutableMapOf<String,MutableList<LibrarySongItem>>()
    for(list in lists) {
        if(!list.isAlbum) continue
        val first=list.trackIds.firstNotNullOfOrNull{tracksById[it]} ?: continue
        val card=LibrarySongItem(first,list)
        list.trackIds.forEach{id->ownerByTrack.getOrPut(id){mutableListOf()}.add(card)}
    }
    val seen=hashSetOf<Long>()
    return buildList {
        for(t in tracks) {
            val owners=ownerByTrack[t.id]
            if(owners==null) add(LibrarySongItem(t))
            else for(row in owners) if(seen.add(requireNotNull(row.collection).id)) add(row)
        }
    }
}
internal fun groupedAlbums(tracks:List<Track>,lists:List<LibraryPlaylist>,added:Map<String,Long>):List<AlbumCard>{
    val sorted=tracks.sortedByDescending{added[it.id]?:0L}
    return groupedSongRows(sorted,lists).map{row->
        val p=row.collection
        if(p==null) AlbumCard(albumKey(row.track),albumTitle(row.track),row.track)
        else AlbumCard("list:"+p.id,p.name,row.track,p.id)
    }.distinctBy{it.key}
}

/** Replaces visible slots only. Hidden entries retain exact indices and order. */
internal fun moveLibraryItem(order:List<String>,visible:Set<String>,id:String,target:String):List<String>{
    if(id==target||id !in visible||target !in visible)return order
    val slots=order.filter{it in visible}.toMutableList()
    val from=slots.indexOf(id)
    val to=slots.indexOf(target)
    if(from<0||to<0)return order
    slots.removeAt(from)
    slots.add(to,id)
    val moved=slots.iterator()
    return order.map{if(it in visible)moved.next() else it}
}

internal fun splitLibraryCredit(title:String):Pair<String,String>? {
    // Whitespace around a separator is required: do not split hyphenated artist names.
    val separator=Regex("""\s+[-–—]\s+""").find(title) ?: return null
    val artist=title.substring(0,separator.range.first).trim()
    val track=title.substring(separator.range.last+1).trim()
    return if(artist.isNotEmpty()&&track.isNotEmpty())artist to track else null
}
internal enum class TrackSort(val label:String){ Queue("Queue"), Added("Date added"), Title("Title"), Artist("Artist"), Album("Album"), Duration("Duration") }
/** Stable playable IDs only: a same-title song or removed file is never silently relinked. */
internal fun recentLibraryRows(tracks:List<Track>,fingerprints:List<String>):List<Track>{
    val known=tracks.associateBy{it.id}
    return fingerprints.distinct().mapNotNull{known[it]}
}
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
