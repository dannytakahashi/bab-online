package com.babonline.android.util

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale

/**
 * Messages-style chat time dividers matching iOS `ChatTimestamps.swift`.
 * Shows a centered secondary divider above the first message and whenever more than [GAP_MS]
 * (15 minutes) has elapsed since the previous message, formatted with the device's 12h/24h preference.
 */
object ChatTimestamps {
    const val GAP_MS: Long = 15L * 60L * 1000L

    fun dividerIndices(timestampsMs: List<Long>, gapMs: Long = GAP_MS): Set<Int> {
        val out = mutableSetOf<Int>()
        for (i in timestampsMs.indices) {
            val ts = timestampsMs[i]
            if (ts <= 0L) continue
            if (i == 0 || timestampsMs[i - 1] <= 0L || (ts - timestampsMs[i - 1]) > gapMs) {
                out.add(i)
            }
        }
        return out
    }

    fun label(
        timestampMs: Long,
        nowMs: Long = System.currentTimeMillis(),
        is24Hour: Boolean = false,
        locale: Locale = Locale.getDefault(),
        zoneId: ZoneId = ZoneId.systemDefault(),
    ): String {
        val instant = Instant.ofEpochMilli(timestampMs)
        val zoned = instant.atZone(zoneId)
        val nowZoned = Instant.ofEpochMilli(nowMs).atZone(zoneId)
        val timePattern = if (is24Hour) "HH:mm" else "h:mm a"
        val timeText = DateTimeFormatter.ofPattern(timePattern, locale).format(zoned)

        val msgDay: LocalDate = zoned.toLocalDate()
        val today: LocalDate = nowZoned.toLocalDate()
        val daysBetween = ChronoUnit.DAYS.between(msgDay, today)

        return when {
            daysBetween <= 0L -> "Today $timeText"
            daysBetween == 1L -> "Yesterday $timeText"
            daysBetween in 2L..6L -> {
                val dow = DateTimeFormatter.ofPattern("EEE", locale).format(zoned)
                "$dow $timeText"
            }
            zoned.year == nowZoned.year -> {
                val day = DateTimeFormatter.ofPattern("MMM d", locale).format(zoned)
                "$day, $timeText"
            }
            else -> {
                val day = DateTimeFormatter.ofPattern("MMM d, yyyy", locale).format(zoned)
                "$day, $timeText"
            }
        }
    }
}
