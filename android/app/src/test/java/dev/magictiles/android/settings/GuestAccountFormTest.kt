package dev.magictiles.android.settings

import org.junit.Assert.*
import org.junit.Test

class GuestAccountFormTest {
    @Test fun tabsUseCanonicalKeysAndDoNotTranslateAPI() {
        assertEquals(listOf("Sign In","Create Account","Recover"),GuestFlow.entries.map{it.titleKey})
        assertEquals(listOf("login","register","recover"),GuestFlow.entries.map{it.operation})
        assertEquals(listOf("Password","Password","New password"),GuestFlow.entries.map{it.passwordKey})
    }
    @Test fun changedAndReselectedTabsForgetSecretsOnly(){
        val d=GuestAccountForm().edit(username="fixture",nickname="demo",password="sample",recovery="code",transfer=true)
        for(v in GuestFlow.entries){
            val next=d.select(v)
            assertEquals(v,next.flow);assertEquals("fixture",next.username);assertEquals("demo",next.nickname)
            assertEquals("",next.password);assertEquals("",next.recovery);assertTrue(next.transfer)
        }
    }
    @Test fun noSubmissionWhenEmptyWhitespaceOrBusy(){
        for(d in listOf(GuestAccountForm(),GuestAccountForm(username="  ",password="sample"),GuestAccountForm(username="fixture"))){
            assertFalse(d.enabled(false));assertSame(d,d.submit(false){_,_,_,_,_,_->fail("disabled")})
        }
        val d=GuestAccountForm(username="fixture",password="sample")
        assertFalse(d.enabled(true));assertSame(d,d.submit(true){_,_,_,_,_,_->fail("busy")})
    }
    @Test fun submitDispatchesOnceAndWipesSecretsWithoutImplicitTransfers(){
        for(v in GuestFlow.entries)for(opt in listOf(false,true)){
            val d=GuestAccountForm(v,"fixture","demo","sample","code",opt)
            var seen=0
            val next=d.submit(false){f,u,p,n,c,transfer->
                seen++;assertEquals(v,f);assertEquals(listOf("fixture","sample","demo","code"),listOf(u,p,n,c))
                assertEquals(v==GuestFlow.Register&&opt,transfer)
            }
            assertEquals(1,seen);assertEquals("",next.password);assertEquals("",next.recovery)
            assertFalse(next.enabled(false));assertFalse(next.toString().contains("sample"))
        }
        assertFalse(GuestAccountForm().transfer)
    }
}
