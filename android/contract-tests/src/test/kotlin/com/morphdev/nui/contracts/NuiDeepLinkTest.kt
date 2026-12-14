package com.morphdev.nui.contracts

import com.morphdev.nui.core.os.NuiDeepLink
import com.morphdev.nui.core.os.NuiRoute
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class NuiDeepLinkTest {
    @Test
    fun chatAndNewChatRoutes() {
        assertEquals(NuiRoute.Chat("abc-123"), NuiDeepLink.parse("nui://chat/abc-123"))
        assertEquals(
            NuiRoute.NewChat("Hello there"),
            NuiDeepLink.parse("nui://new-chat?prompt=Hello%20there"),
        )
        assertNull(NuiDeepLink.parse("nui://chat/"))
        assertNull(NuiDeepLink.parse("nui://chat/a/b"))
        assertNull(NuiDeepLink.parse("nui://chat/a?x=1"))
        assertNull(NuiDeepLink.parse("https://chat/a"))
        assertNull(NuiDeepLink.parse("nui://unknown"))
        assertNull(NuiDeepLink.parse("nui://chat/a#fragment"))
    }

    @Test
    fun shareAndAuthRoutes() {
        assertEquals(NuiRoute.Share("s1"), NuiDeepLink.parse("nui://share?session=s1"))
        assertEquals(NuiRoute.Share(null), NuiDeepLink.parse("nui://share"))
        assertEquals(NuiRoute.Voice, NuiDeepLink.parse("nui://voice"))
        assertEquals(NuiRoute.McpAuth, NuiDeepLink.parse("nui://mcp-auth?code=x"))
        assertEquals(NuiRoute.HermesAuth, NuiDeepLink.parse("nui://hermes-auth"))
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
