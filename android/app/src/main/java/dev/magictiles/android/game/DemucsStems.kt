package dev.magictiles.android.game

import ai.onnxruntime.*
import android.app.ActivityManager
import android.content.Context
import android.media.*
import android.net.Uri
import android.os.Process
import android.os.Build
import android.util.AtomicFile
import dev.magictiles.android.model.Track
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.io.*
import java.nio.*
import java.security.MessageDigest
import java.util.UUID
import kotlin.math.*

private val stemNames=listOf("drums","bass","other","vocals")
private const val width=343980
private const val overlap=44100
private const val hop=width-overlap

private const val modelBytes=PhononThreePolicy.modelBytes
private const val modelSha=PhononThreePolicy.modelSha
private const val recordBytes=60
private const val maxRecords=450000
private const val stemSignatureCount=16


internal data class NativeStem(val name:String,val rms:Double,val peak:Double,val events:ByteArray,
    val envelope:FloatArray) {
    fun hasAttack():Boolean {
        val b=ByteBuffer.wrap(events).order(ByteOrder.LITTLE_ENDIAN)
        return (0 until events.size step recordBytes).any{b.getInt(it+32) in 0..4}
    }
}
internal class StemResult(val duration:Double,private val seed:Long,val parts:List<NativeStem>,val vocals:FloatArray) {
    val active:List<String> get()=parts.filter{it.hasAttack()}.map{it.name}
    fun chart(stems:Set<String>,difficulty:Difficulty):List<Tile> {
        require(stems.isNotEmpty() && stems.all{it in stemNames})
        val maxTime=(duration*1e6).toLong()
        val pieces=parts.filter{it.name in stems}.map{p->
            val bytes=p.events.copyOf();val buf=ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
            val tag=when(p.name){"vocals"->-2;"bass"->-3;"other"->-4;else->-1}
            val indexes=(0 until bytes.size step 60).filter{off->
                val kind=buf.getInt(off+32);if(kind==5 && buf.getLong(off+8)==0L && buf.getInt(off+56)==0)buf.putInt(off+40,tag)
                kind!=9 && (kind!=5 || p.name!="drums") && buf.getLong(off)<maxTime
            }
            Triple(bytes,buf,indexes)
        }
        data class Row(val src:Int,val off:Int,val time:Long,val imp:Float)
        require(pieces.sumOf{it.third.size}<=maxRecords)
        val rows=pieces.flatMapIndexed{i,item->item.third.map{off->Row(i,off,item.second.getLong(off),item.second.getFloat(off+24))}}
            .sortedWith(compareBy<Row>{it.time}.thenByDescending{it.imp})
        if(rows.isEmpty())return emptyList()
        val data=ByteArray(rows.size*60);rows.forEachIndexed{i,r->pieces[r.src].first.copyInto(data,i*60,r.off,r.off+60)}
        return unpackPhonon(difficulty,PhononBridge.chartWithEvents(data,difficulty.ordinal,difficulty.speed,seed,maxTime))
    }
    /** Corroborate the original mix rather than inserting arbitrary attacks or shifting their times. */
    fun fuse(base:PhononResult):PhononResult {
        require(abs(duration-base.duration)<.05 && active.size>=2)
        val b=ByteBuffer.wrap(base.eventData.copyOf()).order(ByteOrder.LITTLE_ENDIAN)
        val data=parts.filter{it.events.isNotEmpty()}.map{p->
            val v=ByteBuffer.wrap(p.events).order(ByteOrder.LITTLE_ENDIAN)
            p.name to Pair(v,(0 until p.events.size step 60).filter{v.getInt(it+32)<=4 && v.getFloat(it+20)>=.55f})
        }
        val cursors=IntArray(data.size)
        val extra=ArrayList<ByteArray>()
        for(off in 0 until b.capacity() step 60){
            val kind=b.getInt(off+32);if(kind>4)continue;val time=b.getLong(off)
            var evidence=0;var best=0f;var tag:Pair<ByteBuffer,Int>?=null
            data.forEachIndexed{i,(name,track)->
                val (s,idx)=track
                while(cursors[i]<idx.size && s.getLong(idx[cursors[i]])<time-35000)cursors[i]++
                var j=cursors[i];var win=-1;var weight=0f
                while(j<idx.size && s.getLong(idx[j])<=time+35000){val n=idx[j++]
                    if(name=="drums" && kind!=0 && kind!=1)continue
                    val w=s.getFloat(n+20)*s.getFloat(n+24)*(1f-abs(s.getLong(n)-time)/70000f)
                    if(w>weight){weight=w;win=n}}
                if(win>=0){evidence++;if(name!="drums" && s.getInt(win+36)>=0 && s.getInt(win+52) and 2!=0 && weight>best){best=weight;tag=s to win}}
            }
            if(evidence>0){
                b.putFloat(off+20,min(1f,b.getFloat(off+20)+.04f*evidence));b.putFloat(off+24,min(1f,b.getFloat(off+24)+.035f*evidence))
                tag?.let{(s,n)->b.putInt(off+36,s.getInt(n+36));b.putLong(off+8,min((base.duration*1e6).toLong()-time,max(b.getLong(off+8),s.getLong(n+8))))
                    b.putInt(off+52,b.getInt(off+52) or s.getInt(n+52));b.putInt(off+56,max(b.getInt(off+56),s.getInt(n+56)))}
            }
        }
        for(part in parts.filter{it.name!="drums"}){
            val p=ByteBuffer.wrap(part.events).order(ByteOrder.LITTLE_ENDIAN);val tag=when(part.name){"vocals"->-2;"bass"->-3;else->-4}
            for(off in 0 until part.events.size step 60){if(p.getInt(off+32)==5 && p.getLong(off+8)==0L && p.getInt(off+56)==0 && p.getLong(off)<base.duration*1e6){
                require(b.capacity()/recordBytes+extra.size<maxRecords){"Too many fused Phonon events"}
                val row=part.events.copyOfRange(off,off+60);ByteBuffer.wrap(row).order(ByteOrder.LITTLE_ENDIAN).putInt(40,tag);extra+=row}}
        }
        val joined=b.array()+ByteArray(extra.size*60);extra.forEachIndexed{i,v->v.copyInto(joined,b.capacity()+i*60)}
        require(joined.size/60<=450000);val buf=ByteBuffer.wrap(joined).order(ByteOrder.LITTLE_ENDIAN)
        val order=(0 until joined.size step 60).sortedWith(compareBy<Int>{buf.getLong(it)}.thenBy{buf.getInt(it+32)}.thenBy{buf.getInt(it+40)}.thenBy{buf.getInt(it+36)})
        val sorted=ByteArray(joined.size);order.forEachIndexed{i,o->joined.copyInto(sorted,i*60,o,o+60)}
        val us=(base.duration*1e6).toLong()
        val charts=Difficulty.entries.map{d->
            PhononBridge.chartWithEvents(sorted,d.ordinal,d.speed,seed,us).also{
                val notes=unpackPhonon(d,it)
                require(StudioMap(d,notes).issue(base.duration)==null){"Invalid separated chart geometry"}
            }
        }
        return PhononResult(base.duration,base.bpm,true,charts,sorted,vocals,neuralSeparation=true)
    }
}

