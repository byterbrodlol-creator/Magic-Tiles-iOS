package dev.magictiles.android.game

import android.content.Context
import android.net.Uri
import android.media.*
import android.util.AtomicFile
import ai.onnxruntime.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import dev.magictiles.android.model.Track
import dev.magictiles.android.settings.tr
import java.nio.*
import java.io.*
import kotlin.math.*
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

internal object PhononBridge {
    init { System.loadLibrary("magic_phonon") }
    external fun create():Long
    external fun close(handle:Long)
    external fun push(handle:Long,samples:FloatArray,count:Int)
    external fun predict(handle:Long,start:Long,onsets:FloatArray,frames:FloatArray)
    external fun discardPredictions(handle:Long)
    external fun finish(handle:Long):Double
    external fun events(handle:Long):ByteArray
    external fun chartWithEvents(events:ByteArray,difficulty:Int,speed:Double,seed:Long,durationUs:Long):LongArray
    external fun chart(handle:Long,difficulty:Int,speed:Double,seed:Long,durationUs:Long):LongArray
}

internal class PhononResult(val duration:Double,val bpm:Double?,val hybrid:Boolean,private val packed:List<LongArray>,
    val eventData:ByteArray,val loudness:FloatArray,val neuralSeparation:Boolean=false) {
    fun gameAnalysis():TrackAnalysis {
        val b=ByteBuffer.wrap(eventData).order(ByteOrder.LITTLE_ENDIAN)
        val attacks=ArrayList<Attack>()
        for(i in 0 until eventData.size step 60){
            val kind=b.getInt(i+32);if(kind !in 0..4)continue
            val strength=b.getFloat(i+16).toDouble();val midi=b.getInt(i+36);val band=b.getInt(i+40)
            attacks+=Attack(b.getLong(i)/1e6,strength,if(kind==2||band==0)strength else 0.0,if(band>=5)strength else 0.0,
                if(b.getInt(i+56)>1)1.0 else 0.0,b.getLong(i+8)/1e6,if(midi>=0)440.0*2.0.pow((midi-69)/12.0) else 0.0,emptyList(),0.0)
        }
        return TrackAnalysis(duration,attacks,bpm,loudness)
    }
    fun chart(d:Difficulty):List<Tile> = unpackPhonon(d, packed[d.ordinal])
    fun write(out:DataOutputStream){out.writeInt(6);out.writeDouble(duration);out.writeDouble(bpm?:0.0);out.writeBoolean(hybrid)
        for(p in packed){out.writeInt(p.size);for(v in p)out.writeLong(v)}
        out.writeInt(eventData.size);out.write(eventData);out.writeInt(loudness.size);for(v in loudness)out.writeFloat(v)}
    companion object{
        fun read(inside:DataInputStream):PhononResult {
            require(inside.readInt()==6)
            val d=inside.readDouble();val bpm=inside.readDouble();val hybrid=inside.readBoolean()
            require(d.isFinite()&&d>0&&d<=2700&&bpm.isFinite())
            val packed=List(4){val n=inside.readInt();require(n in 0..720000&&n%6==0)
                LongArray(n){inside.readLong()}.also{v->for(i in v.indices step 6)require(v[i]>=0&&v[i+1]>=0&&v[i+2] in 0..3 && v[i+3] in 0..1&&v[i+4] in 0..8)}}
            val ec=inside.readInt();require(ec in 0..27000000 && ec%60==0);val events=ByteArray(ec).also{inside.readFully(it)}
            val lc=inside.readInt();require(lc in 0..55000);val levels=FloatArray(lc){inside.readFloat()};require(levels.all{it.isFinite()&&it>=0})
            require(inside.read()==-1);return PhononResult(d,bpm.takeIf{it>0},hybrid,packed,events,levels)
        }
    }
}

