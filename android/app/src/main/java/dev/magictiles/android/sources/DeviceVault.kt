package dev.magictiles.android.sources

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Provider credentials in device-only authenticated storage, never in the manifest, backups or logs. */
internal class DeviceVault(context: Context) {
    private val dir = File(context.noBackupFilesDir, "source-credentials").apply { mkdirs() }
    private val alias = "magic-tiles-source-credentials-v1"
    private fun key(): SecretKey = synchronized(lock) {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(alias, null) as? SecretKey) ?: KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
            generateKey()
        }
    }
    private fun entry(id: String): AtomicFile {
        require(id.matches(Regex("[a-zA-Z0-9_-]{1,80}")))
        return AtomicFile(File(dir, id))
    }
    fun get(id: String): String? = synchronized(lock) {
        val store = entry(id)
        val data = try { store.openRead().use { it.readBytes() } } catch (_: java.io.FileNotFoundException) { return@synchronized null }
        require(data.size >= 28) { "Reconnect this account" }
        Cipher.getInstance("AES/GCM/NoPadding").run {
            init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, data.copyOfRange(0,12)))
            updateAAD(id.toByteArray()); String(doFinal(data,12,data.size-12), Charsets.UTF_8)
        }
    }
    fun put(id: String, value: String) = synchronized(lock) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key()); updateAAD(id.toByteArray()) }
        val store = entry(id); val stream = store.startWrite()
        try { stream.write(cipher.iv); stream.write(cipher.doFinal(value.toByteArray(Charsets.UTF_8))); store.finishWrite(stream) }
        catch (e: Throwable) { store.failWrite(stream); throw e }
    }
    fun remove(id: String) = synchronized(lock) { entry(id).delete() }
    companion object { private val lock = Any() }
}
