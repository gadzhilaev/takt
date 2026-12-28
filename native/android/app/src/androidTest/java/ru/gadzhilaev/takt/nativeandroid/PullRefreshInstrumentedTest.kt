package ru.gadzhilaev.takt.nativeandroid

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeDown
import androidx.compose.ui.platform.testTag
import org.junit.Rule
import org.junit.Test
import ru.gadzhilaev.takt.nativeandroid.feature.pullrefresh.PullRefreshContainer

class PullRefreshInstrumentedTest {
    @get:Rule val compose = createComposeRule()

    @Test fun pullingRefreshesAndShowsUpdatedContent() {
        var loading by mutableStateOf(false)
        var projects by mutableStateOf("Проект до обновления")
        compose.setContent {
            MaterialTheme {
                PullRefreshContainer(enabled = !loading, isLoading = { loading }, onRefresh = {
                    loading = true
                    projects = "Новый проект получен"
                }, modifier = Modifier.fillMaxSize()) {
                    Column(Modifier.fillMaxSize().testTag("pull-scroll-content").verticalScroll(rememberScrollState())) {
                        Text(projects)
                        repeat(20) { Text("Прокручиваемый контент $it", Modifier.height(48.dp)) }
                    }
                }
            }
        }
        compose.onNodeWithTag("pull-scroll-content").performTouchInput { swipeDown() }
        compose.waitUntil(3_000) { compose.onAllNodes(androidx.compose.ui.test.hasText("Новый проект получен")).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Новый проект получен").assertExists()
        compose.runOnIdle { loading = false }
    }
}
