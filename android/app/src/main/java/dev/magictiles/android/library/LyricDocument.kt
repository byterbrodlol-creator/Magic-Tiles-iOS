package dev.magictiles.android.library

import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction

/** Bounded text from an explicitly selected LRC/TXT, without silently replacing invalid characters. */
internal fun decodeLyricDocument(bytes:ByteArray):String{
    require(bytes.size in 1..1_048_576){"Text file is empty or exceeds 1 MiB"}
    fun header(vararg prefix:Int)=bytes.size>=prefix.size&&prefix.indices.all{(bytes[it].toInt() and 255)==prefix[it]}
    val (charset,skip)=when{
        header(0xEF,0xBB,0xBF)->Charsets.UTF_8 to 3
        header(0xFF,0xFE)->Charsets.UTF_16LE to 2
        header(0xFE,0xFF)->Charsets.UTF_16BE to 2
        else->Charsets.UTF_8 to 0
    }
    val text=try{
        charset.newDecoder().onMalformedInput(CodingErrorAction.REPORT).onUnmappableCharacter(CodingErrorAction.REPORT)
            .decode(ByteBuffer.wrap(bytes,skip,bytes.size-skip)).toString()
    }catch(e:CharacterCodingException){throw IllegalArgumentException("Choose a UTF-8 or UTF-16 text or LRC file",e)}
    require(text.isNotBlank()&&text.none{it.isISOControl()&&it !in "\r\n\t"}){"Choose a text or LRC file"}
    return text
}
