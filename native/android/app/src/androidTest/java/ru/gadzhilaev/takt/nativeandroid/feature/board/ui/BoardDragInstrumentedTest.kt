package ru.gadzhilaev.takt.nativeandroid.feature.board.ui

import androidx.activity.ComponentActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class BoardDragInstrumentedTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    @Test fun longPressCanDropIntoAnEmptyColumn() {
        val dropped = mutableStateOf("")
        compose.setContent {
            MaterialTheme {
                val drag = remember { BoardDragState() }
                Box(Modifier.fillMaxSize().onGloballyPositioned(drag::registerViewport)) {
                    Row(Modifier.align(Alignment.TopCenter)) {
                        Box(Modifier.size(width = 140.dp, height = 300.dp).background(Color.LightGray)
                            .onGloballyPositioned { drag.registerColumn("todo", 1, it) }) {
                            Box(Modifier.size(width = 100.dp, height = 60.dp).background(Color.White)
                                .testTag("source").longPressBoardDrag("a", true, drag) {
                                    dropped.value = "${it.statusId}:${it.insertion}"
                                }) { Text("Карточка") }
                        }
                        Box(Modifier.size(width = 140.dp, height = 300.dp).background(Color.Gray)
                            .onGloballyPositioned { drag.registerColumn("empty", 0, it) })
                    }
                    if (dropped.value.isNotEmpty()) Text(dropped.value, Modifier.testTag("drop-result"))
                }
            }
        }
        val density = compose.activity.resources.displayMetrics.density
        compose.onNodeWithTag("source").performTouchInput {
            down(center)
            advanceEventTime(600)
            moveTo(center + androidx.compose.ui.geometry.Offset(160f * density, 90f * density), delayMillis = 80)
            up()
        }
        compose.waitUntil(2_000) { dropped.value == "empty:0" }
        compose.onNodeWithTag("drop-result").assertIsDisplayed()
        assertEquals("empty:0", dropped.value)
    }
}
