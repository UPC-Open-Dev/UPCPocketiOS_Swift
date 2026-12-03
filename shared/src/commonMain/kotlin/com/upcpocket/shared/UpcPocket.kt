package com.upcpocket.shared

import com.upcpocket.shared.classroom.FreeClassroomRepository
import com.upcpocket.shared.network.SchoolHttp
import com.upcpocket.shared.network.SchoolEndpoint
import com.upcpocket.shared.network.platformHttpClient
import com.upcpocket.shared.power.PowerRepository
import com.upcpocket.shared.power.platformPowerRepository
import com.upcpocket.shared.timetable.TimetableRepository
import com.upcpocket.shared.timetable.platformTimetableCache
import kotlin.time.Clock
import kotlin.concurrent.atomics.AtomicInt
import kotlin.concurrent.atomics.ExperimentalAtomicApi

/** Shared repositories for all scenes in the app process. */
object UpcPocket {
    private val http by lazy { SchoolHttp(platformHttpClient()) }

    val timetable: TimetableRepository by lazy {
        TimetableRepository(http, platformTimetableCache(), Clock.System)
    }

    val classrooms: FreeClassroomRepository by lazy { FreeClassroomRepository(http, Clock.System) }

    val power: PowerRepository by lazy { platformPowerRepository() }
}

/** Native app transport with separate, immutable campus capabilities. */
@OptIn(ExperimentalAtomicApi::class)
class CampusRepositories(timetableEnabled: Boolean, classroomsEnabled: Boolean) {
    private val count = AtomicInt(0)
    private val http by lazy {
        SchoolHttp(
            platformHttpClient(),
            allows = { endpoint ->
                when (endpoint) {
                    SchoolEndpoint.TIMETABLE_INDEX, SchoolEndpoint.TIMETABLE_WEEK -> timetableEnabled
                    SchoolEndpoint.FREE_CLASSROOM -> classroomsEnabled
                }
            },
            onRequest = { count.fetchAndAdd(1) },
        )
    }

    val timetable by lazy { TimetableRepository(http, platformTimetableCache(), Clock.System) }
    val classrooms by lazy { FreeClassroomRepository(http, Clock.System) }
    val requestCount: Int get() = count.load()
}
