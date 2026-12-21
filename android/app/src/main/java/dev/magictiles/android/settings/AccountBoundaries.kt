package dev.magictiles.android.settings

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.net.URL
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.net.ssl.HttpsURLConnection

internal interface AccountVault {
    fun read():JSONObject?
    fun write(data:JSONObject)
}
/** The production vault always uses an AndroidKeyStore key and the existing no-backup AtomicFile. */
internal class AndroidAccountVault(
    private val path:File,
    private val alias:String="magic.account.v1",
):AccountVault {
    private val file=AtomicFile(path)
    private fun key():SecretKey {
        val ks=KeyStore.getInstance("AndroidKeyStore").apply{load(null)}
        (ks.getKey(alias,null) as? SecretKey)?.let{return it}
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES,"AndroidKeyStore").apply{
            init(KeyGenParameterSpec.Builder(alias,KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        }.generateKey()
    }
    override fun read():JSONObject? {
        // Old AtomicFile implementations can leave only the backup after
        // process death. readFully() handles recovery; never skip its backup.
        if(!path.exists()&&!File(path.path+".bak").exists())return null
        val raw=file.readFully()
        require(raw.size in 29..(8*1024*1024))
        val cipher=Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE,key(),GCMParameterSpec(128,raw,0,12))
        return JSONObject(String(cipher.doFinal(raw,12,raw.size-12),Charsets.UTF_8))
    }
    override fun write(data:JSONObject) {
        val cipher=Cipher.getInstance("AES/GCM/NoPadding");cipher.init(Cipher.ENCRYPT_MODE,key())
        check(cipher.iv.size==12)
        val bytes=cipher.iv+cipher.doFinal(data.toString().toByteArray(Charsets.UTF_8))
        require(bytes.size<=8*1024*1024){"Account cache is full; sync existing progress first."}
        val out=file.startWrite()
        try{out.write(bytes);file.finishWrite(out)}catch(e:Exception){file.failWrite(out);throw e}
    }
}
internal class AccountHttpProblem(val status:Int,msg:String):IOException(msg)
internal fun interface AccountTransport {
    fun post(route:String,body:JSONObject,access:String?):JSONObject
}
/** Not configurable: production account calls never accept URLs or a redirect. */
internal object OfficialAccountTransport:AccountTransport {
    override fun post(route:String,body:JSONObject,access:String?):JSONObject {
        require(route.matches(Regex("[a-z-]+")))
        val c=URL(AccountClient.SERVER+"/v1/accounts/"+route).openConnection() as HttpsURLConnection
        try{
            c.requestMethod="POST";c.connectTimeout=10000;c.readTimeout=16000;c.doOutput=true;c.instanceFollowRedirects=false
            c.setRequestProperty("Content-Type","application/json")
            access?.let{c.setRequestProperty("Authorization","Bearer "+it)}
            c.outputStream.use{it.write(body.toString().toByteArray(Charsets.UTF_8))}
            val status=c.responseCode
            val stream=if(status in 200..299)c.inputStream else c.errorStream
            val text=stream?.use{input->
                val bytes=ByteArrayOutputStream();val buf=ByteArray(8192)
                while(true){val n=input.read(buf);if(n<0)break;require(bytes.size()+n<=8*1024*1024);bytes.write(buf,0,n)}
                bytes.toString("UTF-8")
            }.orEmpty()
            if(status !in 200..299)throw AccountHttpProblem(status,runCatching{JSONObject(text).getString("error")}.getOrDefault("Account server returned HTTP $status."))
            return JSONObject(text)
        }finally{c.disconnect()}
    }
}
