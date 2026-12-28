package ru.gadzhilaev.takt.nativeandroid.feature.projects.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ProjectActionsTest {
    @Test fun validatesTrimmedNamesByUnicodeCodePointCount() {
        assertNull(normalizedProjectName("   "))
        assertEquals("Проект", normalizedProjectName("  Проект  "))
        assertEquals("🙂".repeat(200), normalizedProjectName("🙂".repeat(200)))
        assertNull(normalizedProjectName("🙂".repeat(201)))
    }

    @Test fun derivesInitialsFromFirstAndLastUnicodeCharacters() {
        assertEquals("АС", memberInitials("Анна Смирнова"))
        assertEquals("Ж", memberInitials("жук"))
        assertEquals("🙂И", memberInitials("🙂 Иван"))
        assertEquals("?", memberInitials("  "))
    }
}
