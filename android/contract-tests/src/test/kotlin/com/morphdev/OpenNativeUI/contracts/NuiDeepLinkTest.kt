package com.morphdev.OpenNativeUI.contracts

import com.morphdev.OpenNativeUI.core.os.NuiDeepLink
import com.morphdev.OpenNativeUI.core.os.NuiRoute
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class NuiDeepLinkTest {
    @Test
    fun chatAndNewChatRoutes() {
        assertEquals(NuiRoute.Chat("abc-123"), NuiDeepLink.parse("opennativeui://chat/abc-123"))
        assertEquals(
            NuiRoute.NewChat("Hello there"),
            NuiDeepLink.parse("opennativeui://new-chat?prompt=Hello%20there"),
        )
        assertNull(NuiDeepLink.parse("opennativeui://chat/"))
        assertNull(NuiDeepLink.parse("opennativeui://chat/a/b"))
        assertNull(NuiDeepLink.parse("opennativeui://chat/a?x=1"))
        assertNull(NuiDeepLink.parse("https://chat/a"))
        assertNull(NuiDeepLink.parse("opennativeui://unknown"))
        assertNull(NuiDeepLink.parse("opennativeui://chat/a#fragment"))
    }

    @Test
    fun shareAndAuthRoutes() {
        assertEquals(NuiRoute.Share("s1"), NuiDeepLink.parse("opennativeui://share?session=s1"))
        assertEquals(NuiRoute.Share(null), NuiDeepLink.parse("opennativeui://share"))
        assertEquals(NuiRoute.Voice, NuiDeepLink.parse("opennativeui://voice"))
        assertEquals(NuiRoute.McpAuth, NuiDeepLink.parse("opennativeui://mcp-auth?code=x"))
        assertEquals(NuiRoute.HermesAuth, NuiDeepLink.parse("opennativeui://hermes-auth"))
    }

    @Test
    fun buildersRoundTrip() {
        assertEquals(
            NuiRoute.Chat("abc"),
            NuiDeepLink.parse(NuiDeepLink.chatUrl("abc")),
        )
        assertEquals(
            NuiRoute.NewChat("Hello"),
            NuiDeepLink.parse(NuiDeepLink.newChatUrl("Hello")),
        )
    }
}