internal class BasicPitch(c:Context):AutoCloseable {
    private val env=OrtEnvironment.getEnvironment()
    private val options=OrtSession.SessionOptions().apply{setIntraOpNumThreads(1);setInterOpNumThreads(1)}
    private val session=try { env.createSession(c.assets.open("phonon/nmp.onnx").use{it.readBytes()},options) } finally { options.close() }
    private val input=session.inputNames.single()
    private val onset="StatefulPartitionedCall:2";private val notes="StatefulPartitionedCall:1"
    private val window=FloatArray(43844);private var filled=3840;private var start=-3840L
    private val buffer=ByteBuffer.allocateDirect(window.size*4).order(ByteOrder.nativeOrder()).asFloatBuffer()
    private val tensor=OnnxTensor.createTensor(env,buffer,longArrayOf(1,43844,1))
    private fun predict(handle:Long) {
        buffer.rewind();buffer.put(window);buffer.rewind()
        session.run(mapOf(input to tensor),setOf(onset,notes)).use{result->
            fun arr(name:String):FloatArray{
                val t=result.get(name).get() as OnnxTensor
                require(t.info.shape.contentEquals(longArrayOf(1,172,88)))
                return FloatArray(172*88).also{t.floatBuffer.get(it)}
            }
            PhononBridge.predict(handle,start,arr(onset),arr(notes))
        }
    }
    fun push(handle:Long,values:FloatArray,n:Int) {
        var i=0;while(i<n){val take=min(n-i,window.size-filled);values.copyInto(window,filled,i,i+take);filled+=take;i+=take
            if(filled==window.size){predict(handle);window.copyInto(window,0,36164,window.size);filled-=36164;start+=36164}
        }
    }
    fun finish(handle:Long){if(filled>3840){window.fill(0f,filled,window.size);predict(handle)}}
    override fun close(){tensor.close();session.close()}
}

