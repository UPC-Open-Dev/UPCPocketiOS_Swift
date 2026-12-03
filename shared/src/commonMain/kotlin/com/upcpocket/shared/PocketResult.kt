package com.upcpocket.shared

enum class PocketError {
    INVALID_INPUT,
    CAMPUS_ACCESS_DISABLED,
    AUTH_REQUIRED,
    LOGIN_IN_PROGRESS,
    SUPERSEDED,
    CACHE_MISSING,
    NETWORK,
    TIMEOUT,
    UPSTREAM,
    PROTOCOL,
    RESPONSE_TOO_LARGE,
    STORAGE,
}

class PocketResult<T : Any> internal constructor(val value: T?, val error: PocketError?)

internal class PocketFailure(val error: PocketError) : Exception(error.name)

internal fun fail(error: PocketError): Nothing = throw PocketFailure(error)

internal inline fun <T : Any> pocketResult(block: () -> T): PocketResult<T> = try {
    PocketResult(block(), null)
} catch (failure: PocketFailure) {
    PocketResult(null, failure.error)
}
