package com.upcpocket.shared.timetable

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketFailure
import com.upcpocket.shared.TIMETABLE_INDEX_FIXTURE
import com.upcpocket.shared.TIMETABLE_WEEK_FIXTURE
import kotlinx.coroutines.test.runTest
import kotlinx.io.files.Path
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import java.nio.file.Files
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull

class FileTimetableCacheTest {
    @Test
    fun failedClearBlocksSnapshotAfterReopenUntilRetrySucceeds() = runTest {
        val folder = Files.createTempDirectory("upcpocket-cache-cleanup-")
        val path = Path(folder.toString())
        val cache = FileTimetableCache(path)
        val old = folder.resolve("timetable.json")
        val obstructed = folder.resolve("timetable.pending")
        val index = TimetableProtocol.index(Json.parseToJsonElement(TIMETABLE_INDEX_FIXTURE).jsonObject, 100)
        val snapshot = TimetableSnapshot(index)
        try {
            cache.replace(snapshot)
            Files.createDirectory(obstructed)
            Files.writeString(obstructed.resolve("blocked"), "synthetic obstruction")
            assertEquals(PocketError.STORAGE, assertFailsWith<PocketFailure> { cache.clear() }.error)
            assertEquals(true, Files.exists(old))
            val restarted = FileTimetableCache(path)
            assertEquals(PocketError.STORAGE, assertFailsWith<PocketFailure> { restarted.read() }.error)
            assertEquals(PocketError.STORAGE, assertFailsWith<PocketFailure> { restarted.replace(snapshot) }.error)
            Files.delete(obstructed.resolve("blocked"))
            restarted.clear()
            assertNull(FileTimetableCache(path).read())
        } finally {
            folder.toFile().deleteRecursively()
        }
    }

    @Test
    fun snapshotSurvivesReopenAndReplacementAndCanBeCleared() = runTest {
        val folder = Files.createTempDirectory("upcpocket-cache-")
        val path = Path(folder.toString())
        val cache = FileTimetableCache(path)
        try {
            cache.clear()
            assertNull(cache.read())
            val index = TimetableProtocol.index(Json.parseToJsonElement(TIMETABLE_INDEX_FIXTURE).jsonObject, 100)
            val term = assertNotNull(index.currentTerm)
            val week = TimetableProtocol.week(Json.parseToJsonElement(TIMETABLE_WEEK_FIXTURE).jsonObject, term, 1, 200)
            val original = TimetableSnapshot(index, listOf(week))
            cache.replace(original)
            assertEquals(original, FileTimetableCache(path).read())

            val replacement = TimetableSnapshot(index)
            cache.replace(replacement)
            assertEquals(replacement, FileTimetableCache(path).read())
            assertFalse(Files.exists(folder.resolve("timetable.pending")))

            val snapshotFile = folder.resolve("timetable.json")
            Files.writeString(snapshotFile, Files.readString(snapshotFile).replace("\"version\":1", "\"version\":2"))
            assertEquals(PocketError.STORAGE, assertFailsWith<PocketFailure> { cache.read() }.error)
            cache.clear()
            assertNull(FileTimetableCache(path).read())
        } finally {
            cache.clear()
            Files.deleteIfExists(folder)
        }
    }
}
