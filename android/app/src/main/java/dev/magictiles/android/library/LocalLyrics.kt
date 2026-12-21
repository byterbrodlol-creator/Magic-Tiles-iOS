package dev.magictiles.android.library

import android.annotation.TargetApi
import android.content.Context
import android.content.Intent
import android.media.*
import android.net.Uri
import android.os.*
import android.speech.*
import kotlinx.coroutines.*
import java.io.*
import java.nio.ByteOrder
import java.util.Locale
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlin.math.*

internal data class WordStamp(val at:Long,val word:String)
internal object LyricDraft {
    private fun norm(s:String)=s.lowercase(Locale.ROOT).filter(Char::isLetterOrDigit)
    private fun stamp(ms:Long)="[%02d:%02d.%02d]".format(Locale.US,ms/60000,ms/1000%60,ms/10%100)
    fun render(parts:List<WordStamp>,existing:String):String{
        val seq=parts.filter{it.word.isNotBlank()&&it.at>=0}.distinctBy{it.at to norm(it.word)}.sortedBy{it.at}
        require(seq.isNotEmpty() && (seq.size<3 || seq.last().at>seq.first().at)){"No reliable timed words were recognized"}
        if(existing.isBlank()){
            val rows=mutableListOf<String>();val group=mutableListOf<WordStamp>()
            fun flush(){if(group.isNotEmpty()){rows+=stamp(group.first().at)+" "+group.joinToString(" "){it.word};group.clear()}}
            for(w in seq){if(group.isNotEmpty()&&(group.size>=8||w.at-group.last().at>1300||w.at-group.first().at>5500))flush();group+=w};flush()
            return rows.joinToString("\n").take(12000)
        }
        // Existing wording is never replaced with an ASR guess. Reject weak alignments.
        val lines=existing.lines().map{it.replace(Regex("""\[\d+:\d+(?:[.:]\d+)?]"""),"").trim()}.filter{it.isNotBlank()}
        require(lines.isNotEmpty())
        var cursor=0;var matches=0;var matchedWords=0;var totalWords=0
        val rendered=lines.map{line->
            val ws=line.split(Regex("\\s+")).map(::norm).filter{it.isNotEmpty()};totalWords+=ws.size
            var best=-1;var count=0;var consumed=0
            for(i in cursor until min(seq.size,cursor+50)){
                if(ws.firstOrNull()!=norm(seq[i].word))continue
                var p=i;var hits=0
                for(token in ws){
                    val hit=(p until min(seq.size,p+3)).firstOrNull{norm(seq[it].word)==token}
                    if(hit!=null){p=hit+1;hits++}
                }
                if(hits>count){count=hits;best=i;consumed=p};if(count==ws.size)break
            }
            if(best>=0 && count>=max(1,ceil(ws.size*.60).toInt())){cursor=consumed;matches++;matchedWords+=count;stamp(seq[best].at)+" "+line}else line
        }
        require(matches>=ceil(lines.size*.7).toInt()&&matchedWords>=ceil(totalWords*.6).toInt()){"Could not reliably align these lyrics; the original is unchanged"}
        return rendered.joinToString("\n")
    }
}

