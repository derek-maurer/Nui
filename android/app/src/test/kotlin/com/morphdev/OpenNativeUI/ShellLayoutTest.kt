package com.morphdev.OpenNativeUI

import androidx.compose.ui.unit.dp
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ShellLayoutTest {
    @Test
    fun wideShellStartsAtTheBreakpoint() {
        assertFalse(useWideShell(839.dp))
        assertTrue(useWideShell(840.dp))
        assertTrue(useWideShell(1_200.dp))
    }
}
