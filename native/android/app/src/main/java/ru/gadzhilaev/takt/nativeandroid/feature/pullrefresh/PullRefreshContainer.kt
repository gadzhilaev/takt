package ru.gadzhilaev.takt.nativeandroid.feature.pullrefresh

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import androidx.compose.ui.geometry.Offset

/** Detects a downward pull at the top of scrollable content without consuming other scroll. */
@Composable
internal fun PullRefreshContainer(
    enabled: Boolean,
    isLoading: () -> Boolean,
    onRefresh: () -> Unit,
    modifier: Modifier = Modifier,
    onPullingChanged: (Boolean) -> Unit = {},
    content: @Composable BoxScope.() -> Unit
) {
    var pulling by remember { mutableStateOf(false) }
    var distance by remember { mutableFloatStateOf(0f) }
    val threshold = with(LocalDensity.current) { 72.dp.toPx() }
    val loading = isLoading()
    LaunchedEffect(pulling, loading) {
        if (pulling && !loading) {
            pulling = false
            distance = 0f
            onPullingChanged(false)
        }
    }
    val connection = remember(enabled, pulling, threshold) {
        object : NestedScrollConnection {
            override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
                if (!enabled || pulling || source != NestedScrollSource.UserInput || available.y <= 0f) {
                    if (available.y < 0f) distance = 0f
                    return Offset.Zero
                }
                distance += available.y
                if (distance >= threshold) {
                    pulling = true
                    onPullingChanged(true)
                    onRefresh()
                }
                return Offset.Zero
            }

            override suspend fun onPostFling(consumed: Velocity, available: Velocity): Velocity {
                if (!pulling) distance = 0f
                return Velocity.Zero
            }
        }
    }
    Box(modifier.nestedScroll(connection)) {
        content()
        if (shouldShowPullIndicator(pulling, loading)) CircularProgressIndicator(Modifier.align(Alignment.TopCenter).padding(10.dp))
    }
}

internal fun shouldShowPullIndicator(pulling: Boolean, loading: Boolean): Boolean = pulling && loading
