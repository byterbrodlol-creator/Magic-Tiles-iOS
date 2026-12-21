package dev.magictiles.android.wave

import android.content.Context
import dev.magictiles.android.model.Track
import dev.magictiles.android.sources.TelegramSource
import dev.magictiles.android.sources.TgAudio
import kotlinx.coroutines.*
import java.util.UUID

internal data class ReadyWave(val song:WSong,val audio:TgAudio,val track:Track,val arm:Arm,val contextMood:Mood,val reason:WaveContextReason?=null)
internal class WaveDiscovery(private val ctx:Context,private val profile:WaveProfile){
    private val source=TelegramSource.get(ctx)
    private val metadata=WaveMetadata(ctx)
    private val budget=mutableListOf<Arm>()
    private val later=mutableSetOf<String>()
    private var reference:List<Double>?=null
    private var sessionId=UUID.randomUUID().toString()
    fun directive(choice:Directive,s:WSong){
        val tags=WaveDirectives.keys(choice,s)
        if(choice==Directive.Later)later+=tags else profile.direct(tags,System.currentTimeMillis())
        if(choice==Directive.Sound)reference=profile.sound(s.fileKey)
    }
    fun resetSession(){later.clear();budget.clear();reference=null;sessionId=UUID.randomUUID().toString()}
    fun record(row:ReadyWave,value:Double){
        if(!profile.flag("history"))return
        profile.vote(row.song,value,session=sessionId)
        profile.learn(row.contextMood,row.arm,value)
    }

