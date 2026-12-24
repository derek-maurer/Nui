package com.morphdev.nui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.dp
import com.morphdev.nui.ui.NuiCenteredContent
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

class TabletLayoutTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun wideContentIsCappedAtReadableWidth() {
        compose.setContent {
            Box(modifier = Modifier.requiredWidth(1200.dp).fillMaxSize()) {
                NuiCenteredContent {
                    Box(modifier = Modifier.fillMaxSize().testTag("wide.content"))
                }
            }
        }
        val bounds = compose.onNodeWithTag("wide.content").getUnclippedBoundsInRoot()
        assertEquals(760f, (bounds.right - bounds.left).value, 1f)
    }

    @Test
    fun narrowContentFillsTheWindow() {
        compose.setContent {
            Box(modifier = Modifier.requiredWidth(390.dp).fillMaxSize()) {
                NuiCenteredContent {
                    Box(modifier = Modifier.fillMaxSize().testTag("narrow.content"))
                }
            }
        }
        val bounds = compose.onNodeWithTag("narrow.content").getUnclippedBoundsInRoot()
        assertEquals(390f, (bounds.right - bounds.left).value, 1f)
    }
}