internal object DemucsStems {
    private val lock=Mutex()
    private data class VerifiedModel(val path:String,val modified:Long)
    private var verified:VerifiedModel?=null
    private fun modelPath(c:Context)=File(c.cacheDir,"htdemucs-"+modelSha.take(16)+".onnx")
    private fun staged(c:Context)=modelPath(c).length()==modelBytes
    fun readiness(c:Context):StemReadiness {
        val am=c.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val memory=ActivityManager.MemoryInfo();am.getMemoryInfo(memory)
        val asset=runCatching{c.assets.list("phonon")?.contains("htdemucs.onnx")==true}.getOrDefault(false)
        return PhononThreePolicy.readiness(asset,Process.is64Bit(),Build.SUPPORTED_64_BIT_ABIS.toList(),
            am.isLowRamDevice,memory.lowMemory,memory.totalMem,memory.availMem,c.cacheDir.usableSpace,staged(c))
    }
    fun available(context:Context):Boolean=readiness(context)==StemReadiness.READY
    private fun modelFile(c:Context,check:()->Unit):File{
        val dest=modelPath(c)
        fun digest(src:InputStream,sink:OutputStream?=null):Boolean{
            val digest=MessageDigest.getInstance("SHA-256");val buf=ByteArray(128*1024);var total=0L
            while(true){check();val n=src.read(buf);if(n<0)break;total+=n
                if(total>modelBytes)return false
                digest.update(buf,0,n);sink?.write(buf,0,n)
            }
            return total==modelBytes && VionEnvelope.hex(digest.digest())==modelSha
        }
        fun stamp()=VerifiedModel(dest.path,dest.lastModified())
        check()
        if(staged(c)){
            if(stamp()==verified)return dest
            if(dest.inputStream().use{digest(it)}){verified=stamp();return dest}
        }
        require(c.cacheDir.usableSpace>=PhononThreePolicy.storage(0.0,false)){"Not enough storage to verify the Phonon 3 model"}
        val tmp=File.createTempFile("demucs-model-",".part",c.cacheDir)
        try{
            require(c.assets.open("phonon/htdemucs.onnx").use{src->tmp.outputStream().use{dst->digest(src,dst)}}){"Model verification failed"}
            check();require(tmp.renameTo(dest)){"Could not stage Phonon 3 model"}
            verified=stamp();return dest
        }finally{tmp.delete()}
    }