    private val starts=listOf("Daft Punk","Sade","The Beatles","Massive Attack","Björk","The Cure","Marvin Gaye","Stevie Wonder","Radiohead")
    private fun TgAudio.song()=WSong("telegram:$chatId:$message",title,artist,duration,key)
    private fun annotated(s:WSong):WSong {
        val fixed=editorial.firstOrNull{WaveRank.norm(it.title)==WaveRank.norm(s.title)&&WaveRank.norm(it.artist)==WaveRank.norm(s.artist)}
        return if(fixed==null)s else s.copy(mood=fixed.mood,genre=fixed.genre)
    }
    suspend fun fill(handle:String,mood:Mood,library:List<Track>,favorites:Set<String>,manual:String,activeArtist:String, reserved:List<ReadyWave>, slots:Int,
                     stage:(String)->Unit,emit:(ReadyWave)->Unit){
        if(slots<=0)return
        require(profile.flag("history")&&handle.isNotBlank()&&profile.text("bot")==handle&&source.lastBot().equals(handle,true)){"Choose this bot in Telegram sources first"}
        fun auto()=profile.flag("history")&&profile.flag("automatic")&&source.lastBot().equals(handle,true)
        val runId=sessionId
        val feedback=profile.history();val aliases=withContext(Dispatchers.Default){library.map{WaveRank.identity(it.title,it.artist)}.toSet()}
        val anchors=(feedback.filter{it.weight>0}.asReversed().map{it.song.artist}+library.filter{it.id in favorites}.map{it.artist}+library.map{it.artist})
            .filter{WaveRank.validQuery(it)&&WaveRank.artist(it).isNotBlank()}.distinctBy(WaveRank::artist)
        val known=aliases+profile.textSet("liked")+reserved.map{it.song.identity};val blocked=profile.textSet("blocked");val recent=profile.recent()
        val files=linkedMapOf<String,TgAudio>();val options=linkedMapOf<String,TelegramSource.WaveOption>();val songs=linkedMapOf<String,WSong>()
        val seeds=mutableListOf<String>()
        val byUser=manual.isNotBlank()
        if(byUser)require(WaveRank.validQuery(manual)){"Enter a track or artist name"}
        val queryTokens=if(byUser)WaveRank.norm(manual).split(" ") else emptyList()
        fun keep(s:WSong):Boolean=(!byUser||queryTokens.all{q->WaveRank.norm(s.artist+" "+s.title).contains(q)})&&
            s.identity.isNotEmpty()&&s.identity !in known&&s.identity !in blocked&&s.id !in blocked&&recent.none{it.first==s.identity&&System.currentTimeMillis()-it.second<30*WaveRank.day}
        stage("Reading bot history")
        source.waveHistory(handle).forEach{a->val s=annotated(a.song());if(keep(s)){songs[s.id]=s;files[s.id]=a}}
        currentCoroutineContext().ensureActive()
        val cursor=profile.text("cursor","0").toIntOrNull()?.coerceAtLeast(0)?:0
        fun rotated(items:List<String>):List<String>{if(items.isEmpty())return emptyList();val n=cursor%items.size;return items.drop(n)+items.take(n)}
        if(auto()){
            if(byUser)seeds+=manual else{
                val wanted=if(mood==Mood.Any)emptyList() else editorial.filter{it.mood==mood}.map{it.title+" "+it.artist}
                seeds+=rotated(wanted).take(2)
                if(mood==Mood.Any&&profile.flag("musicbrainz")&&profile.flag("listenbrainz")){
                    feedback.lastOrNull{it.weight>0&&it.song.artistMbid.isNotEmpty()}?.let{good->
                        seeds+=metadata.neighbors(good.song.artistMbid).firstOrNull().let{listOfNotNull(it)}}
                }
                seeds+=rotated(anchors).take(2);seeds+=rotated(starts)
            }
        }
        var used=0
        val queries=seeds.filter(WaveRank::validQuery).distinctBy(WaveRank::norm).take(if(byUser)1 else 3)
        for(q in queries){
            currentCoroutineContext().ensureActive();if(!auto())break
            stage("Searching verified bot");used++
            val inline=source.waveSuggestions(handle,q)
            for(opt in inline){val k="inline:${opt.room}:${opt.query}:${opt.result}"; val s=annotated(WSong(k,opt.title,opt.artist,opt.seconds))
                if(keep(s)){songs[k]=s;options[k]=opt}}
        }
        if(queries.isNotEmpty())profile.store("cursor",((cursor+1)%100_000).toString())
        if(profile.flag("musicbrainz")&&auto()){
            stage("Matching public metadata")
            for(s in songs.values.toList().take(3)){currentCoroutineContext().ensureActive();if(!profile.flag("musicbrainz"))break
                songs[s.id]=metadata.enrich(s)}
        }
        stage("Ranking on this device")
        val plan=withContext(Dispatchers.Default){
            val soundSeeds=(listOfNotNull(reference)+feedback.asReversed().filter{it.weight>0}.mapNotNull{profile.sound(it.song.fileKey)}).take(5)
            val acoustic=if(soundSeeds.isEmpty())emptyMap() else songs.values.mapNotNull{s->
                profile.sound(s.fileKey)?.let{vec->soundSeeds.mapNotNull{soundSimilarity(it,vec)}.maxOrNull()}?.let{s.id to it}
            }.toMap()
            val d=profile.directives();val at=System.currentTimeMillis()
            val changes=songs.mapValues{(_,s)->WaveDirectives.adjustment(s,d,later.toSet(),feedback,at)}
            val personalized=if(byUser)null else WaveContext.build(feedback,runId,at)
            WaveRank.trace(songs.values.toList(),known,blocked,recent,feedback,anchors,mood,at,activeArtist,true,acoustic,changes,personalized)}
        val artists=reserved.map{WaveRank.artist(it.song.artist)}.toMutableSet();var tried=0;var prepared=0
        val positiveArtists=anchors.map(WaveRank::artist).toSet()
        val positiveGenres=(feedback.filter{it.weight>0}.map{it.song.genre}+library.filter{it.id in favorites}.map{it.genre}).map(WaveRank::norm).toSet()
        val remaining=plan.toMutableList()
        while(remaining.isNotEmpty()){
            val arms=remaining.map{WaveExplore.arm(it.song,positiveArtists,positiveGenres)}
            val index=if(byUser)0 else WaveExplore.choose(arms,budget,{profile.counts(mood,it)})
            val ranked=remaining.removeAt(index);val s=ranked.song;val arm=arms[index]
            currentCoroutineContext().ensureActive();if(!profile.flag("history")||runId!=sessionId)return
            val artist=WaveRank.artist(s.artist);if(artist in artists||artist==WaveRank.artist(activeArtist)&&prepared==0)continue
            val a=files[s.id]?:options[s.id]?.let{opt->
                if(!auto()||used>=5)null else{stage("Resolving selected track");used++;source.waveResolve(handle,opt)}
            }?:continue
            val actual=annotated(a.song()).copy(mood=s.mood,genre=s.genre,artistMbid=s.artistMbid,recordingMbid=s.recordingMbid,year=s.year)
            if(!keep(actual)||actual.seconds !in 30..480||mood!=Mood.Any&&actual.mood!=mood)continue
            if(++tried>6)break
            stage("Downloading preview");currentCoroutineContext().ensureActive()
            val clip=source.wavePreview(handle,a)
            if(clip.durationMs !in 30_000..480_000)continue
            currentCoroutineContext().ensureActive();if(!profile.flag("history")||runId!=sessionId)return
            emit(ReadyWave(actual,a,clip.copy(id="wave-temp:"+actual.id,genre=actual.genre,year=actual.year),arm,mood,ranked.context.reason))
            if(actual.fileKey.isNotEmpty()&&profile.sound(actual.fileKey)==null){
                WaveProbe.measure(ctx,android.net.Uri.parse(clip.uri))?.let{profile.sound(actual.fileKey,it)}
            }
            if(!byUser){budget+=arm;if(budget.size>4)budget.removeAt(0)}
            artists+=artist;if(++prepared>=slots.coerceIn(1,3))break
        }
    }
}
