package ru.gadzhilaev.takt.nativeandroid.feature.board.data

import org.junit.Assert.*
import org.junit.Test
import ru.gadzhilaev.takt.nativeandroid.NativeColumn

class ColumnSettingsTest {
    private val columns = listOf(NativeColumn("a", "A", "#607FA4", false, 1.0), NativeColumn("b", "B", "#347FA4", true, 2.0))
    @Test fun validatesTrimmedNamesAndColors() {
        assertTrue(ColumnSettings("  Проверка ", "#ABCDEF", true).valid)
        assertFalse(ColumnSettings(" ", "#ABCDEF", false).valid)
        assertFalse(ColumnSettings("Имя", "red", false).valid)
        assertFalse(ColumnSettings("x".repeat(101), "#ABCDEF", false).valid)
    }
    @Test fun picksFirstUnusedColorAndChecksRemovalDestination() {
        assertEquals("#9062B8", ColumnSettings.unused(columns))
        assertTrue(ColumnSettings.canRemove("a", "b", 3, columns))
        assertFalse(ColumnSettings.canRemove("a", null, 3, columns))
        assertTrue(ColumnSettings.canRemove("a", null, 0, columns))
        assertFalse(ColumnSettings.canRemove("a", "b", 0, listOf(columns.first())))
    }
}
