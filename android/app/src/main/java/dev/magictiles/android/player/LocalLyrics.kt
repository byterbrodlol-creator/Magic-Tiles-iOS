package dev.magictiles.android.player

import android.content.Context
import android.net.Uri
import dev.magictiles.android.library.LibraryStore
import dev.magictiles.android.model.Track
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File

internal suspend fun readLyrics(context:Context,track:Track):String = withContext(Dispatchers.IO){
    LibraryStore.get(context).lyrics(track.id)?.let{return@withContext it}
    val uri=Uri.parse(track.uri)
    if(uri.scheme !in setOf("content","file","android.resource")) return@withContext ""
    if(uri.scheme=="file"){
        val file=File(uri.path ?: return@withContext "")
        for(ext in listOf("lrc","LRC","txt")){
            val side=file.resolveSibling(file.nameWithoutExtension+"."+ext)
            if(side.isFile && side.length() in 1..512_000) return@withContext runCatching{side.readText()}.getOrDefault("")
        }
    }
    runCatching { context.contentResolver.openInputStream(uri)?.use { EmbeddedLyricTags.read(it,uri.scheme=="file") }.orEmpty() }.getOrDefault("")
}
