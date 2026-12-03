package com.upcpocket.shared.timetable

import kotlinx.serialization.Serializable

@Serializable
@ConsistentCopyVisibility
data class TimetableTerm internal constructor(
    val year: String,
    val term: String,
    val label: String,
    val startDate: String,
    val totalWeeks: Int,
)

@Serializable
@ConsistentCopyVisibility
data class TimetableIndex internal constructor(
    val terms: List<TimetableTerm>,
    val currentTerm: TimetableTerm?,
    val currentWeek: Int?,
    val fetchedAtEpochMillis: Long,
)

@Serializable
@ConsistentCopyVisibility
data class TimetableWeek internal constructor(
    val term: TimetableTerm,
    val week: Int,
    val dates: List<String>,
    val meetings: List<TimetableMeeting>,
    val fetchedAtEpochMillis: Long,
)

@Serializable
@ConsistentCopyVisibility
data class TimetableMeeting internal constructor(
    val id: String,
    val courseId: String?,
    val name: String,
    val date: String,
    val isoWeekday: Int,
    val startPeriod: Int,
    val endPeriod: Int,
    val sourcePeriods: List<Int>,
    val teachingWeeks: List<Int>,
    val weekLabel: String,
    val weekType: String?,
    val teacher: String?,
    val location: String?,
    val credit: String?,
    val courseType: String?,
    val examType: String?,
)

class TimetablePeriod internal constructor(val startsAt: String, val endsAt: String)

object TimetableBellSchedule {
    private val periods = listOf(
        TimetablePeriod("08:00", "08:45"), TimetablePeriod("08:50", "09:35"),
        TimetablePeriod("09:55", "10:40"), TimetablePeriod("10:45", "11:30"),
        TimetablePeriod("11:35", "12:20"), TimetablePeriod("14:00", "14:45"),
        TimetablePeriod("14:50", "15:35"), TimetablePeriod("15:55", "16:40"),
        TimetablePeriod("16:45", "17:30"), TimetablePeriod("19:00", "19:45"),
        TimetablePeriod("19:50", "20:35"), TimetablePeriod("20:40", "21:25"),
    )

    /** Campus local clock in Asia/Shanghai. Periods 13 and 14 have no confirmed times. */
    fun timeForPeriod(period: Int): TimetablePeriod? = periods.getOrNull(period - 1)
}
