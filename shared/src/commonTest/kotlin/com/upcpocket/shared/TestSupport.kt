package com.upcpocket.shared

import com.upcpocket.shared.network.SchoolHttp
import com.upcpocket.shared.network.configureSchoolHttp
import com.upcpocket.shared.timetable.TimetableCache
import com.upcpocket.shared.timetable.TimetableSnapshot
import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.MockRequestHandler
import kotlin.time.Clock
import kotlin.time.Instant

internal val testClock = object : Clock {
    override fun now(): Instant = Instant.parse("2026-09-07T03:00:00Z")
}

internal suspend fun withSchoolMock(handler: MockRequestHandler, block: suspend (SchoolHttp) -> Unit) {
    val engine = MockEngine(handler)
    val client = HttpClient(engine) { configureSchoolHttp() }
    try {
        block(SchoolHttp(client))
    } finally {
        client.close()
        engine.close()
    }
}

internal class TestTimetableCache : TimetableCache {
    private var snapshot: TimetableSnapshot? = null
    var failClear = false
    var failReplace = false

    override suspend fun read(): TimetableSnapshot? = snapshot

    override suspend fun replace(snapshot: TimetableSnapshot) {
        if (failReplace) fail(PocketError.STORAGE)
        this.snapshot = snapshot
    }

    override suspend fun clear() {
        if (failClear) fail(PocketError.STORAGE)
        snapshot = null
    }
}

internal const val YEAR = "2026-2027"
internal const val TERM = "1"
internal const val TIMETABLE_INDEX_FIXTURE = """{
  "e": 0,
  "d": {
    "termInfo": [
      {"year":"2025-2026", "term":"3", "startday":null},
      {"year":"2026-2027", "term":1, "startday":"2026-9-6", "countweek":"18"}
    ],
    "params": {"year":"2026-2027", "term":"1", "week":"1"}
  }
}"""

internal const val TIMETABLE_WEEK_FIXTURE = """{
  "e":"0",
  "d":{
    "weekdays":["2026-9-6","2026-09-07","2026-09-08","2026-09-09","2026-09-10","2026-09-11","2026-09-12"],
    "classes":[{}, {"c_2":[
      {"course_name":"示例课程", "course_id":"TEST-01", "teacher":"示例教师", "location":"示例楼 101",
       "lessArr":["6.0",3,2,2], "week":"1 - 5周，7,9", "week_type":"0", "weekday":7}
    ]}, {}, {}, {}, {}, {}]
  }
}"""
