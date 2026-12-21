package dev.magictiles.android.settings

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.security.KeyStore
import java.util.UUID

/** An isolated AndroidKeyStore alias, random test folder, generated strings and no network. */
@RunWith(AndroidJUnit4::class)
class AndroidAccountVaultTest {
    @Test fun encryptedAccountSurvivesClientRestartAndRestoresAtomicBackupOnly() { runBlocking {
        val ctx=InstrumentationRegistry.getInstrumentation().targetContext
        val id=UUID.randomUUID().toString()
        val session=UUID.randomUUID().toString()
        val alias="weekly.account.acceptance.$id"
        val folder=File(ctx.noBackupFilesDir,"account-fixture-$id").apply{mkdirs()}
        val file=File(folder,"isolated-account")
        val fakeAccess="c".repeat(64)
        val fakeRefresh="a".repeat(64)
        val clock=125_000L
        try{
            val fixture=AccountTransport{route,body,access->
                assertEquals("login",route);assertNull(access)
                assertEquals("invented_fixture",body.getString("username"))
                obj("profile" to obj("id" to id,"username" to "invented_fixture"),"session" to obj(
                    "id" to session,"access" to fakeAccess,"refresh" to fakeRefresh,
                    "accessExpiresMs" to clock+120_000,"refreshExpiresMs" to clock+900_000,
                ))
            }
            val client=AccountClient.fixture(AndroidAccountVault(file,alias),fixture,Dispatchers.Unconfined){clock}
            client.signIn("login","invented_fixture","fixture-password-only","","")
            val ciphertext=file.readBytes()
            assertTrue(ciphertext.size>29)
            val disk=String(ciphertext,Charsets.ISO_8859_1)
            assertFalse(disk.contains(fakeAccess));assertFalse(disk.contains(fakeRefresh))
            assertFalse(disk.contains("invented_fixture"))
            // Legacy AtomicFile compatibility: a process may die between
            // renaming the original .bak and creating the replacement base.
            assertTrue(file.renameTo(File(file.path+".bak")))
            val offline=AccountTransport{_,_,_->throw AssertionError("Reopening the vault must not contact a server")}
            val resumed=AccountClient.fixture(AndroidAccountVault(file,alias),offline,Dispatchers.Unconfined){clock}
            resumed.restoreLocal()
            assertEquals(id,resumed.profile.value?.getString("id"))
            assertEquals(fakeAccess,resumed.tokenFor(AccountClient.SERVER))
            assertTrue(file.isFile)
            assertFalse(File(file.path+".bak").exists())
            val stored=KeyStore.getInstance("AndroidKeyStore").apply{load(null)}.getKey(alias,null)
            assertNotNull(stored)
            assertNull(stored.encoded)
        }finally{
            KeyStore.getInstance("AndroidKeyStore").apply{load(null);deleteEntry(alias)}
            folder.deleteRecursively()
        }
    } }
}