    private fun cached(context:Context,track:Track):AtomicFile?=track.id.takeIf{it.matches(Regex("[0-9a-f]{64}"))}?.let{
        val dir=File(context.cacheDir,"stem-events-v3").apply{mkdirs()};AtomicFile(File(dir,it+"-"+modelSha.take(8)))
    }
    private fun read(f:AtomicFile,seed:Long):StemResult? {
        if(f.baseFile.length() !in 24..48000000)return null
        return try{DataInputStream(f.openRead().buffered()).use{s->
            require(s.readInt()==2);val d=s.readDouble();require(d>0 && d<=600.01)
            var remaining=f.baseFile.length()-12L
            val parts=stemNames.map{name->val rms=s.readDouble();val peak=s.readDouble();val n=s.readInt()
                val envelope=FloatArray(stemSignatureCount){s.readFloat()}
                remaining-=20L+stemSignatureCount*4+n
                require(rms.isFinite() && rms>=0 && peak.isFinite() && peak>=0 && envelope.all{it.isFinite()&&it>=0} &&
                    n in 0..maxRecords*recordBytes && n%recordBytes==0 && remaining>=0)
                NativeStem(name,rms,peak,ByteArray(n).also{s.readFully(it)},envelope)
            }
            val n=s.readInt();require(n in 1..12500);val levels=FloatArray(n){s.readFloat()};require(levels.all{it.isFinite()&&it>=0} && s.read()==-1)
            StemResult(d,seed,parts,levels)
        }}catch(_:IOException){null}catch(_:IllegalArgumentException){null}
    }

