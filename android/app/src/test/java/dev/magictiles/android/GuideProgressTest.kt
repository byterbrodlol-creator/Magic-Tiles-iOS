package dev.magictiles.android
import org.junit.Assert.*
import org.junit.Test
class GuideProgressTest{
    @Test fun all36TipIdsAppearExactlyOnce(){val all=GuideProgress.topics.values.flatten();assertEquals(36,all.size);assertEquals(36,all.toSet().size)}
    @Test fun markIsIdempotentAndSorted(){assertEquals("audio|friends|import",GuideProgress.mark("friends","import|audio|friends"));assertEquals("audio",GuideProgress.mark("audio",""))}
    @Test fun replayRemovesOnlyThisModuleAndPreservesUnknownFutureIds(){
        val seen=GuideProgress.remove(GuideProgress.topics.getValue("profile"),"profile|friends|audio|future|security")
        assertEquals("audio|future",seen);assertEquals(0,GuideProgress.count(GuideProgress.topics.getValue("profile"),seen))
        assertEquals(1,GuideProgress.count(GuideProgress.topics.getValue("advanced"),seen))
    }
}
