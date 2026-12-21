package dev.magictiles.android.player

import android.net.Uri
import android.os.Bundle
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import dev.magictiles.android.model.Track
import org.json.JSONObject

internal fun Track.toMediaItem(): MediaItem {
    val source = Uri.parse(uri)
    val extras = Bundle().apply {
        putLong("durationMs", durationMs)
        putString("genre", genre)
        putInt("year", year)
    }
    return MediaItem.Builder().setMediaId(id).setUri(source)
        .setRequestMetadata(MediaItem.RequestMetadata.Builder().setMediaUri(source).build())
        .setMediaMetadata(MediaMetadata.Builder().setTitle(title).setArtist(artist).setAlbumTitle(album)
            .setArtworkUri(artworkUri?.let(Uri::parse)).setExtras(extras).build()).build()
}

internal fun MediaItem.asTrack(): Track {
    val m = mediaMetadata
    return Track(id=mediaId,title=m.title?.toString().orEmpty(),artist=m.artist?.toString().orEmpty(),
        album=m.albumTitle?.toString().orEmpty(),uri=(requestMetadata.mediaUri ?: localConfiguration?.uri)?.toString().orEmpty(),
        durationMs=m.extras?.getLong("durationMs") ?: 0L,artworkUri=m.artworkUri?.toString(),
        genre=m.extras?.getString("genre").orEmpty(),year=m.extras?.getInt("year") ?: 0)
}
internal fun Track.toJson() = JSONObject().put("id",id).put("title",title).put("artist",artist)
    .put("album",album).put("uri",uri).put("duration",durationMs).put("art", artworkUri ?: JSONObject.NULL)
    .put("genre",genre).put("year",year)
internal fun JSONObject.track() = Track(id=getString("id"),title=getString("title"),artist=optString("artist"),
    album=optString("album"),uri=getString("uri"),durationMs=optLong("duration"),artworkUri=if(isNull("art")) null else getString("art"),
    genre=optString("genre"),year=optInt("year"))
