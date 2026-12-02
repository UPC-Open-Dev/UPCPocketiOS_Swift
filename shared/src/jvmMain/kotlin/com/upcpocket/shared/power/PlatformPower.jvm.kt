package com.upcpocket.shared.power

import kotlin.time.Clock

internal actual fun platformPowerRepository(): PowerRepository = PowerRepository(object : PowerStore {
    private var value: PowerRecord? = null
    override suspend fun read() = value
    override suspend fun write(record: PowerRecord) { value = record }
    override suspend fun clear() { value = null }
}, Clock.System)
