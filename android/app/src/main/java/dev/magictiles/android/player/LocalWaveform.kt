package dev.magictiles.android.player

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.util.LruCache
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.sqrt

internal object LocalWaveform {
    private val cache=LruCache<String,FloatArray>(12)
    suspend fun load(context:Context,source:String):FloatArray? = withContext(Dispatchers.IO){
        cache.get(source)?.let { return@withContext it }
        val uri=Uri.parse(source)
        if(uri.scheme !in setOf("content","file","android.resource")) return@withContext null
        val ex=MediaExtractor()
        var decoder:MediaCodec?=null
        try {
            ex.setDataSource(context,uri,null)
            val index=(0 until ex.trackCount).firstOrNull{ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/")==true} ?: return@withContext null
            val format=ex.getTrackFormat(index)
            val duration=if(format.containsKey(MediaFormat.KEY_DURATION))format.getLong(MediaFormat.KEY_DURATION) else 0
            if(duration<=0L || duration>60L*60*1_000_000) return@withContext null
            ex.selectTrack(index)
            val codec=MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME) ?: return@withContext null)
            decoder=codec;codec.configure(format,null,null,0);codec.start()
            var channels=format.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
            var rate=format.getInteger(MediaFormat.KEY_SAMPLE_RATE).coerceAtLeast(1)
            var floatPcm=false
            val info=MediaCodec.BufferInfo();val bins=DoubleArray(96);val counts=IntArray(96)
            var eosIn=false;var eosOut=false;var stalled=0
            while(!eosOut && stalled<1200){
                currentCoroutineContext().ensureActive()
                var progress=false
                if(!eosIn) {
                    val i=codec.dequeueInputBuffer(3_000)
                    if(i>=0){
                        val buf=codec.getInputBuffer(i) ?: break
                        val n=ex.readSampleData(buf,0)
                        if(n<0){codec.queueInputBuffer(i,0,0,0,MediaCodec.BUFFER_FLAG_END_OF_STREAM);eosIn=true}
                        else {codec.queueInputBuffer(i,0,n,ex.sampleTime,0);ex.advance()}
                        progress=true
                    }
                }
                val out=codec.dequeueOutputBuffer(info,3_000)
                if(out==MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val f=codec.outputFormat
                    channels=f.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1);rate=f.getInteger(MediaFormat.KEY_SAMPLE_RATE).coerceAtLeast(1)
                    floatPcm=f.containsKey(MediaFormat.KEY_PCM_ENCODING) && f.getInteger(MediaFormat.KEY_PCM_ENCODING)==AudioFormat.ENCODING_PCM_FLOAT
                } else if(out>=0){
                    val data=codec.getOutputBuffer(out)?.order(ByteOrder.nativeOrder())
                    if(data!=null) {
                        val bytes=if(floatPcm)4 else 2
                        val frames=info.size/(channels*bytes)
                        for(frame in 0 until frames step 8) {
                            val bin=((info.presentationTimeUs+frame*1_000_000L/rate)*bins.size/duration).toInt().coerceIn(bins.indices)
                            val base=info.offset+frame*channels*bytes
                            for(c in 0 until channels){
                                val v=if(floatPcm)data.getFloat(base+c*bytes).toDouble() else data.getShort(base+c*bytes)/32768.0
                                if(v.isFinite()){bins[bin]+=v*v;counts[bin]++}
                            }
                        }
                    }
                    eosOut=(info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM)!=0
                    codec.releaseOutputBuffer(out,false);progress=true
                }
                stalled=if(progress)0 else stalled+1
            }
            if(!eosOut || counts.sum()==0) return@withContext null
            val rms=FloatArray(bins.size){i->sqrt(bins[i]/counts[i].coerceAtLeast(1)).toFloat()}
            val peak=(rms.maxOrNull() ?: 0f).coerceAtLeast(0.001f)
            FloatArray(rms.size){rms[it]/peak}.also{cache.put(source,it)}
        } catch(e:CancellationException){throw e} catch(_:Exception){null} finally {runCatching{decoder?.stop()};runCatching{decoder?.release()};ex.release()}
    }
}
