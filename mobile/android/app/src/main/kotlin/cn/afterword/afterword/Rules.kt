package cn.afterword.afterword

import java.time.LocalDate

fun LocalDate.monday(): LocalDate = minusDays(dayOfWeek.value - 1L)

fun interval(old: Int, rating: Int): Int {
    require(rating in 0..3)
    return listOf(0, 1, if (old == 0) 3 else old * 2, if (old == 0) 7 else old * 3)[rating]
        .coerceIn(0, 3650)
}

fun validLog(minutes: Int, start: Int?, end: Int?, distance: Double?) =
    minutes >= 0 &&
        (start ?: 0) >= 0 &&
        (end == null || end >= (start ?: 0)) &&
        (distance == null || distance.isFinite() && distance >= 0)

val kinds = linkedMapOf("reading" to "阅读", "exercise" to "运动", "english" to "英语", "general" to "其他")
