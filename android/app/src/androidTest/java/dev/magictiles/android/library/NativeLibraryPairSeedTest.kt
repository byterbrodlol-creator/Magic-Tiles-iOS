package dev.magictiles.android.library

import android.content.pm.ApplicationInfo
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.magictiles.android.model.Appearance
import dev.magictiles.android.model.Track
import dev.magictiles.android.player.PlaybackBookmark
import dev.magictiles.android.player.playerPrefs
import dev.magictiles.android.player.toJson
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.security.MessageDigest
import java.util.Locale

/**
 * Explicit debug-only seed for a fresh pair AVD. This fixture requires original iOS-generated
 * asset bytes; it never makes substitute artwork or places reference screenshots into the app.
 * Ordinary device smoke has no pair assets and continues to use its independent audio fixture.
 */
@RunWith(AndroidJUnit4::class) class NativeLibraryPairSeedTest {
    @Test fun seedExactIosLibraryArtworkAndPausedQueue()=runBlocking{
        val args=InstrumentationRegistry.getArguments()
        val mode=args.getString("libraryPair")
        assumeTrue("Only run this seed when the matching native iOS assets are supplied",mode!=null)
        val case=when(mode){
            "library"->Appearance.Spectrum to 0
            "library-classic"->Appearance.IOS18 to 0
            "library-liquid"->Appearance.IOS26 to 1
            "artist-liquid"->Appearance.IOS26 to 0
            else->error("Unsupported native library case")
        }
        val ctx=InstrumentationRegistry.getInstrumentation().targetContext
        check(ctx.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0 && Build.HARDWARE in setOf("ranchu","goldfish")) {
            "This test seeds only a disposable debug Android emulator"
        }
        val root=File(ctx.filesDir,"spectrum-native-assets").canonicalFile
        require(root.parentFile==ctx.filesDir.canonicalFile&&root.isDirectory)
        fun input(name:String,max:Long):File {
            require(name.matches(Regex("[a-zA-Z0-9._-]{1,80}"))&&!name.startsWith("."))
            val f=File(root,name).canonicalFile
            require(f.parentFile==root&&f.isFile&&f.length() in 1..max){"Missing or oversized native input: $name"}
            return f
        }
        fun ByteArray.hex()=joinToString(""){String.format(Locale.ROOT,"%02x",it.toInt() and 255)}
        fun hash(file:File):String {
            val sha=MessageDigest.getInstance("SHA-256")
            file.inputStream().use{stream->
                val buf=ByteArray(8192)
                while(true){val n=stream.read(buf);if(n<0)break;sha.update(buf,0,n)}
            }
            return sha.digest().hex()
        }
        // The long twelve-line LRC belongs only to the liquid recording. Images and WAVs
        // are theme-independent; reject classic-exported lyrics for that specific capture.
        val expectedLyrics=if(mode=="library-liquid")
            "9f7bcda0095a2075d80e22bd51c739591404feb397e153e3b654b6601c6ead56"
        else "a8749d7460878f44b5a98379369ec060f41b1ce1cfc0c21324a223b437b2be1f"
        val digests=JSONObject(input("library-asset-digests.json",32_768).readText())
        val manifest=JSONArray(input("library-manifest.json",128_000).readText())
        require(manifest.length()==3)
        data class Seed(val index:Int,val title:String,val artist:String,val album:String,val audio:File,val cover:File,val lyrics:String)
        val titles=listOf("012 / A very long bilingual title · Длинное название с мягкой прокруткой","Second cover – violet","Third cover – cyan")
        val seeds=(0 until 3).map{row->
            val o=manifest.getJSONObject(row)
            val index=o.getInt("index")
            require(index==2-row){"Native fixture ordering changed"}
            fun checked(key:String,expected:Regex,max:Long):File {
                val name=o.getString(key)
                require(expected.matches(name))
                val f=input(name,max)
                val expectedHash=digests.getString(name)
                require(expectedHash.matches(Regex("[0-9a-f]{64}"))&&hash(f)==expectedHash){"Native bytes failed SHA-256: $name"}
                return f
            }
            val wav=checked("audio",Regex("fixture-$index\\.wav"),1_048_576)
            require(wav.length()==661_544L){"Expected the pinned 15-second mono PCM WAV"}
            val cover=checked("libraryCover",Regex("art-library-$index\\.(jpg|jpeg|png)"),8_388_608)
            checked("renderedJPEG",Regex("art-rendered-$index\\.jpg"),8_388_608)
            val dimensions=BitmapFactory.Options().apply{inJustDecodeBounds=true}
            BitmapFactory.decodeFile(cover.path,dimensions)
            require(dimensions.outWidth in 1..4096&&dimensions.outHeight in 1..4096)
            val title=o.getString("title");val artist=o.getString("artist");val album=o.getString("sourceAlbum")
            val lyrics=o.getString("lyrics")
            require(title==titles[index]&&artist=="Spectrum QA"&&album=="Synthetic Audio QA"&&o.getInt("seconds")==15&&lyrics.length<=12_000)
            require(MessageDigest.getInstance("SHA-256").digest(lyrics.toByteArray(Charsets.UTF_8)).hex()==expectedLyrics){
                "The fixture does not contain the pinned lyrics for $mode"
            }
            Seed(index,title,artist,album,wav,cover,lyrics)
        }
        val store=LibraryStore.get(ctx)
        require(store.observeTracks().first().isEmpty()&&PlaybackBookmark.load(ctx)==null){"Native pair seeding requires a freshly installed disposable app"}
        val restored=mutableMapOf<Int,Track>()
        for(seed in seeds){
            val imported=store.importVerifiedFile(Uri.fromFile(seed.audio),seed.audio.name,seed.title,seed.artist,15_000)
            require(imported.durationMs==15_000L){"Android did not decode exactly 15 seconds of fixture audio"}
            store.edit(imported.id,seed.title,seed.artist,seed.album,"",0,seed.lyrics)
            store.restoreArt(imported.id,seed.cover,null)
            store.setOrigin(imported.id,"Archive")
            store.restoreAdded(imported.id,1_766_316_000_000L+2-seed.index)
            val saved=requireNotNull(store.findTrack(imported.id))
            val art=File(requireNotNull(Uri.parse(requireNotNull(saved.artworkUri)).path))
            val media=File(requireNotNull(Uri.parse(saved.uri).path))
            require(hash(art)==hash(seed.cover)&&hash(media)==hash(seed.audio)){"The app altered native fixture bytes"}
            restored[seed.index]=saved
        }
        val ordered=(0..2).map{restored.getValue(it)}
        val ids=ordered.map{it.id}
        store.moveVisibleTrack(ids[0],ids[2],ids.toSet())
        store.moveVisibleTrack(ids[1],ids[2],ids.toSet())
        require(store.observeTracks().first().map{it.id}==ids)
        val selected=ordered[case.second]
        // This is the production paused bookmark format; it does not start playback or emit history.
        require(ctx.playerPrefs().edit()
            .putString("queue",JSONArray().apply{ordered.forEach{put(it.toJson())}}.toString())
            .putString("current",selected.id).putLong("position",0).putInt("repeat",0)
            .putString(PlaybackBookmark.LOCATOR,selected.uri).commit())
        val bookmark=checkNotNull(PlaybackBookmark.load(ctx))
        check(bookmark.index==case.second&&bookmark.position==0L&&bookmark.items.map{it.mediaId}==ids)
        require(ctx.getSharedPreferences("interface",0).edit().putBoolean("intro.v1",true)
            .putString("appearance",case.first.name).putString("language","en").commit())
        require(ctx.getSharedPreferences("magic.settings",0).edit().putBoolean("startupMusic",true)
            .putBoolean("vinylStyle",true).putBoolean("vinylMotion",true)
            .putBoolean("wordMode",mode=="library-liquid").commit())
        require(ctx.getSharedPreferences("library-ui",0).edit().putString("sort","Queue").putBoolean("reverse",false).commit())
        println("NATIVE_LIBRARY_SEEDED case=$mode selected=${case.second} count=3")
    }
}
