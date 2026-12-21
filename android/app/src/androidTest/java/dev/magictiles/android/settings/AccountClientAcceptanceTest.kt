package dev.magictiles.android.settings

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import java.util.concurrent.Executors
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.IOException
import java.util.ArrayDeque

/** Actual account client with a deterministic clock and fixture-only transport/storage. No HTTP, real tokens or users. */
class AccountClientAcceptanceTest {
    private val a="00000000-0000-4000-8000-000000000001"
    private val b="00000000-0000-4000-8000-000000000002"
    private val sid="00000000-0000-4000-8000-000000000099"
    private val authA="a".repeat(64)
    private val refreshA="b".repeat(64)
    private val authB="c".repeat(64)
    private val refreshB="d".repeat(64)
    private val pass="invented-password-for-fixture-only"
    private val code="0101-0202-0303-0404-0505-0606"
    private var now=100_000L

    private class Vault:AccountVault {
        var raw:String?=null
        var failNext=false
        override fun read():JSONObject?=raw?.let(::JSONObject)
        override fun write(data:JSONObject){
            if(failNext){failNext=false;throw IOException("Fixture disk unavailable")}
            raw=data.toString()
        }
    }
    private data class Call(val route:String,val body:JSONObject,val access:String?)
    private class Transport:AccountTransport {
        val calls=mutableListOf<Call>()
        private val actions=ArrayDeque<Pair<String,(Call)->JSONObject>>()
        fun expect(route:String,respond:(Call)->JSONObject){actions.addLast(route to respond)}
        fun reply(route:String,result:JSONObject){expect(route){result}}
        override fun post(route:String,body:JSONObject,access:String?):JSONObject {
            val call=Call(route,JSONObject(body.toString()),access)
            calls+=call
            val next=actions.pollFirst()?:throw AssertionError("Unexpected request to fixture: $route")
            assertEquals(next.first,route)
            return JSONObject(next.second(call).toString())
        }
        fun done(){assertTrue(actions.isEmpty())}
    }
    private fun open(v:Vault,t:Transport)=AccountClient.fixture(v,t,Dispatchers.Unconfined){now}
    private fun profile(owner:String)=obj("id" to owner,"username" to if(owner==a)"synthetic_a" else "synthetic_b","revision" to 1)
    private fun grant(owner:String=a,access:String=authA,refresh:String=refreshA,sid:String=this.sid)=
        obj("profile" to profile(owner),"session" to obj("id" to sid,"access" to access,"refresh" to refresh,
            "accessExpiresMs" to now+120_000,"refreshExpiresMs" to now+600_000))
    private fun record(index:Int)=obj(
        "id" to "00000000-0000-4000-8000-%012d".format(java.util.Locale.ROOT,index+1000),
        "fingerprint" to "e".repeat(64),"playedMs" to 80_000L+index,
    )
    private fun ack(owner:String,rows:JSONArray=JSONArray()):JSONObject {
        val accepted=JSONArray()
        for(i in 0 until rows.length())accepted.put(rows.getJSONObject(i).getString("id"))
        return obj("profile" to profile(owner),"stats" to obj("xp" to 1),"accepted" to accepted,"rejected" to JSONArray())
    }
    private fun JSONObject.fields()=keys().asSequence().toSet()
    private suspend fun signIn(c:AccountClient,t:Transport,owner:String=a){
        t.reply("login",if(owner==a)grant() else grant(b,authB,refreshB))
        c.signIn("login","synthetic",pass,"","")
    }
    private suspend inline fun <reified E:Throwable> fails(noinline block:suspend ()->Unit){
        val issue=try{block();null}catch(e:Throwable){e}
        if(issue !is E)throw AssertionError("Expected ${E::class.java.simpleName}, got ${issue?.javaClass?.simpleName?: "success"}",issue)
    }

    @Test fun loginReopensOfflineAndOriginGateNeverForwardsAccountTokens() { runBlocking {
        val v=Vault();val t=Transport();val c=open(v,t)
        t.expect("login"){call->
            assertEquals(setOf("username","password"),call.body.fields())
            assertEquals(pass,call.body.getString("password"));assertNull(call.access)
            grant()
        }
        assertTrue(c.signIn("login","synthetic_a",pass,"unused",code).isEmpty())
        assertFalse(v.raw!!.contains(pass));assertFalse(v.raw!!.contains(code))
        val restored=open(v,t)
        restored.restoreLocal()
        assertEquals(a,restored.profile.value?.getString("id"))
        assertNull(restored.stats.value)
        assertEquals(authA,restored.tokenFor(AccountClient.SERVER))
        assertEquals(authA,restored.tokenFor(AccountClient.SERVER+":443/"))
        for(url in listOf(
            AccountClient.SERVER.replace("https:","http:"),AccountClient.SERVER+"/path",
            AccountClient.SERVER+"?join=1",AccountClient.SERVER+"#fragment",AccountClient.SERVER+":444",
            "https://external.example.invalid","https://guest@"+AccountClient.SERVER.removePrefix("https://"),
            AccountClient.SERVER+".example.invalid",
        )) fails<IllegalArgumentException>{restored.tokenFor(url)}
        assertEquals(listOf("login"),t.calls.map{it.route})
        // Public profile objects cannot alter the internally stored owner.
        restored.profile.value!!.put("id",b)
        assertFalse(restored.stageClaims(b,listOf(record(1))))
        assertTrue(restored.stageClaims(a,listOf(record(1))))
        t.done()
    } }

