package com.upcpocket.shared.classroom

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.fail
import com.upcpocket.shared.network.SchoolEndpoint
import com.upcpocket.shared.network.SchoolHttp
import com.upcpocket.shared.network.integralInt
import com.upcpocket.shared.network.protocolError
import com.upcpocket.shared.network.requiredArray
import com.upcpocket.shared.network.requiredText
import com.upcpocket.shared.network.schoolData
import com.upcpocket.shared.network.schoolDate
import com.upcpocket.shared.pocketResult
import io.ktor.http.parameters
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlin.time.Clock

enum class Campus(val schoolLabel: String) {
    TANGDAOWAN("唐岛湾校区"),
    GUZHENKOU("古镇口校区"),
}

class FreeClassroomQuery(
    val campus: Campus,
    val date: String,
    val building: String,
    val periods: List<Int>,
)

class Classroom internal constructor(
    val code: String,
    val name: String,
    val building: String,
    val capacity: Int?,
    val available: Boolean,
)

class FreeClassroomResult internal constructor(
    val query: FreeClassroomQuery,
    val buildings: List<String>,
    val rooms: List<Classroom>,
    val fetchedAtEpochMillis: Long,
) {
    val availableRooms: List<Classroom> get() = rooms.filter(Classroom::available)
}

class FreeClassroomRepository internal constructor(private val http: SchoolHttp, private val clock: Clock) {
    suspend fun query(query: FreeClassroomQuery): PocketResult<FreeClassroomResult> = pocketResult {
        val date = schoolDate(query.date)?.toString() ?: fail(PocketError.INVALID_INPUT)
        val building = query.building.trim()
        val periods = query.periods.distinct().sorted()
        if (building.isEmpty() || building.length > 100 || building.any(Char::isISOControl) ||
            periods.isEmpty() || periods.any { it !in 1..13 }
        ) fail(PocketError.INVALID_INPUT)

        val form = parameters {
            append("xq", query.campus.schoolLabel)
            append("date", date)
            append("lh", building)
            periods.forEach { append("jc[]", it.toString()) }
        }
        val normalizedQuery = FreeClassroomQuery(query.campus, date, building, periods)
        val data = http.request(SchoolEndpoint.FREE_CLASSROOM, form).document.schoolData(authenticated = false)
        parseClassrooms(data, normalizedQuery, clock.now().toEpochMilliseconds())
    }

    private fun parseClassrooms(data: JsonObject, query: FreeClassroomQuery, fetchedAt: Long): FreeClassroomResult {
        val directory = roomGroups(data["all"])
        val free = roomGroups(data["js"])
        val freeBuildingsByCode = roomLocations(free)
        val directoryBuildingsByCode = roomLocations(directory)
        if (free.keys.any { it !in directory } || freeBuildingsByCode.any { (code, building) ->
                directoryBuildingsByCode[code] != building
            }
        ) protocolError()
        val rooms = directory.flatMap { (building, entries) ->
            entries.map { room ->
                if (room.requiredText("xqm") != query.campus.schoolLabel || room.requiredText("jxlm") != building ||
                    (query.building != ALL_BUILDINGS && query.building != building)
                ) protocolError()
                val code = room.requiredText("code")
                Classroom(
                    code = code,
                    name = room.requiredText("name"),
                    building = building,
                    capacity = room["num"].integralInt()?.takeIf { it > 0 },
                    available = freeBuildingsByCode[code] == building,
                )
            }
        }
        val buildings = data.requiredArray("listLh").map { item ->
            (item as? JsonObject ?: protocolError()).requiredText("id")
        }
        return FreeClassroomResult(query, (listOf(ALL_BUILDINGS) + buildings).distinct(), rooms, fetchedAt)
    }

    private fun roomGroups(value: JsonElement?): Map<String, List<JsonObject>> = when (value) {
        is JsonObject -> value.mapValues { (_, rows) ->
            (rows as? JsonArray ?: protocolError()).map { it as? JsonObject ?: protocolError() }
        }
        is JsonArray -> if (value.isEmpty()) emptyMap() else protocolError()
        else -> protocolError()
    }

    private fun roomLocations(groups: Map<String, List<JsonObject>>): Map<String, String> = buildMap {
        groups.forEach { (building, rooms) ->
            rooms.forEach { room ->
                val roomBuilding = room["jxlm"]
                if (roomBuilding != null && room.requiredText("jxlm") != building) protocolError()
                if (put(room.requiredText("code"), building) != null) protocolError()
            }
        }
    }

    companion object {
        const val ALL_BUILDINGS = "全部"
    }
}