    suspend fun analyze(context:Context,track:Track,progress:(Float)->Unit):StemResult=withContext(Dispatchers.IO){lock.withLock{
        val state=readiness(context);require(state==StemReadiness.READY){state.reason}
        val uri=Uri.parse(track.uri)
        require(uri.scheme in setOf("file","content","android.resource") && uri.authority!="${context.packageName}.cloud"){
            "Download the audio to this device before separating stems."
        }
        val seconds=track.durationMs/1000.0;require(seconds>0 && seconds<=600){"Stem analysis supports up to ten minutes"}
        val seed=track.id.take(16).toULongOrNull(16)?.toLong()?:0
        val cache=cached(context,track);cache?.let{read(it,seed)}?.takeIf{abs(it.duration-seconds)<.15}
            ?.let{progress(1f);return@withLock it}
        require(context.cacheDir.usableSpace>=PhononThreePolicy.storage(seconds,staged(context))){"Not enough free storage for stem analysis"}
        val coro=currentCoroutineContext()
        // Verify/stage before opening large stem scratch streams. No network request.
        val model=modelFile(context){coro.ensureActive()}
        require(context.cacheDir.usableSpace>=PhononThreePolicy.storage(seconds,true)){"Not enough free storage for stem analysis"}
        val temp=File(context.cacheDir,"stems-"+UUID.randomUUID()).apply{check(mkdirs())}
        val files=stemNames.map{File(temp,it+".mono")};val streams=ArrayList<BufferedOutputStream>(4)
        val power=DoubleArray(4);val peaks=DoubleArray(4);var frames=0L
        val signatures=Array(4){DoubleArray(stemSignatureCount)}
        val signatureFrames=IntArray(stemSignatureCount)
        val expectedFrames=max(1L,(seconds*44100).roundToLong())
        val vocalRms=FxRms(44100)
        try{
            files.forEach{coro.ensureActive();streams+=it.outputStream().buffered(65536)}
            progress(0f);coro.ensureActive()
            val outRes=streams.map{stream->val chunk=ByteBuffer.allocate(4096*4).order(ByteOrder.LITTLE_ENDIAN)
                MonoResampler(44100){b,n->chunk.clear();for(i in 0 until n)chunk.putFloat(b[i]);stream.write(chunk.array(),0,n*4)}}
            try{
                val env=OrtEnvironment.getEnvironment()
                val opts=OrtSession.SessionOptions().apply{
                    setOptimizationLevel(OrtSession.SessionOptions.OptLevel.NO_OPT);setIntraOpNumThreads(1);setInterOpNumThreads(1)
                    setMemoryPatternOptimization(false);setCPUArenaAllocator(false)
                }
                val session=try{env.createSession(model.path,opts)}finally{opts.close()}
                session.use{s->
                    val input=Array(2){FloatArray(width)};val output=Array(8){FloatArray(width)}
                    var filled=0;var tail:Array<FloatArray>?=null
                    val direct=ByteBuffer.allocateDirect(width*2*4).order(ByteOrder.nativeOrder()).asFloatBuffer()
                    OnnxTensor.createTensor(env,direct,longArrayOf(1,2,width.toLong())).use{tensor->
                        fun emit(data:Array<FloatArray>,n:Int){
                            for(part in 0..3){val a=data[part*2];val b=data[part*2+1]
                                for(i in 0 until n){val l=a[i];val r=b[i];require(l.isFinite()&&r.isFinite()){"Invalid separated samples"}
                                    val pow=(l.toDouble()*l+r.toDouble()*r)*.5;power[part]+=pow;peaks[part]=max(peaks[part],max(abs(l),abs(r)).toDouble())
                                    val bucket=((frames+i)*stemSignatureCount/expectedFrames).toInt().coerceAtMost(stemSignatureCount-1)
                                    signatures[part][bucket]+=pow;if(part==0)signatureFrames[bucket]++
                                    outRes[part].sample((l+r)*.5f);if(part==3)vocalRms.sample(sqrt(pow).toFloat())}}
                            frames+=n;require(frames<=44100L*600+4410)
                            progress((frames/(seconds*44100)*.68).coerceIn(0.0,.68).toFloat())
                        }
                        fun predict(end:Boolean){
                            coro.ensureActive()
                            if(end && tail!=null && filled<=overlap){emit(tail!!,filled);return}
                            input.forEach{if(end)it.fill(0f,filled,width)}
                            direct.rewind();direct.put(input[0]);direct.put(input[1]);direct.rewind()
                            s.run(mapOf("mix" to tensor)).use{r->val y=r.get("stems").get() as OnnxTensor
                                require(y.info.shape.contentEquals(longArrayOf(1,4,2,width.toLong())));val buf=y.floatBuffer;output.forEach{buf.get(it)}}
                            coro.ensureActive();val prev=tail
                            if(prev!=null)for(ch in 0..7)for(i in 0 until min(overlap,filled)){
                                val w=(i+1f)/(overlap+1);output[ch][i]=prev[ch][i]*(1-w)+output[ch][i]*w}
                            emit(output,if(end)filled else hop)
                            if(!end){tail=Array(8){output[it].copyOfRange(hop,width)};input.forEach{it.copyInto(it,0,hop,width)};filled=overlap}
                        }
                        decodeStereo(context,track,{coro.ensureActive()}){l,r->
                            var i=0;while(i<l.size){val n=min(width-filled,l.size-i);l.copyInto(input[0],filled,i,i+n);r.copyInto(input[1],filled,i,i+n)
                                i+=n;filled+=n;if(filled==width)predict(false)}
                        }
                        if(filled>0)predict(true)
                    }
                }
                outRes.forEach{it.finish()}
            } finally {streams.forEach{runCatching{it.close()}}}
            require(frames>0 && abs(frames/44100.0-seconds)<.15){"Stem timeline differs from audio"}
            val levels=power.map{sqrt(it/frames)};val loudest=levels.max();val peak=peaks.max()
            val parts=files.mapIndexed{i,file->
                coro.ensureActive()
                val events=if(levels[i]<max(.00005,loudest*.005) && peaks[i]<max(.0005,peak*.02))ByteArray(0) else
                    analyzeMono(context,file,{coro.ensureActive()}){p->progress(.68f+(i+p)*.08f)}
                val signature=FloatArray(stemSignatureCount){j->sqrt(signatures[i][j]/signatureFrames[j].coerceAtLeast(1)).toFloat()}
                file.delete();NativeStem(stemNames[i],levels[i],peaks[i],events,signature)
            }
            val result=StemResult(frames/44100.0,seed,parts,vocalRms.finish())
            coro.ensureActive()
            if(parts.sumOf{it.events.size.toLong()}<47_000_000L)cache?.let{f->
                var out:FileOutputStream?=null
                try{
                    val stream=f.startWrite();out=stream;val s=DataOutputStream(stream.buffered());s.writeInt(2);s.writeDouble(result.duration)
                    parts.forEach{p->coro.ensureActive();s.writeDouble(p.rms);s.writeDouble(p.peak);s.writeInt(p.events.size)
                        p.envelope.forEach(s::writeFloat);s.write(p.events)}
                    s.writeInt(result.vocals.size);for(v in result.vocals)s.writeFloat(v);s.flush();coro.ensureActive()
                    f.finishWrite(stream);out=null
                    var bytes=0L;f.baseFile.parentFile?.listFiles()?.sortedByDescending{it.lastModified()}?.forEach{bytes+=it.length();if(bytes>96*1024*1024)it.delete()}
                }catch(_:IOException){}finally{out?.let{f.failWrite(it)}}
            }
            progress(1f);result
        }finally{streams.forEach{runCatching{it.close()}};temp.deleteRecursively()}
    }}