internal object LocalLyrics {
    /** No microphone permission, no remote recognizer and no cloud or network media input. */
    suspend fun draft(ctx:Context,source:Uri,language:String,reference:String,progress:(Int,Int)->Unit):String {
        if(Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            error("Word-timed local transcription requires Android 14 or newer")
        }
        require(source.scheme=="file"){"Download the track to this device first"}
        require(SpeechRecognizer.isOnDeviceRecognitionAvailable(ctx)){"On-device recognition is unavailable"}
        val dir=File(ctx.cacheDir,"asr-"+java.util.UUID.randomUUID()).apply{check(mkdirs())}
        try{
            val parts=decode(source,dir)
            val words=ArrayList<WordStamp>()
            parts.forEachIndexed{i,file->currentCoroutineContext().ensureActive();withContext(Dispatchers.Main){progress(i+1,parts.size)}
                val chunk=recognize(ctx,file,language)
                words+=chunk.map{it.copy(at=it.at+i*40000L)}
            }
            return withContext(Dispatchers.Default){LyricDraft.render(words,reference)}
        }finally{withContext(NonCancellable+Dispatchers.IO){dir.deleteRecursively()}}
    }
    /** Decode into bounded, mono little-endian PCM files; each recognizer owns only a 40s chunk. */
    private suspend fun decode(uri:Uri,dir:File):List<File> =withContext(Dispatchers.IO){
        val extractor=MediaExtractor();var decoder:MediaCodec?=null;var output:BufferedOutputStream?=null
        val chunks=mutableListOf<File>()
        try{
            FileInputStream(requireNotNull(uri.path)).use{extractor.setDataSource(it.fd)}
            val index=(0 until extractor.trackCount).firstOrNull{extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/")==true}?:error("Missing audio")
            extractor.selectTrack(index);val format=extractor.getTrackFormat(index)
            require(format.getLong(MediaFormat.KEY_DURATION) in 1..1_800_000_000L){"Maximum duration: 30 minutes"}
            val codec=MediaCodec.createDecoderByType(requireNotNull(format.getString(MediaFormat.KEY_MIME)));decoder=codec
            codec.configure(format,null,null,0);codec.start()
            var rate=format.getInteger(MediaFormat.KEY_SAMPLE_RATE);var channels=format.getInteger(MediaFormat.KEY_CHANNEL_COUNT);var pcm=AudioFormat.ENCODING_PCM_16BIT
            var end=false;var done=false;var idle=0;var fill=0;var clock=0L;var numerator=0.0;var mt=0;var count=0L
            val info=MediaCodec.BufferInfo()
            while(!done){
                ensureActive()
                if(!end){val i=codec.dequeueInputBuffer(8000);if(i>=0){val b=codec.getInputBuffer(i)!!;b.clear();val n=extractor.readSampleData(b,0)
                    if(n<0){end=true;codec.queueInputBuffer(i,0,0,0,MediaCodec.BUFFER_FLAG_END_OF_STREAM)}else{codec.queueInputBuffer(i,0,n,extractor.sampleTime,0);extractor.advance()}}}
                when(val i=codec.dequeueOutputBuffer(info,8000)){
                    MediaCodec.INFO_TRY_AGAIN_LATER->{require(++idle<3000){"Audio decoder stalled"}}
                    MediaCodec.INFO_OUTPUT_FORMAT_CHANGED->{val fmt=codec.outputFormat;rate=fmt.getInteger(MediaFormat.KEY_SAMPLE_RATE);channels=fmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT);if(fmt.containsKey(MediaFormat.KEY_PCM_ENCODING))pcm=fmt.getInteger(MediaFormat.KEY_PCM_ENCODING)}
                    else->if(i>=0){idle=0;val b=codec.getOutputBuffer(i)!!.order(ByteOrder.LITTLE_ENDIAN);b.position(info.offset);b.limit(info.offset+info.size)
                        val size=when(pcm){AudioFormat.ENCODING_PCM_FLOAT,22->4;21->3;AudioFormat.ENCODING_PCM_8BIT->1;AudioFormat.ENCODING_PCM_16BIT->2;else->error("Unsupported PCM format")}
                        require(channels in 1..16&&rate in 8000..384000)
                        while(b.remaining()>=size*channels){var mono=0.0
                            repeat(channels){mono+=when(pcm){AudioFormat.ENCODING_PCM_FLOAT->b.float*32767.0;22->b.int/65536.0;21->{val v=(b.get().toInt() and 255) or ((b.get().toInt() and 255) shl 8) or (b.get().toInt() shl 16);v/256.0};AudioFormat.ENCODING_PCM_8BIT->((b.get().toInt() and 255)-128)*256.0;else->b.short.toDouble()}}
                            numerator+=mono/channels;mt++;clock+=16000
                            if(clock>=rate){val sample=(numerator/mt).toInt().coerceIn(-32768,32767);numerator=0.0;mt=0
                                while(clock>=rate){clock-=rate
                                    if(fill==0){output?.close();val f=File(dir,"part-${chunks.size}.pcm");chunks+=f;output=f.outputStream().buffered()}
                                    output!!.write(sample and 255);output!!.write((sample ushr 8) and 255);fill=(fill+1)%640000
                                    require(++count<=16000L*1800){"Maximum duration: 30 minutes"}
                                }}
                        }
                        done=(info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM)!=0;codec.releaseOutputBuffer(i,false)
                    }
                }
            };output?.close();output=null;require(chunks.isNotEmpty());chunks
        }finally{output?.close();decoder?.let{runCatching{it.stop()};it.release()};extractor.release()}
    }

