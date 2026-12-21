package dev.magictiles.android.game

import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.util.HexFormat

/** Host capture of the exact app analyzer, not Android media ingress. */
internal object AdaptiveCoreCapture {
    @JvmStatic fun main(args:Array<String>){
        require(args.size>=2){"Usage: AdaptiveCoreCapture output.json generated.f32..."}
        val cases=mutableListOf<String>()
        for(path in args.drop(1)){
            val file=File(path);val name=file.nameWithoutExtension
            require(file.extension=="f32"&&name.matches(Regex("[a-z0-9_]+"))&&file.length() in 4..20_000_000&&file.length()%4==0L)
            val bytes=file.readBytes()
            val sha=HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(bytes))
            val a=FloatArray(bytes.size/4);ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).asFloatBuffer().get(a)
            val analysis=AdaptiveAudio.analyzePcmForParity(a,22050)
            for(d in Difficulty.entries){
                val notes=AdaptiveChart.generate(analysis.attacks,analysis.duration,d)
                val stream=notes.joinToString(",","[","]"){n->"""{"id":${n.id},"time":${n.time},"lane":${n.lane},"hold":${n.hold},"chord":${n.chord},"slide":0,"scrollSpeed":${n.speed},"height":0.225,"bends":${n.bends}}"""}
                cases+="""{"fixture":"$name","audioSha256":"$sha","ingress":"f32-core","engine":"Adaptive","actualBackend":"Android spectral core","revision":"android-spectral-adaptive-v1-swift-gap","difficulty":"${d.title}","seed":null,"notes":$stream}"""
            }
        }
        File(args[0]).writeText("""{"schema":"magic-chart-capture/v1","platform":"android","referenceCommit":"e07a2c285e634eeea2bf9cfe3c03776a412dbaa0","cases":${cases.joinToString(",","[","]")}}""")
    }
}
