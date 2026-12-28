package ru.gadzhilaev.takt.nativeandroid

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import ru.gadzhilaev.takt.nativeandroid.feature.pullrefresh.shouldShowPullIndicator

class PullRefreshTest {
    @Test fun indicatorIsReservedForAnActiveUserPull() {
        assertFalse(shouldShowPullIndicator(false, true)) // background refresh
        assertFalse(shouldShowPullIndicator(true, false)) // gesture did not start a request
        assertTrue(shouldShowPullIndicator(true, true))
    }
}