    @Test fun expiredOrUnauthorizedAccessRefreshesOnceAndInvitationCarriesOnlyOpaqueTargetAndCode() { runBlocking {
        val v=Vault();val t=Transport();val c=open(v,t)
        signIn(c,t)
        t.expect("social-invite"){call->
            assertEquals(authA,call.access)
            assertEquals(setOf("code","target"),call.body.fields())
            assertEquals("001234",call.body.getString("code"))
            assertEquals(b,call.body.getString("target"))
            throw AccountHttpProblem(401,"Synthetic expired access")
        }
        t.expect("refresh"){call->
            assertNull(call.access)
            assertEquals(refreshA,call.body.getString("refresh"))
            grant(a,authB,refreshB)
        }
        t.expect("social-invite"){call->
            assertEquals(authB,call.access)
            assertEquals("001234",call.body.getString("code"))
            obj("ok" to true)
        }
        assertTrue(c.social("invite",obj("target" to b,"code" to "001234","refresh" to "ignored")).getBoolean("ok"))
        fails<IllegalArgumentException>{c.social("invite",obj("target" to b,"code" to 123456))}
        fails<IllegalArgumentException>{c.social("invite",obj("target" to b,"code" to "1234"))}
        fails<IllegalArgumentException>{c.social("dismiss-invite",obj("id" to "not-a-notice"))}
        t.expect("social-dismiss-invite"){call->
            assertEquals(authB,call.access);assertEquals(setOf("id"),call.body.fields())
            assertEquals("00abcdef".repeat(4),call.body.getString("id"));obj("ok" to true)
        }
        c.social("dismiss-invite",obj("id" to "00abcdef".repeat(4),"state" to "ignored"))
        val restarted=open(v,t)
        assertEquals(authB,restarted.tokenFor(AccountClient.SERVER))
        now+=95_000
        t.expect("refresh"){call->assertEquals(refreshB,call.body.getString("refresh"));grant(a,authA,refreshA)}
        assertEquals(authA,restarted.tokenFor(AccountClient.SERVER))
        t.done()
    } }

    @Test fun logoutIsImmediateOfflineAndQueuedRecordsNeverSwitchOwner() { runBlocking {
        val v=Vault();val t=Transport();val c=open(v,t)
        signIn(c,t)
        val local=record(1)
        assertTrue(c.stageClaims(a,listOf(local)))
        t.expect("logout"){call->
            assertNull(call.access);assertEquals(refreshA,call.body.getString("refresh"))
            throw IOException("Fixture offline")
        }
        c.signOut()
        assertNull(c.profile.value);assertNull(c.stats.value)
        val reopened=open(v,t)
        reopened.restoreLocal()
        assertNull(reopened.profile.value)
        fails<IOException>{reopened.tokenFor(AccountClient.SERVER)}
        assertEquals(listOf("login","logout"),t.calls.map{it.route})
        signIn(reopened,t,b)
        assertFalse(reopened.stageClaims(b,listOf(local)))
        assertFalse(reopened.stageClaims(a,listOf(record(2))))
        t.expect("logout"){call->assertEquals(refreshA,call.body.getString("refresh"));obj("ok" to true)}
        reopened.initialize()
        t.expect("sync"){call->
            assertEquals(authB,call.access);assertEquals(0,call.body.getJSONArray("records").length());ack(b)
        }
        reopened.sync()
        assertEquals(b,reopened.stats.value?.getJSONObject("profile")?.getString("id"))
        t.expect("logout"){call->assertEquals(refreshB,call.body.getString("refresh"));obj("ok" to true)}
        reopened.signOut()
        signIn(reopened,t,a)
        assertNull(reopened.stats.value)
        t.expect("sync"){call->
            val rows=call.body.getJSONArray("records")
            assertEquals(authA,call.access);assertEquals(1,rows.length());assertEquals(local.getString("id"),rows.getJSONObject(0).getString("id"));ack(a,rows)
        }
        reopened.sync()
        t.done()
    } }

