package dev.magictiles.android.game

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import java.nio.ByteOrder
import kotlin.math.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext

internal data class TrackAnalysis(val duration:Double,val attacks:List<Attack>,val bpm:Double?,val loudness:FloatArray=FloatArray(0))
internal object AdaptiveAudio {
    suspend fun analyze(context:Context,uri:Uri,progress:(Float)->Unit):TrackAnalysis = decode(context,uri,progress,null,null)

    /** Test probe of the same installed MediaCodec decoder and the exact samples seen by the analyzer. */
    internal suspend fun traceIngressForParity(context:Context,uri:Uri,
        onInput:(Int,Int,Float)->Unit,onAnalysis:(Double,Float)->Unit):TrackAnalysis =
        decode(context,uri,{},onInput,onAnalysis)

    private suspend fun decode(context:Context,uri:Uri,progress:(Float)->Unit,
        onInput:((Int,Int,Float)->Unit)?,onAnalysis:((Double,Float)->Unit)?):TrackAnalysis = withContext(Dispatchers.IO) {
        val scope=currentCoroutineContext()
        val extractor=MediaExtractor()
        var decoder:MediaCodec?=null
        try {
            extractor.setDataSource(context,uri,null)
            val index=(0 until extractor.trackCount).firstOrNull{
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/")==true
            } ?: error("No audio track")
            val input=extractor.getTrackFormat(index)
            val duration=if(input.containsKey(MediaFormat.KEY_DURATION)) input.getLong(MediaFormat.KEY_DURATION)/1e6 else 0.0
            val codec=MediaCodec.createDecoderByType(requireNotNull(input.getString(MediaFormat.KEY_MIME)))
            decoder=codec
            extractor.selectTrack(index)
            codec.configure(input,null,null,0)
            codec.start()
            var rate=input.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            var channels=input.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            var pcm=AudioFormat.ENCODING_PCM_16BIT
            var inputPipeline=AdaptiveDecode(rate,onAnalysis)
            var inputEnded=false
            var done=false
            var lastProgress=-1
            var stalls=0
            val info=MediaCodec.BufferInfo()
            while(!done) {
                scope.ensureActive()
                if(!inputEnded) {
                    val slot=codec.dequeueInputBuffer(5_000)
                    if(slot>=0) {
                        val buf=checkNotNull(codec.getInputBuffer(slot))
                        buf.clear()
                        val size=extractor.readSampleData(buf,0)
                        if(size<0) {
                            codec.queueInputBuffer(slot,0,0,0,MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputEnded=true
                        } else {
                            codec.queueInputBuffer(slot,0,size,max(0L,extractor.sampleTime),0)
                            extractor.advance()
                        }
                    }
                }
                val out=codec.dequeueOutputBuffer(info,10_000)
                when {
                    out==MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val format=codec.outputFormat
                        val newRate=format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        channels=format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                        if(format.containsKey(MediaFormat.KEY_PCM_ENCODING)) pcm=format.getInteger(MediaFormat.KEY_PCM_ENCODING)
                        if(newRate!=rate) {
                            check(inputPipeline.frames==0L){"Audio sample rate changes midstream"}
                            rate=newRate;inputPipeline=AdaptiveDecode(rate,onAnalysis)
                        }
                        stalls=0
                    }
                    out>=0 -> {
                        stalls=0
                        try {
                            if(info.size>0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG==0) {
                                val buf=checkNotNull(codec.getOutputBuffer(out)).order(ByteOrder.nativeOrder())
                                buf.position(info.offset);buf.limit(info.offset+info.size)
                                val bytes=when(pcm){
                                    AudioFormat.ENCODING_PCM_FLOAT->4
                                    AudioFormat.ENCODING_PCM_16BIT->2
                                    AudioFormat.ENCODING_PCM_8BIT->1
                                    else->error("Unsupported PCM format")
                                }
                                check(channels in 1..32)
                                while(buf.remaining()>=channels*bytes) {
                                    var value=0f;var power=0.0
                                    repeat(channels) {
                                        val v=when(pcm){
                                            AudioFormat.ENCODING_PCM_FLOAT->buf.float
                                            AudioFormat.ENCODING_PCM_8BIT->((buf.get().toInt() and 255)-128)/128f
                                            else->buf.short/32768f
                                        };value+=v;power+=v.toDouble()*v
                                    }
                                    inputPipeline.rms.addPower(power/channels)
                                    val mono=if(value.isFinite()) value/channels else 0f
                                    onInput?.invoke(rate,channels,mono)
                                    inputPipeline.push(mono)
                                }
                                if(duration>0) {
                                    val p=(inputPipeline.frames/rate.toDouble()/duration*.82).coerceIn(0.0,.82)
                                    if((p*100).toInt()>lastProgress) {lastProgress=(p*100).toInt();progress(p.toFloat())}
                                }
                            }
                            done=info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                        } finally {codec.releaseOutputBuffer(out,false)}
                    }
                    else -> if(++stalls>1800) error("Audio decoder stalled")
                }
            }
            val decodedDuration=inputPipeline.frames/rate.toDouble()
            check(decodedDuration>0){"The audio track is empty"}
            inputPipeline.finish(if(duration>0)duration else decodedDuration,progress){scope.ensureActive()}
        } finally {
            runCatching{decoder?.release()}
            extractor.release()
        }
    }

