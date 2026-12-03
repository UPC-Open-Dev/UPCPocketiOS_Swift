package com.upcpocket.shared.timetable

internal actual fun platformTimetableCache(): TimetableCache = MemoryTimetableCache()

internal class MemoryTimetableCache : TimetableCache {
    private var snapshot: TimetableSnapshot? = null

    override suspend fun read(): TimetableSnapshot? = snapshot

    override suspend fun replace(snapshot: TimetableSnapshot) {
        this.snapshot = snapshot
    }

    override suspend fun clear() {
        snapshot = null
    }
}