    private fun analyzeMono(c:Context,file:File,check:()->Unit,progress:(Float)->Unit):ByteArray {
        check()
        val h=PhononBridge.create();check(h!=0L)
        try{BasicPitch(c).use{model->val bytes=ByteArray(16384);val b=ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
            val f=FloatArray(4096);var read=0L
            DataInputStream(file.inputStream().buffered()).use{s->while(read<file.length()){
                check();val n=minOf(bytes.size.toLong(),file.length()-read).toInt();require(n%4==0)
                s.readFully(bytes,0,n);b.position(0);b.asFloatBuffer().get(f,0,n/4)
                PhononBridge.push(h,f,n/4);model.push(h,f,n/4);read+=n;progress(read.toFloat()/file.length())
            }}
            check();model.finish(h);check();PhononBridge.finish(h);return PhononBridge.events(h)
        }}finally{PhononBridge.close(h)}
    }

    private fun decodeStereo(c:Context,t:Track,check:()->Unit,emit:(FloatArray,FloatArray)->Unit) {
        val ex=MediaExtractor();var decoder:MediaCodec?=null
        try{
            ex.setDataSource(c,Uri.parse(t.uri),null);val index=(0 until ex.trackCount).first{ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/")==true}
            val fmt=ex.getTrackFormat(index);ex.selectTrack(index)
            val d=MediaCodec.createDecoderByType(requireNotNull(fmt.getString(MediaFormat.KEY_MIME)));decoder=d;d.configure(fmt,null,null,0);d.start()
            var rate=fmt.getInteger(MediaFormat.KEY_SAMPLE_RATE);var channels=fmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT);var pcm=AudioFormat.ENCODING_PCM_16BIT
            var left=FloatArray(0)
            fun make(rate:Int)= arrayOf(MonoResampler(rate,44100){b,n->left=b.copyOf(n)},MonoResampler(rate,44100){b,n->require(left.size==n);emit(left,b.copyOf(n))})
            require(rate in 8000..384000);var res=make(rate)
            var end=false;var drain=false;var stall=0;val info=MediaCodec.BufferInfo()
            while(!drain){
                check()
                if(!end){val k=d.dequeueInputBuffer(5000);if(k>=0){val b=d.getInputBuffer(k)!!;b.clear();val n=ex.readSampleData(b,0)
                    if(n<0){d.queueInputBuffer(k,0,0,0,MediaCodec.BUFFER_FLAG_END_OF_STREAM);end=true}else{d.queueInputBuffer(k,0,n,max(0L,ex.sampleTime),0);ex.advance()}}}
                when(val k=d.dequeueOutputBuffer(info,10000)){
                    MediaCodec.INFO_OUTPUT_FORMAT_CHANGED->{val out=d.outputFormat;val new=out.getInteger(MediaFormat.KEY_SAMPLE_RATE);require(new in 8000..384000)
                        if(new!=rate){require(res[0].count==0L);rate=new;res=make(rate)};channels=out.getInteger(MediaFormat.KEY_CHANNEL_COUNT);if(out.containsKey(MediaFormat.KEY_PCM_ENCODING))pcm=out.getInteger(MediaFormat.KEY_PCM_ENCODING)}
                    MediaCodec.INFO_TRY_AGAIN_LATER->require(++stall<500){"Decoder stalled"}
                    else->if(k>=0){stall=0;try{
                        if(info.size>0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG==0){require(channels in 1..32);val b=d.getOutputBuffer(k)!!.order(ByteOrder.nativeOrder());b.position(info.offset);b.limit(info.offset+info.size)
                            val size=when(pcm){AudioFormat.ENCODING_PCM_8BIT->1;AudioFormat.ENCODING_PCM_16BIT->2;AudioFormat.ENCODING_PCM_FLOAT,22->4;21->3;else->error("Unsupported PCM encoding")}
                            while(b.remaining()>=size*channels){var l=0f;var r=0f
                                repeat(channels){ch->val value=when(pcm){AudioFormat.ENCODING_PCM_FLOAT->b.float;AudioFormat.ENCODING_PCM_8BIT->((b.get().toInt() and 255)-128)/128f
                                    21->{val lo=b.get().toInt() and 255;val mid=b.get().toInt() and 255;val hi=b.get().toInt();((hi shl 16) or (mid shl 8) or lo)/8388608f}
                                    22->b.int/2147483648f;else->b.short/32768f}
                                    if(ch==0)l=value;if(ch==1)r=value}
                                res[0].sample(l);res[1].sample(if(channels==1)l else r)
                            }
                            require(res[0].count<=44100L*601){"Track exceeds 10-minute limit"}
                        }
                        drain=info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM!=0
                    }finally{d.releaseOutputBuffer(k,false)}}
                }
            }
            res[0].finish();res[1].finish()
        }finally{decoder?.let{runCatching{it.stop()};it.release()};ex.release()}
    }
}