    /** Raw fixture ingress into the same spectral analyzer used by MediaCodec, for parity diagnosis. */
    internal fun analyzePcmForParity(samples:FloatArray,rate:Int):TrackAnalysis {
        require(samples.isNotEmpty()&&rate in 8000..384000&&samples.all{it.isFinite()})
        val rms=FxRms(rate);val spectral=Spectral(rate.toDouble())
        for(sample in samples){rms.sample(sample);spectral.push(sample)}
        val (events,bpm)=spectral.finish({},{})
        return TrackAnalysis(samples.size.toDouble()/rate,events,bpm,rms.finish())
    }
    private class AdaptiveDecode(rate:Int,private val onAnalysis:((Double,Float)->Unit)?){
        val rms=FxRms(rate)
        private val spectral by lazy {Spectral(input.analysisRate)}
        private val input:AdaptivePcmGroups=AdaptivePcmGroups(rate,::spectrumFrame)
        private fun spectrumFrame(sample:Float){
            spectral.push(sample)
            onAnalysis?.invoke(input.analysisRate,sample)
        }
        val frames get()=input.sourceFrames
        fun push(sample:Float)=input.push(sample)
        fun finish(duration:Double,progress:(Float)->Unit,check:()->Unit):TrackAnalysis{
            input.finish()
            val (events,bpm)=spectral.finish(progress,check)
            return TrackAnalysis(duration,events,bpm,rms.finish())
        }
    }
    private data class Frame(val energy:Double,val low:Double,val mid:Double,val high:Double,val pitch:Double,val tonal:Double)
    private class Spectral(private val rate:Double) {
        private val n=2048
        private val hop=max(1,(rate*.012).toInt())
        private val dt=hop.toDouble()/rate
        private val hz=rate.toDouble()/n
        private val lowEnd=max(2,(180/hz).toInt())
        private val midEnd=max(lowEnd+1,(2200/hz).toInt())
        private val upper=min(n/2-1,(9000/hz).toInt())
        private val pitchLo=max(2,(120/hz).toInt())
        private val pitchHi=min(upper,(1800/hz).toInt())
        private val ring=FloatArray(n)
        private val rev=IntArray(n){Integer.reverse(it) ushr 21}
        private val cosine=DoubleArray(n/2){cos(-2*PI*it/n)}
        private val sine=DoubleArray(n/2){sin(-2*PI*it/n)}
        private val window=DoubleArray(n){.5-.5*cos(2*PI*it/(n-1))}
        private val real=DoubleArray(n);private val imag=DoubleArray(n);private val previous=DoubleArray(n/2)
        private val frames=ArrayList<Frame>()
        var samples=0L
            private set
        private var center=0L
        fun push(value:Float) {
            ring[(samples%n).toInt()]=value
            samples++
            if(samples>=center+n/2) {frame();center+=hop}
        }
        private fun frame() {
            for(i in 0 until n) {
                val j=center-n/2+i
                real[rev[i]]=if(j in 0 until samples) ring[(j%n).toInt()]*window[i] else 0.0
                imag[rev[i]]=0.0
            }
            var len=2
            while(len<=n) {
                val half=len/2;val stride=n/len
                for(start in 0 until n step len) for(j in 0 until half) {
                    val a=start+j;val b=a+half;val k=j*stride
                    val tr=cosine[k]*real[b]-sine[k]*imag[b]
                    val ti=sine[k]*real[b]+cosine[k]*imag[b]
                    real[b]=real[a]-tr;imag[b]=imag[a]-ti
                    real[a]+=tr;imag[a]+=ti
                }
                len*=2
            }
            var lo=0.0;var mid=0.0;var hi=0.0;var energy=0.0
            var peak=0.0;var tonal=0.0;var bin=0
            for(k in 1..upper) {
                val power=(real[k]*real[k]+imag[k]*imag[k])/(n*n)
                energy+=power
                val v=ln1p(power*24000);val diff=max(0.0,v-previous[k]);previous[k]=v
                when{ k<=lowEnd->lo+=diff;k<=midEnd->mid+=diff;else->hi+=diff }
                if(k in pitchLo..pitchHi) {tonal+=power;if(power>peak){peak=power;bin=k}}
            }
            frames+=Frame(sqrt(energy),lo/lowEnd,mid/(midEnd-lowEnd),hi/max(1,upper-midEnd),bin*hz,peak/max(1e-12,tonal))
        }
        fun finish(progress:(Float)->Unit,check:()->Unit):Pair<List<Attack>,Double?> {
            while(center<samples) {check();frame();center+=hop}
            val maxEnergy=frames.maxOfOrNull{it.energy}?:0.0
            if(maxEnergy<=.00005) return emptyList<Attack>() to null
            progress(.84f)
            fun percentile(values:List<Double>,p:Double):Double=if(values.isEmpty()) 0.0 else values.sorted()[((values.size-1)*p).toInt()]
            fun scale(block:(Frame)->Double)=max(.00001,percentile(frames.map(block).filter{it>.00001},.95))
            val ls=scale{it.low};val ms=scale{it.mid};val hs=scale{it.high}
            val count=frames.size
            val signal=DoubleArray(count){i->
                val f=frames[i];val l=min(3.0,f.low/ls);val m=min(3.0,f.mid/ms);val h=min(3.0,f.high/hs)
                maxOf(l*.85,m,h*.9)+(l+m+h)*.22
            }
            val prefix=DoubleArray(count+1)
            for(i in signal.indices) prefix[i+1]=prefix[i]+signal[i]
            val radius=max(4,(.30/dt).toInt());val floor=max(.00005,maxEnergy*.008)
            val peakRadius=max(1,(.035/dt).toInt());val peaks=ArrayList<Int>()
            for(i in frames.indices) {
                if(i%256==0) check()
                if(frames[i].energy<floor) continue
                val a=max(0,i-radius);val b=min(count-1,i+radius)
                val v=signal[i]
                if(v<max(.12,(prefix[b+1]-prefix[a])/(b-a+1)*1.35+.035)) continue
                if((max(0,i-peakRadius)..min(count-1,i+peakRadius)).any{signal[it]>v || (signal[it]==v && it<i)}) continue
                val last=peaks.lastOrNull()
                if(last!=null && (i-last)*dt<.065) {if(v>signal[last]) peaks[peaks.lastIndex]=i}
                else peaks+=i
            }
            if(peaks.isEmpty()) frames.indexOfFirst{it.energy>floor}.takeIf{it>=0}?.let(peaks::add)
            var period=0.0;var phase=0.0
            if(peaks.size>=6) {
                val pulse=DoubleArray(count)
                peaks.forEach{pulse[it]=min(3.0,signal[it])}
                val energy=pulse.sumOf{it*it};var best=0.0;var bestLag=0
                for(lag in max(1,(.30/dt).toInt())..min(count-1,(.95/dt).toInt())) {
                    check()
                    if(energy<=0) break
                    var corr=0.0
                    for(i in peaks) if(i>=lag) {
                        val j=i-lag
                        corr+=pulse[i]*maxOf(pulse[j],pulse.getOrElse(j-1){0.0}*.7,pulse.getOrElse(j+1){0.0}*.7)
                    }
                    val v=corr/energy*(1-.13*abs(lag*dt-.50)/.50)
                    if(v>best) {best=v;bestLag=lag}
                }
                if(best>=.16 && bestLag>0) {
                    period=bestLag*dt
                    phase=atan2(peaks.sumOf{sin(it*dt/period*2*PI)*pulse[it]},peaks.sumOf{cos(it*dt/period*2*PI)*pulse[it]})/(2*PI)*period
                }
            }
            val ref=max(.2,percentile(peaks.map{signal[it]},.9))
            fun unit(v:Double)=v.coerceIn(0.0,1.0)
            val events=peaks.mapIndexed{idx,i->
                if(idx%64==0) check()
                if(idx%128==0) progress((.85+.14*idx/max(1,peaks.size)).toFloat())
                val nearby=frames.subList(max(0,i-2),min(count,i+3));val t=i*dt
                val bass=unit(nearby.maxOf{it.low}/ls/1.5)
                val middle=unit(nearby.maxOf{it.mid}/ms/1.5);val high=unit(nearby.maxOf{it.high}/hs/1.5)
                val begin=min(count-1,i+max(1,(.075/dt).toInt()));val limit=min(count-1,i+(2.4/dt).toInt())
                var tail=begin;val pitches=ArrayList<Double>()
                val anchor=(begin..min(limit,begin+(.12/dt).toInt())).firstOrNull{frames[it].let{f->f.tonal>=.075 && f.pitch>0 && f.energy>=floor}}
                if(anchor!=null) {
                    val minimum=max(floor,frames[anchor].energy*.16);val tolerated=max(2,(.095/dt).toInt());var bad=0
                    for(j in anchor..limit) {
                        val f=frames[j]
                        if(f.energy>=minimum&&f.tonal>=.055&&f.pitch>0) {tail=j;bad=0;pitches+=f.pitch}
                        else if(++bad>tolerated) break
                    }
                }
                val sustain=((tail-i)*dt).takeIf{tail>begin && it>=.34}?:0.0
                var motion=emptyList<Double>()
                if(sustain>=.65 && pitches.size>=8) {
                    val k=min(5,max(2,(sustain/.26).toInt()))
                    val path=(0 until k).map{j->percentile(pitches.subList(j*pitches.size/k,max(j*pitches.size/k+1,(j+1)*pitches.size/k)),.5)}
                    val offsets=path.map{12*log2(max(1.0,it)/max(1.0,path.first()))}
                    val span=offsets.maxOf(::abs)
                    if(span>=2) motion=offsets.map{(it/span).coerceIn(-1.0,1.0)}
                }
                val cycles=if(period>0) (t-phase)/period else 0.0
                val d=abs(cycles-round(cycles))*period
                Attack(t,unit(signal[i]/ref),bass,high,min(bass,max(middle,high)),sustain,
                    frames[i].pitch.takeIf{it>0}?:frames[begin].pitch,motion,if(period>0) exp(-d*d/.004) else 0.0)
            }
            progress(1f)
            return events to period.takeIf{it>0}?.let{60/it}
        }
    }
}
