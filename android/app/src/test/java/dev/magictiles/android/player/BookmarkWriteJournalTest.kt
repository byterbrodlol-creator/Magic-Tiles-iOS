package dev.magictiles.android.player

import org.junit.Assert.*
import org.junit.Test
import java.util.ArrayDeque

class BookmarkWriteJournalTest {
    @Test fun queuedTeardownCannotEraseAReplacementServiceSnapshot(){
        val jobs=ArrayDeque<Runnable>();val journal=BookmarkWriteJournal<String>{jobs.addLast(it)}
        val written=mutableListOf<String>()
        val first=journal.open()
        assertTrue(journal.publish(first,{"old fixture"}){written+=it})
        // Deliberately leave the old cleared queue waiting to hit disk.
        assertTrue(journal.publish(first,{""}){written+=it})
        journal.close(first)
        val second=journal.open()
        assertTrue(journal.publish(second,{"paused fixture at 1450"}){written+=it})
        assertEquals("paused fixture at 1450",journal.latest)
        assertTrue(written.isEmpty())
        assertFalse(journal.publish(first,{""}){written+=it})
        journal.close(first)
        assertEquals(second,journal.owner)
        while(jobs.isNotEmpty())jobs.removeFirst().run()
        assertEquals(listOf("old fixture","","paused fixture at 1450"),written)
    }

    @Test fun restartedServiceReadsLatestQueueBeforeOldDiskWriteCompletes(){
        data class Snapshot(val queue:List<String>,val position:Long)
        val jobs=ArrayDeque<Runnable>();val journal=BookmarkWriteJournal<Snapshot>{jobs.addLast(it)}
        val disk=mutableListOf<Snapshot>()
        val old=journal.open()
        assertTrue(journal.publish(old,{Snapshot(listOf("fixture"),1450)}){disk+=it})
        journal.close(old)
        val successor=journal.open()
        assertEquals(Snapshot(listOf("fixture"),1450),journal.latest)
        assertTrue(disk.isEmpty())
        journal.publish(successor,{prior->requireNotNull(prior).copy(position=2100)}){disk+=it}
        while(jobs.isNotEmpty())jobs.removeFirst().run()
        assertEquals(Snapshot(listOf("fixture"),2100),disk.last())
    }
}
