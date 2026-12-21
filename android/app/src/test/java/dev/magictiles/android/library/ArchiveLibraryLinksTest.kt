package dev.magictiles.android.library

import org.junit.Assert.*
import org.junit.Test

class ArchiveLibraryLinksTest{
    @Test fun licensedOfficialRecordingsExposeBoundSourceAndLicense(){
        assertEquals(ArchiveLibraryLinks("https://archive.org/details/original-recording","https://creativecommons.org/licenses/by/4.0/"),
            archiveLibraryLinks("http://www.archive.org/details/original-recording/","https://creativecommons.org/licenses/by/4.0/deed.en"))
    }
    @Test fun restoredUntrustedOrMisboundLinksNeverBecomeLibraryActions(){
        val cc="https://creativecommons.org/licenses/by/4.0/"
        val source="https://archive.org/details/original-recording"
        assertNull(archiveLibraryLinks(null,cc))
        assertNull(archiveLibraryLinks(source,null))
        assertNull(archiveLibraryLinks("https://archive.org.evil.invalid/details/original-recording",cc))
        assertNull(archiveLibraryLinks("https://archive.org:444/details/original-recording",cc))
        assertNull(archiveLibraryLinks("https://me@archive.org/details/original-recording",cc))
        assertNull(archiveLibraryLinks("https://archive.org/details/another/path",cc))
        assertNull(archiveLibraryLinks("https://archive.org/details/../download",cc))
        assertNull(archiveLibraryLinks("https://archive.org/details/original-recording?x=y",cc))
        assertNull(archiveLibraryLinks(source,"https://unknown.invalid/license"))
        assertNull(archiveLibraryLinks(source,"https://creativecommons.org.evil.invalid/licenses/by/4.0/"))
    }
}
