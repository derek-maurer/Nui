package com.morphdev.nui

import org.junit.Assert.assertTrue
import org.junit.Test
import org.w3c.dom.Element
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory

class ManifestConfigurationTest {
    @Test
    fun mainActivityHandlesWindowAndOrientationChangesInPlace() {
        val candidates = listOf(
            File("src/main/AndroidManifest.xml"),
            File("app/src/main/AndroidManifest.xml"),
        )
        val manifest = candidates.firstOrNull { it.isFile }
            ?: error("AndroidManifest.xml not found from ${File(".").absolutePath}")
        val document = DocumentBuilderFactory.newInstance()
            .newDocumentBuilder()
            .parse(manifest)
        val activities = document.getElementsByTagName("activity")
        val main = (0 until activities.length)
            .map { activities.item(it) as Element }
            .firstOrNull { it.getAttribute("android:name") == ".MainActivity" }
            ?: error("MainActivity is missing from the manifest")
        val handled = main.getAttribute("android:configChanges").split('|').toSet()
        listOf(
            "orientation",
            "screenSize",
            "screenLayout",
            "smallestScreenSize",
        ).forEach { change ->
            assertTrue(
                "MainActivity must handle $change without recreating",
                change in handled,
            )
        }
    }
}
