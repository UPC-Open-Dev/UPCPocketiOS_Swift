package com.upcpocket.shared.power

import com.upcpocket.shared.PocketError
import kotlinx.coroutines.test.runTest
import kotlinx.io.files.Path
import java.nio.file.Files
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.time.Clock

class FilePowerStoreTest {
    @Test fun persistsAndHandlesCorruption() = runTest {
        val folder = Files.createTempDirectory("upcpocket-power-")
        val store = FilePowerStore(Path(folder.toString()))
        try {
            val repo = PowerRepository(store, Clock.System)
            assertEquals("12.5", repo.save("楼", "101", "12.5").value?.kwh)
            val reopened = PowerRepository(FilePowerStore(Path(folder.toString())), Clock.System)
            assertEquals("101", reopened.cached().value?.room)
            Files.writeString(folder.resolve("power.json"), "invalid")
            assertEquals(PocketError.STORAGE, reopened.cached().error)
            assertEquals(true, reopened.clear().value)
            assertEquals(PocketError.CACHE_MISSING, reopened.cached().error)
        } finally { store.clear(); Files.deleteIfExists(folder) }
    }
}
