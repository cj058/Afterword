package cn.afterword.afterword

import java.time.LocalDate
import org.junit.Assert.*
import org.junit.Test

class RulesTest {
    @Test
    fun weekCrossesYear() {
        assertEquals("2025-12-29", LocalDate.parse("2026-01-04").monday().toString())
    }

    @Test
    fun reviewSchedule() {
        assertEquals(listOf(0, 1, 3, 7), (0..3).map { interval(0, it) })
        assertEquals(3650, interval(2000, 3))
    }

    @Test
    fun readingAndExerciseBounds() {
        assertTrue(validLog(10, 30, 38, null))
        assertFalse(validLog(10, 38, 30, null))
        assertFalse(validLog(-1, null, null, null))
        assertFalse(validLog(8, null, null, Double.NaN))
    }
}
