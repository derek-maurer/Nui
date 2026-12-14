package com.morphdev.OpenNativeUI.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay

data class NuiToastMessage(val id: Long, val text: String)

/** App-wide toast queue; call `LocalNuiToast.current.show(...)` from anywhere. */
class NuiToastState {
    var current by mutableStateOf<NuiToastMessage?>(null)
        private set

    private var nextId = 0L

    fun show(text: String) {
        nextId += 1
        current = NuiToastMessage(nextId, text)
    }

    fun dismiss() {
        current = null
    }
}

val LocalNuiToast = staticCompositionLocalOf<NuiToastState> { NuiToastState() }

@Composable
fun NuiToastHost(state: NuiToastState) {
    val current = state.current
    var lastText by remember { mutableStateOf("") }
    LaunchedEffect(current) {
        if (current == null) return@LaunchedEffect
        lastText = current.text
        delay(1600)
        state.dismiss()
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding(),
        contentAlignment = Alignment.TopCenter,
    ) {
        AnimatedVisibility(
            visible = current != null,
            enter = fadeIn() + slideInVertically(initialOffsetY = { -it / 2 }),
            exit = fadeOut() + slideOutVertically(targetOffsetY = { -it / 2 }),
        ) {
            Text(
                text = lastText,
                color = Color.White,
                fontSize = 14.sp,
                fontWeight = FontWeight.Medium,
                modifier = Modifier
                    .padding(start = 24.dp, end = 24.dp, top = 64.dp)
                    .shadow(6.dp, RoundedCornerShape(20.dp), clip = false)
                    .background(
                        color = Color(0xD11F1E1C),
                        shape = RoundedCornerShape(20.dp),
                    )
                    .padding(horizontal = 16.dp, vertical = 10.dp),
            )
        }
    }
}
