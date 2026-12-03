package com.upcpocket.shared.timetable

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.IO
import kotlinx.coroutines.withContext
import kotlinx.io.IOException
import kotlinx.io.buffered
import kotlinx.io.files.Path
import kotlinx.io.files.SystemFileSystem
import kotlinx.io.readByteArray
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json

@Serializable
internal data class TimetableSnapshot(
    val index: TimetableIndex,
    val weeks: List<TimetableWeek> = emptyList(),
    val version: Int = 1,
)

internal interface TimetableCache {
    suspend fun read(): TimetableSnapshot?
    suspend fun replace(snapshot: TimetableSnapshot)
    suspend fun clear()
}

internal expect fun platformTimetableCache(): TimetableCache

internal class FileTimetableCache(
    private val directory: Path?,
    private val beforeAccess: () -> Unit = {},
    private val protectedWrite: ((Path, ByteArray) -> Unit)? = null,
) : TimetableCache {
    override suspend fun read(): TimetableSnapshot? = onDisk { folder ->
        requireReadable(folder)
        val file = Path(folder, CACHE_FILE)
        if (!SystemFileSystem.exists(file)) return@onDisk null
        val bytes = SystemFileSystem.source(file).buffered().use { source ->
            if (source.request(MAX_BYTES + 1)) fail(PocketError.STORAGE)
            source.readByteArray()
        }
        val snapshot = json.decodeFromString<TimetableSnapshot>(bytes.decodeToString(throwOnInvalidSequence = true))
        if (snapshot.version != 1) fail(PocketError.STORAGE)
        snapshot
    }

    override suspend fun replace(snapshot: TimetableSnapshot) = onDisk { folder ->
        requireReadable(folder)
        val bytes = json.encodeToString(snapshot).encodeToByteArray()
        if (bytes.size > MAX_BYTES) fail(PocketError.STORAGE)
        SystemFileSystem.createDirectories(folder)
        val destination = Path(folder, CACHE_FILE)
        if (protectedWrite != null) return@onDisk protectedWrite.invoke(destination, bytes)
        val pending = Path(folder, PENDING_FILE)
        try {
            SystemFileSystem.sink(pending).buffered().use { it.write(bytes) }
            SystemFileSystem.atomicMove(pending, destination)
        } catch (failure: Exception) {
            runCatching { SystemFileSystem.delete(pending, mustExist = false) }
            throw failure
        }
    }

    override suspend fun clear() = onDisk { folder ->
        if (!SystemFileSystem.exists(folder)) return@onDisk
        val marker = Path(folder, CLEANUP_FILE)
        if (!SystemFileSystem.exists(marker)) {
            SystemFileSystem.sink(marker).use { }
        }
        SystemFileSystem.delete(Path(folder, PENDING_FILE), mustExist = false)
        SystemFileSystem.delete(Path(folder, CACHE_FILE), mustExist = false)
        SystemFileSystem.delete(marker)
    }

    private fun requireReadable(folder: Path) {
        if (SystemFileSystem.exists(Path(folder, CLEANUP_FILE))) fail(PocketError.STORAGE)
    }

    private suspend fun <T> onDisk(operation: (Path) -> T): T = withContext(Dispatchers.IO) {
        try {
            beforeAccess()
            operation(directory ?: fail(PocketError.STORAGE))
        } catch (_: IOException) {
            fail(PocketError.STORAGE)
        } catch (_: SerializationException) {
            fail(PocketError.STORAGE)
        } catch (_: CharacterCodingException) {
            fail(PocketError.STORAGE)
        } catch (_: UnsupportedOperationException) {
            fail(PocketError.STORAGE)
        }
    }

    private companion object {
        const val CACHE_FILE = "timetable.json"
        const val CLEANUP_FILE = "cleanup-required"
        const val PENDING_FILE = "timetable.pending"
        const val MAX_BYTES = 16L * 1024 * 1024
        val json = Json { encodeDefaults = true }
    }
}
