package com.upcpocket.shared.power

import com.upcpocket.shared.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.Serializable
import kotlin.time.Clock

@Serializable
class PowerRecord internal constructor(val building: String, val room: String, val kwh: String, val recordedAtEpochMillis: Long)

internal interface PowerStore {
    suspend fun read(): PowerRecord?
    suspend fun write(record: PowerRecord)
    suspend fun clear()
}
internal expect fun platformPowerRepository(): PowerRepository

class PowerRepository internal constructor(private val store: PowerStore, private val clock: Clock) {
    private val lock = Mutex()
    suspend fun cached(): PocketResult<PowerRecord> = lock.withLock {
        pocketResult { store.read()?.also { if (!valid(it)) fail(PocketError.STORAGE) } ?: fail(PocketError.CACHE_MISSING) }
    }
    suspend fun save(building: String, room: String, kwh: String): PocketResult<PowerRecord> = lock.withLock {
        pocketResult {
            val record = PowerRecord(building.trim(), room.trim(), kwh.trim(), clock.now().toEpochMilliseconds())
            if (!valid(record)) fail(PocketError.INVALID_INPUT)
            store.write(record)
            record
        }
    }
    suspend fun clear(): PocketResult<Boolean> = lock.withLock { pocketResult { store.clear(); true } }
    /** Local estimate only: amount in yuan divided by yuan per kWh, rounded half up. */
    fun estimate(amount: String, unitPrice: String): PocketResult<String> = pocketResult {
        val cents = fixed(amount.trim(), 2) ?: fail(PocketError.INVALID_INPUT)
        val price = fixed(unitPrice.trim(), 4) ?: fail(PocketError.INVALID_INPUT)
        if (price == 0L) fail(PocketError.INVALID_INPUT)
        val numerator = cents * 10_000L
        val hundredths = (numerator + price / 2) / price
        "${hundredths / 100}.${(hundredths % 100).toString().padStart(2, '0')}"
    }
    private fun fixed(value: String, scale: Int): Long? {
        if (!Regex("(?:0|[1-9][0-9]{0,6})(?:\\.[0-9]{1,$scale})?").matches(value)) return null
        val parts = value.split('.')
        val fraction = parts.getOrElse(1) { "" }.padEnd(scale, '0')
        return parts[0].toLong() * (if (scale == 2) 100 else 10_000) + fraction.toLong()
    }
    private fun valid(r: PowerRecord): Boolean = validText(r.building) && validText(r.room) &&
        number.matches(r.kwh) && r.recordedAtEpochMillis > 0
    private fun validText(s: String) = s.isNotBlank() && s.length <= 80 && s.none(Char::isISOControl)
    private companion object { val number = Regex("(?:0|[1-9][0-9]{0,6})(?:\\.[0-9]{1,3})?") }
}
