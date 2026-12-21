package dev.magictiles.android.library

import org.junit.Assert.*
import org.junit.Test

class LibraryPinActionTest{
    @Test fun existingPinActionChangesToCancelOnlyDuringActualWork(){
        assertEquals(LibraryPinAction.Keep,libraryPinAction(false,false))
        assertEquals(LibraryPinAction.Remove,libraryPinAction(true,false))
        assertEquals(LibraryPinAction.Cancel,libraryPinAction(false,true))
        assertEquals(LibraryPinAction.Cancel,libraryPinAction(true,true))
    }
}
