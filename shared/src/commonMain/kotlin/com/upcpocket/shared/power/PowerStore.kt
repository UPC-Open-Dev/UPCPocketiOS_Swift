package com.upcpocket.shared.power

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
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json

internal class FilePowerStore(private val directory: Path?) : PowerStore {
    override suspend fun read(): PowerRecord? = disk { dir ->
        val file = Path(dir, "power.json")
        if (!SystemFileSystem.exists(file)) return@disk null
        val bytes = SystemFileSystem.source(file).buffered().use {
            if (it.request(16385)) fail(PocketError.STORAGE)
            it.readByteArray()
        }
        Json.decodeFromString<PowerRecord>(bytes.decodeToString(throwOnInvalidSequence = true))
    }
    override suspend fun write(record: PowerRecord) = disk { dir ->
        SystemFileSystem.createDirectories(dir)
        val pending = Path(dir, "power.pending")
        try {
            SystemFileSystem.sink(pending).buffered().use { it.write(Json.encodeToString(record).encodeToByteArray()) }
            SystemFileSystem.atomicMove(pending, Path(dir, "power.json"))
        } catch (e: Exception) {
            runCatching { SystemFileSystem.delete(pending, mustExist = false) }; throw e
        }
    }
    override suspend fun clear() = disk { dir ->
        SystemFileSystem.delete(Path(dir, "power.pending"), mustExist = false)
        SystemFileSystem.delete(Path(dir, "power.json"), mustExist = false)
    }
    private suspend fun <T> disk(block: (Path) -> T): T = withContext(Dispatchers.IO) {
        try { block(directory ?: fail(PocketError.STORAGE)) }
        catch (_: IOException) { fail(PocketError.STORAGE) }
        catch (_: SerializationException) { fail(PocketError.STORAGE) }
        catch (_: CharacterCodingException) { fail(PocketError.STORAGE) }
        catch (_: UnsupportedOperationException) { fail(PocketError.STORAGE) }
    }
}
