package com.upcpocket.shared.power

import kotlinx.cinterop.ExperimentalForeignApi
import kotlinx.io.files.Path
import platform.Foundation.NSApplicationSupportDirectory
import platform.Foundation.NSSearchPathForDirectoriesInDomains
import platform.Foundation.NSUserDomainMask
import kotlin.time.Clock

@OptIn(ExperimentalForeignApi::class)
internal actual fun platformPowerRepository(): PowerRepository {
    val directory = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, true).firstOrNull() as? String
    return PowerRepository(FilePowerStore(directory?.let { Path(it, "UPCPocketKit") }), Clock.System)
}