/** Streaming low-pass windowed-sinc resampler with bounded input and sub-sample phase. */
internal class MonoResampler(val rate:Int,private val target:Int=22050,private val output:(FloatArray,Int)->Unit) {
    private val taps=24;private val half=taps/2;private var inCount=0L;private var outCount=0L
    private val samples=FloatArray(64);private val block=FloatArray(4096);private var at=0
    private val table=Array(256){phase->
        val cutoff=min(1.0,target.toDouble()/rate)*.96
        val w=FloatArray(taps){j->val x=j-half+1-phase/256.0;val sinc=if(abs(x)<1e-8)cutoff else sin(PI*cutoff*x)/(PI*x)
            (sinc*(.5+.5*cos(PI*x/half))).toFloat()}
        val sum=w.sum();for(i in w.indices)w[i]/=sum;w
    }
    val count get()=outCount
    private fun emit(sample:Float){block[at++]=sample;outCount++;if(at==block.size){output(block,at);at=0}}
    private fun emitDue(end:Boolean){
        val maxOut=(inCount*target+rate/2)/rate
        while(outCount<maxOut){
            val pos=outCount*rate;val first=pos/target;val phase=((pos%target)*256/target).toInt()
            if(!end && first+half>=inCount)break
            var y=0f
            for(j in 0 until taps){val k=first+j-half+1;if(k>=0 && k<inCount)y+=samples[(k%64).toInt()]*table[phase][j]}
            emit(y)
        }
    }
    fun sample(v:Float){if(rate==target){inCount++;emit(v);return}
        samples[(inCount%64).toInt()]=v;inCount++;emitDue(false)}
    fun finish(){if(rate!=target)emitDue(true);if(at>0){output(block,at);at=0}}
}
internal object PhononEngine {
    private val lock=Mutex()
    suspend fun analyze(context:Context,track:Track,progress:(Float)->Unit):PhononResult = analyzeWithBackend(context,track,true,progress=progress)
    // QA observes only successful pushes of the unchanged decoder/resampler. Do not satisfy a trace from cache.
    internal suspend fun analyzeWithBackend(context:Context,track:Track,allowNeural:Boolean,
        onPcm:((FloatArray,Int)->Unit)?=null,progress:(Float)->Unit):PhononResult=withContext(Dispatchers.IO){lock.withLock{
        val dir=File(context.cacheDir,"phonon-charts").apply{mkdirs()}
        val cache=track.id.takeIf{allowNeural&&onPcm==null&&it.matches(Regex("[0-9a-f]{64}"))}?.let{AtomicFile(File(dir,"a4-g5-fa5997af-$it"))}
        if(cache!=null && cache.baseFile.exists() && cache.baseFile.length() in 1..24000000)try{
            val p=DataInputStream(cache.openRead().buffered()).use(PhononResult::read);cache.baseFile.setLastModified(System.currentTimeMillis());progress(1f);return@withLock p
        }catch(_:IOException){}catch(_:IllegalArgumentException){}
        require(track.durationMs<=2700000L){"Phonon supports tracks up to 45 minutes"}
        val coro=currentCoroutineContext();val rms=FxRms(22050)
        val h=PhononBridge.create();check(h!=0L)
        val ex=MediaExtractor();var codec:MediaCodec?=null
        var model:BasicPitch?=null
        try{
            model=if(allowNeural)try{BasicPitch(context)}catch(_:Exception){null}catch(_:LinkageError){null}else null
            ex.setDataSource(context,Uri.parse(track.uri),null)
            val index=(0 until ex.trackCount).first{ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/")==true}
            val format=ex.getTrackFormat(index);val expected=if(format.containsKey(MediaFormat.KEY_DURATION))format.getLong(MediaFormat.KEY_DURATION) else track.durationMs*1000
            require(expected<=2700000000L){"Phonon supports tracks up to 45 minutes"}
            ex.selectTrack(index);val decoder=MediaCodec.createDecoderByType(requireNotNull(format.getString(MediaFormat.KEY_MIME)));codec=decoder
            decoder.configure(format,null,null,0);decoder.start()
            var rate=format.getInteger(MediaFormat.KEY_SAMPLE_RATE);var channels=format.getInteger(MediaFormat.KEY_CHANNEL_COUNT);var pcm=AudioFormat.ENCODING_PCM_16BIT
            fun resampler()=MonoResampler(rate){b,n->
                coro.ensureActive();PhononBridge.push(h,b,n);onPcm?.invoke(b,n);for(i in 0 until n)rms.sample(b[i])
                try{model?.push(h,b,n)}catch(e:CancellationException){throw e}catch(_:Exception){model?.close();model=null;PhononBridge.discardPredictions(h)}
            }
            require(rate in 8000..384000);var res=resampler();var end=false;var drain=false;var stall=0;var bucket=-1
            val info=MediaCodec.BufferInfo()
            while(!drain){
                coro.ensureActive()
                if(!end){
                    val k=decoder.dequeueInputBuffer(5000);if(k>=0){val buf=decoder.getInputBuffer(k)!!;buf.clear();val n=ex.readSampleData(buf,0)
                        if(n<0){decoder.queueInputBuffer(k,0,0,0,MediaCodec.BUFFER_FLAG_END_OF_STREAM);end=true}else{decoder.queueInputBuffer(k,0,n,max(0L,ex.sampleTime),0);ex.advance()}}
                }
                when(val k=decoder.dequeueOutputBuffer(info,10000)){
                    MediaCodec.INFO_OUTPUT_FORMAT_CHANGED->{val fmt=decoder.outputFormat;val new=fmt.getInteger(MediaFormat.KEY_SAMPLE_RATE);require(new in 8000..384000)
                        if(new!=rate){require(res.count==0L);rate=new;res=resampler()}
                        channels=fmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT);if(fmt.containsKey(MediaFormat.KEY_PCM_ENCODING))pcm=fmt.getInteger(MediaFormat.KEY_PCM_ENCODING)}
                    MediaCodec.INFO_TRY_AGAIN_LATER->{require(++stall<500){"Decoder stopped producing audio"}}
                    else->if(k>=0){stall=0;try{
                        if(info.size>0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG==0){require(channels in 1..32)
                            val buf=decoder.getOutputBuffer(k)!!.order(ByteOrder.nativeOrder());buf.position(info.offset);buf.limit(info.offset+info.size)
                            val bytes=when(pcm){AudioFormat.ENCODING_PCM_8BIT->1;AudioFormat.ENCODING_PCM_16BIT->2;AudioFormat.ENCODING_PCM_FLOAT,22->4;21->3;else->error("Unsupported PCM encoding")}
                            while(buf.remaining()>=channels*bytes){var v=0f;repeat(channels){v+=when(pcm){
                                AudioFormat.ENCODING_PCM_FLOAT->buf.float;AudioFormat.ENCODING_PCM_8BIT->((buf.get().toInt() and 255)-128)/128f
                                21->{val lo=buf.get().toInt() and 255;val mid=buf.get().toInt() and 255;val hi=buf.get().toInt();((hi shl 16) or (mid shl 8) or lo)/8388608f}
                                22->buf.int/2147483648f;else->buf.short/32768f}}
                                res.sample(if(v.isFinite())v/channels else 0f)}
                            require(res.count<=22050L*2700){"Phonon supports tracks up to 45 minutes"}
                            if(expected>0){val p=(info.presentationTimeUs*90/expected).coerceIn(0,90).toInt();if(p!=bucket){bucket=p;progress(p/100f)}}
                        }
                        drain=info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM!=0
                    }finally{decoder.releaseOutputBuffer(k,false)}}
                }
            }
            res.finish();coro.ensureActive()
            try{model?.finish(h)}catch(e:CancellationException){throw e}catch(_:Exception){model?.close();model=null;PhononBridge.discardPredictions(h)}
            val bpm=PhononBridge.finish(h);val durationUs=min((res.count*1000000+11025)/22050,expected.takeIf{it>0}?:Long.MAX_VALUE)
            require(durationUs>0)
            val seed=track.id.take(16).toULongOrNull(16)?.toLong()?:0
            val all=Difficulty.entries.map{d->coro.ensureActive();progress(.91f+d.ordinal*.02f);PhononBridge.chart(h,d.ordinal,d.speed,seed,durationUs)}
            val result=PhononResult(durationUs/1e6,bpm.takeIf{it>0},model!=null,all,PhononBridge.events(h),rms.finish())
            if(cache!=null && result.hybrid){val out=cache.startWrite();try{val data=DataOutputStream(out.buffered());result.write(data);data.flush();cache.finishWrite(out)
                var total=0L;dir.listFiles()?.sortedByDescending{it.lastModified()}?.forEachIndexed{i,f->total+=f.length();if(i>=96||total>96L*1024*1024)f.delete()}
            }catch(e:IOException){cache.failWrite(out)}}
            progress(1f);result
        }finally{model?.close();codec?.let{runCatching{it.stop()};it.release()};ex.release();PhononBridge.close(h)}
    }}
}

@Composable internal fun PhononChoice(onChange:()->Unit={}) {
    val context=LocalContext.current;val prefs=remember{context.getSharedPreferences("interface",0)}
    var current by remember{mutableStateOf(prefs.getString("engine","Adaptive"))}
    listOf("Adaptive","Phonon","Phonon 3").filter{it!="Phonon 3" || DemucsStems.available(context)}.forEach{item->
        FilterChip(current==item,{current=item;prefs.edit().putString("engine",item).apply();onChange()},label={Text(tr(item))})
    }
}

internal fun unpackPhonon(d:Difficulty, notes:LongArray):List<Tile> {
        return List(notes.size/6){i->
            val k=i*6;val bendCount=notes[k+4].toInt()
            Tile(i,notes[k]/1e6,notes[k+2].toInt(),notes[k+1]/1e6,d.speed,
                List(bendCount){b->(notes[k+5] ushr (8*b)).toByte().toDouble()},notes[k+3]!=0L)
        }
    }