    @TargetApi(34)
    private suspend fun recognize(ctx:Context,file:File,language:String):List<WordStamp> = withContext(Dispatchers.Main.immediate){
        val recognizer=SpeechRecognizer.createOnDeviceSpeechRecognizer(ctx)
        val fd=ParcelFileDescriptor.open(file,ParcelFileDescriptor.MODE_READ_ONLY)
        try{
            withTimeout(75000){
                suspendCancellableCoroutine<List<WordStamp>>{continuation->
                    val seen=ArrayList<WordStamp>()
                    fun add(bundle:Bundle){
                        val words=bundle.getParcelableArrayList(SpeechRecognizer.RECOGNITION_PARTS,RecognitionPart::class.java).orEmpty()
                        for(p in words) if(p.timestampMillis in 0..40000 && p.rawText.isNotBlank() && p.confidenceLevel!=RecognitionPart.CONFIDENCE_LEVEL_LOW)
                            seen+=WordStamp(p.timestampMillis,p.formattedText?:p.rawText)
                    }
                    fun finish(){if(continuation.isActive)continuation.resume(seen.toList())}
                    fun fail(msg:String){if(continuation.isActive)continuation.resumeWithException(IllegalStateException(msg))}
                    val intent=Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                        .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE,fd).putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE,true)
                        .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_CHANNEL_COUNT,1).putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_SAMPLING_RATE,16000)
                        .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_ENCODING,AudioFormat.ENCODING_PCM_16BIT)
                        .putExtra(RecognizerIntent.EXTRA_SEGMENTED_SESSION,RecognizerIntent.EXTRA_AUDIO_SOURCE).putExtra(RecognizerIntent.EXTRA_LANGUAGE,language)
                        .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL,RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                        .putExtra(RecognizerIntent.EXTRA_REQUEST_WORD_CONFIDENCE,true).putExtra(RecognizerIntent.EXTRA_REQUEST_WORD_TIMING,true)
                    recognizer.setRecognitionListener(object:RecognitionListener{
                        override fun onReadyForSpeech(params:Bundle?){};override fun onBeginningOfSpeech(){};override fun onRmsChanged(rmsdB:Float){}
                        override fun onBufferReceived(buffer:ByteArray?){};override fun onEndOfSpeech(){};override fun onPartialResults(partialResults:Bundle?){}
                        override fun onEvent(eventType:Int,params:Bundle?){};override fun onSegmentResults(segmentResults:Bundle){add(segmentResults)}
                        override fun onEndOfSegmentedSession(){finish()}
                        override fun onResults(results:Bundle?){if(results!=null)add(results);finish()}
                        override fun onError(error:Int){if(error==SpeechRecognizer.ERROR_NO_MATCH||error==SpeechRecognizer.ERROR_SPEECH_TIMEOUT)finish()else fail("On-device audio-file recognition unavailable ($error)")}
                    })
                    recognizer.checkRecognitionSupport(intent,ctx.mainExecutor,object:RecognitionSupportCallback{
                        override fun onError(error:Int){fail("On-device audio-file recognition unavailable ($error)")}
                        override fun onSupportResult(support:RecognitionSupport){
                            if(!continuation.isActive)return
                            val lang=Locale.forLanguageTag(language).language
                            if(support.installedOnDeviceLanguages.none{Locale.forLanguageTag(it).language==lang}){fail("No offline recognition model installed for $language");return}
                            try{recognizer.startListening(intent)}catch(e:Exception){fail("On-device file recognition could not start")}
                        }
                    })
                }
            }
        }finally{runCatching{recognizer.cancel()};recognizer.destroy();fd.close()}
    }
}
