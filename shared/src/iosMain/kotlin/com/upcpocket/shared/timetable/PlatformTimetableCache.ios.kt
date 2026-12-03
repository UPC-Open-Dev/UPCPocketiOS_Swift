package com.upcpocket.shared.timetable

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail
import kotlinx.cinterop.BetaInteropApi
import kotlinx.cinterop.ExperimentalForeignApi
import kotlinx.cinterop.addressOf
import kotlinx.cinterop.usePinned
import kotlinx.io.files.Path
import platform.Foundation.NSCachesDirectory
import platform.Foundation.NSData
import platform.Foundation.NSDataWritingAtomic
import platform.Foundation.NSDataWritingFileProtectionComplete
import platform.Foundation.NSFileManager
import platform.Foundation.NSSearchPathForDirectoriesInDomains
import platform.Foundation.NSUserDomainMask
import platform.Foundation.create
import platform.Foundation.writeToFile

@OptIn(ExperimentalForeignApi::class, BetaInteropApi::class)
internal actual fun platformTimetableCache(): TimetableCache {
    val caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, true)
        .firstOrNull() as? String
    val manager = NSFileManager.defaultManager
    val legacy = caches?.let { Path(it, "UPCPocketKit").toString() }
    return FileTimetableCache(
        directory = caches?.let { Path(it, "UPCPocketCampusTimetable") },
        beforeAccess = {
            if (legacy != null && manager.fileExistsAtPath(legacy) && !manager.removeItemAtPath(legacy, error = null)) {
                fail(PocketError.STORAGE)
            }
        },
        protectedWrite = { path, bytes ->
            val data = bytes.usePinned { NSData.create(bytes = it.addressOf(0), length = bytes.size.toULong()) }
            val options = NSDataWritingAtomic or NSDataWritingFileProtectionComplete
            if (!data.writeToFile(path.toString(), options, error = null)) fail(PocketError.STORAGE)
        },
    )
}
