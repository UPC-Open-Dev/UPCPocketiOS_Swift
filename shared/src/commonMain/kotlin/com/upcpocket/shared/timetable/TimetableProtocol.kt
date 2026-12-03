package com.upcpocket.shared.timetable

import com.upcpocket.shared.network.integralInt
import com.upcpocket.shared.network.protocolError
import com.upcpocket.shared.network.requiredArray
import com.upcpocket.shared.network.requiredText
import com.upcpocket.shared.network.schoolData
import com.upcpocket.shared.network.schoolDate
import com.upcpocket.shared.network.text
import kotlinx.datetime.LocalDate
import kotlinx.datetime.isoDayNumber
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject

internal const val MAX_TEACHING_WEEKS = 30

internal object TimetableProtocol {
    private val cellPattern = Regex("c_([0-9]{1,2})")
    private val weekToken = Regex("([0-9]{1,2})(?:[-~—－]([0-9]{1,2}))?周?")
    private val weekSeparator = Regex("[,，、;；\\s]+")
    private val spacedRange = Regex("\\s*([-~—－])\\s*")
    private val seasons = mapOf("1" to "秋季", "2" to "春季", "3" to "夏季")

    fun index(document: JsonObject, fetchedAt: Long): TimetableIndex {
        val data = document.schoolData(authenticated = true)
        val terms = data.requiredArray("termInfo").mapNotNull { readTerm(it as? JsonObject) }
            .distinctBy { it.year to it.term }
        if (terms.isEmpty()) protocolError()

        val params = data["params"] as? JsonObject
        val year = params?.get("year").text()
        val term = params?.get("term").text()
        val current = if (year != null && term != null) {
            terms.firstOrNull { it.year == year && it.term == term } ?: protocolError()
        } else {
            null
        }
        val currentWeek = current?.let { params?.get("week").integralInt()?.takeIf { week -> week in 1..it.totalWeeks } }
        return TimetableIndex(terms, current, currentWeek, fetchedAt)
    }

    fun week(document: JsonObject, term: TimetableTerm, week: Int, fetchedAt: Long): TimetableWeek {
        val data = document.schoolData(authenticated = true)
        val days = data.requiredArray("classes")
        val weekdays = data.requiredArray("weekdays")
        if (days.size != 7 || weekdays.size != 7) protocolError()
        val start = schoolDate(term.startDate)?.toEpochDays() ?: protocolError()
        val dates = weekdays.map { element -> element.text()?.let(::schoolDate) ?: protocolError() }
        if (dates.withIndex().any { (offset, date) -> date.toEpochDays() != start + (week - 1) * 7 + offset }) {
            protocolError()
        }
        val meetings = days.flatMapIndexed { offset, day ->
            readDay(day as? JsonObject ?: protocolError(), dates[offset], week, term.totalWeeks)
        }
        return TimetableWeek(term, week, dates.map(LocalDate::toString), meetings, fetchedAt)
    }

    private fun readTerm(item: JsonObject?): TimetableTerm? {
        val year = item?.get("year").text()?.takeIf { it.length <= 40 } ?: return null
        val term = item?.get("term").text()?.takeIf { it.length <= 20 } ?: return null
        val start = item?.get("startday").text()?.let(::schoolDate) ?: return null
        val weeks = item?.get("countweek").integralInt()?.takeIf { it in 1..MAX_TEACHING_WEEKS } ?: return null
        val label = seasons[term] ?: "第${term}学期"
        return TimetableTerm(year, term, "$year $label", start.toString(), weeks)
    }

    private fun readDay(day: JsonObject, date: LocalDate, week: Int, totalWeeks: Int): List<TimetableMeeting> =
        day.entries.flatMap { (key, cell) ->
            if (!key.startsWith("c_")) return@flatMap emptyList()
            val cellPeriod = cellPattern.matchEntire(key)?.groupValues?.get(1)?.toInt() ?: protocolError()
            val rows = if (cell is JsonNull) emptyList() else cell as? JsonArray ?: protocolError()
            if (rows.isNotEmpty() && cellPeriod !in 1..14) protocolError()
            rows.flatMapIndexed { index, element ->
                val row = element as? JsonObject ?: protocolError()
                readMeeting(row, date, "$date/$key/$index", week, totalWeeks)
            }
        }.sortedWith(compareBy(TimetableMeeting::startPeriod, TimetableMeeting::endPeriod, TimetableMeeting::id))

    private fun readMeeting(
        row: JsonObject,
        date: LocalDate,
        rowId: String,
        week: Int,
        totalWeeks: Int,
    ): List<TimetableMeeting> {
        val name = row.requiredText("course_name")
        val weekLabel = row.requiredText("week")
        val teachingWeeks = readWeekNumbers(weekLabel, totalWeeks)
        if (week !in teachingWeeks) protocolError()
        val sourcePeriods = row.requiredArray("lessArr").map { element ->
            element.integralInt()?.takeIf { it in 1..14 } ?: protocolError()
        }
        if (sourcePeriods.isEmpty()) protocolError()
        return groupPeriods(sourcePeriods).map { periods ->
            TimetableMeeting(
                id = "$rowId/${periods.first}",
                courseId = row["course_id"].text(),
                name = name,
                date = date.toString(),
                isoWeekday = date.dayOfWeek.isoDayNumber,
                startPeriod = periods.first,
                endPeriod = periods.last,
                sourcePeriods = sourcePeriods,
                teachingWeeks = teachingWeeks,
                weekLabel = weekLabel,
                weekType = row["week_type"].text(),
                teacher = row["teacher"].text(),
                location = row["location"].text(),
                credit = row["credit"].text(),
                courseType = row["course_type"].text(),
                examType = row["khfs"].text(),
            )
        }
    }

    private fun readWeekNumbers(label: String, totalWeeks: Int): List<Int> = buildSet {
        val tokens = label.replace(spacedRange, "$1").split(weekSeparator).filter(String::isNotEmpty)
        for (token in tokens) {
            val groups = weekToken.matchEntire(token)?.groupValues ?: protocolError()
            val first = groups[1].toInt()
            val last = groups[2].toIntOrNull() ?: first
            if (last < first) protocolError()
            addAll(maxOf(first, 1)..minOf(last, totalWeeks))
        }
    }.sorted()

    private fun groupPeriods(sourcePeriods: List<Int>): List<IntRange> {
        val groups = mutableListOf<IntRange>()
        for (period in sourcePeriods.distinct().sorted()) {
            val previous = groups.lastOrNull()
            if (previous != null && period == previous.last + 1) {
                groups[groups.lastIndex] = previous.first..period
            } else {
                groups += period..period
            }
        }
        return groups
    }
}