    @Test fun unexpectedOwnerOrSessionInReplyNeverReplacesCredentialsOrAcknowledgesRecords() { runBlocking {
        val v=Vault();val t=Transport();val c=open(v,t)
        signIn(c,t)
        assertTrue(c.stageClaims(a,listOf(record(2))))
        t.expect("sync"){ack(b,it.body.getJSONArray("records"))}
        fails<IOException>{c.sync()}
        assertEquals(a,c.profile.value!!.getString("id"))
        assertNull(c.stats.value)
        t.expect("sync"){call->
            val rows=call.body.getJSONArray("records")
            assertEquals(record(2).getString("id"),rows.getJSONObject(0).getString("id"))
            ack(a,rows)
        }
        c.sync()
        now+=100_000
        t.reply("refresh",grant(b,authB,refreshB))
        fails<IOException>{c.tokenFor(AccountClient.SERVER)}
        assertEquals(a,c.profile.value!!.getString("id"))
        t.reply("refresh",grant(a,authB,refreshB,sid=b))
        fails<IOException>{c.tokenFor(AccountClient.SERVER)}
        assertEquals(a,c.profile.value!!.getString("id"))
        t.expect("refresh"){throw AccountHttpProblem(401,"Fixture refresh revoked")}
        fails<AccountHttpProblem>{c.tokenFor(AccountClient.SERVER)}
        assertNull(c.profile.value);assertNull(c.stats.value)
        t.done()
    } }

    @Test fun recoveryAndBackupCodesAreNotRetainedOrSentInUnrelatedRequests() { runBlocking {
        val v=Vault();val t=Transport();val c=open(v,t)
        t.expect("recover"){call->
            assertEquals(setOf("username","newPassword","code"),call.body.fields())
            assertEquals(code,call.body.getString("code"));assertNull(call.access);grant()
        }
        assertTrue(c.signIn("recover","synthetic_a",pass,"not-needed",code).isEmpty())
        val generated=JSONArray().put(code)
        t.expect("codes"){call->
            assertEquals(setOf("password"),call.body.fields());assertEquals(authA,call.access)
            obj("recoveryCodes" to generated)
        }
        assertEquals(listOf(code),c.secure("codes",pass,"ignored"))
        assertFalse(v.raw!!.contains(pass));assertFalse(v.raw!!.contains(code))
        val reopened=open(v,t);reopened.restoreLocal()
        assertEquals(a,reopened.profile.value!!.getString("id"))
        assertEquals(authA,reopened.tokenFor(AccountClient.SERVER))
        t.done()
    } }

    @Test fun revocationSurvivesPersistenceErrorAndAnUnsentAttemptCannotBeAcked() { runBlocking {
        val v=Vault();val t=Transport();val c=open(v,t)
        signIn(c,t)
        t.expect("logout"){throw IOException("Fixture offline")}
        c.signOut()
        t.expect("logout"){v.failNext=true;obj("ok" to true)}
        fails<IOException>{c.initialize()}
        // The atomic mutation failed, so process memory must still retry.
        t.expect("logout"){call->assertEquals(refreshA,call.body.getString("refresh"));obj("ok" to true)}
        c.initialize()
        signIn(c,t)
        val pending=record(99)
        assertTrue(c.stageClaims(a,listOf(pending)))
        val explicit=JSONArray()
        repeat(30){explicit.put(record(it))}
        t.expect("sync"){call->
            assertEquals(30,call.body.getJSONArray("records").length())
            val result=ack(a,call.body.getJSONArray("records"))
            result.getJSONArray("accepted").put(pending.getString("id"))
            result
        }
        t.expect("sync"){call->
            val rows=call.body.getJSONArray("records")
            assertEquals(1,rows.length())
            assertEquals(pending.getString("id"),rows.getJSONObject(0).getString("id"))
            ack(a,rows)
        }
        c.sync(explicit)
        t.expect("sync"){call->assertEquals(0,call.body.getJSONArray("records").length());ack(a)}
        c.sync()
        t.done()
    } }
    @Test fun queuedCallersShareARefreshWithoutReusingAnExpiredOrRevokedToken() { runBlocking {
        val v=Vault();val t=Transport()
        Executors.newSingleThreadExecutor().asCoroutineDispatcher().use{worker->
            val client=AccountClient.fixture(v,t,worker){now}
            signIn(client,t)
            now+=100_000
            t.expect("refresh"){call->
                assertEquals(refreshA,call.body.getString("refresh"))
                // Hold the serial worker briefly while multiple callers are queued.
                Thread.sleep(35)
                grant(a,authB,refreshB)
            }
            val callers=List(8){async(Dispatchers.Default){client.tokenFor(AccountClient.SERVER)}}
            assertEquals(List(8){authB},callers.awaitAll())
            assertEquals(1,t.calls.count{it.route=="refresh"})
            t.done()
        }
    } }
}
