package com.upcpocket.shared.power

import com.upcpocket.shared.PocketError
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.time.Clock

class PowerRepositoryTest {
    private class Store : PowerStore {
        var record: PowerRecord? = null
        override suspend fun read() = record
        override suspend fun write(record: PowerRecord) { this.record = record }
        override suspend fun clear() { record = null }
    }
    @Test fun savesAndClears() = runTest {
        val store = Store(); val repo = PowerRepository(store, Clock.System)
        assertEquals(PocketError.CACHE_MISSING, repo.cached().error)
        val saved = repo.save(" 楼一 ", " 101 ", " 12.30 ").value!!
        assertEquals("楼一", saved.building)
        assertEquals("101", saved.room)
        assertEquals("12.30", repo.cached().value?.kwh)
        assertEquals(true, repo.clear().value)
        assertEquals(PocketError.CACHE_MISSING, repo.cached().error)
    }
    @Test fun rejectsBadInputWithoutOverwriting() = runTest {
        val store = Store(); val repo = PowerRepository(store, Clock.System)
        repo.save("楼", "101", "0")
        for (bad in listOf("-1", "NaN", "1e3", "1.2345", "", "99999999")) {
            assertEquals(PocketError.INVALID_INPUT, repo.save("楼", "101", bad).error)
            assertEquals("0", repo.cached().value?.kwh)
        }
        assertEquals(PocketError.INVALID_INPUT, repo.save("楼\n栋", "101", "1").error)
        assertEquals(PocketError.INVALID_INPUT, repo.save("楼", " ", "1").error)
    }
    @Test fun estimatesWithFixedPointAndHalfUpRounding() {
        val repo = PowerRepository(Store(), Clock.System)
        assertEquals("20.00", repo.estimate("10", "0.5").value)
        assertEquals("0.03", repo.estimate("0.01", "0.4").value)
        assertEquals("0.00", repo.estimate("0", "1").value)
        assertEquals("99999999900.00", repo.estimate("9999999.99", "0.0001").value)
        for ((amount, price) in listOf("1" to "0", "1" to "0.00001", "1.001" to "1", "-1" to "1", "1" to "NaN", "10000000" to "1")) {
            assertEquals(PocketError.INVALID_INPUT, repo.estimate(amount, price).error)
        }
    }
    @Test fun corruptStoredRecordIsNotReturned() = runTest {
        val store = Store(); store.record = PowerRecord("楼", "101", "NaN", 1)
        val result = PowerRepository(store, Clock.System).cached()
        assertEquals(PocketError.STORAGE, result.error)
        assertNull(result.value)
    }
}
