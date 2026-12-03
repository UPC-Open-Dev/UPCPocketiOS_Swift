package com.upcpocket.shared.timetable

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.PocketFailure
import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.fail
import com.upcpocket.shared.network.SchoolEndpoint
import com.upcpocket.shared.network.SchoolHttp
import com.upcpocket.shared.network.schoolDate
import com.upcpocket.shared.pocketResult
import io.ktor.http.parameters
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlin.time.Clock

class TimetableRepository internal constructor(
    private val http: SchoolHttp,
    private val cache: TimetableCache,
    private val clock: Clock,
) {
    private val state = Mutex()
    private val requests = Mutex()
    private var pendingLogin: TimetableLogin? = null
    private var session: Session? = null
    private var cacheBlocked = false

    suspend fun beginLogin(): TimetableLogin = state.withLock {
        session = null
        TimetableLogin().also { pendingLogin = it }
    }

    suspend fun cancelLogin(login: TimetableLogin) = state.withLock {
        if (pendingLogin === login) pendingLogin = null
    }

    suspend fun completeLogin(
        login: TimetableLogin,
        landingUrl: String,
        cookies: List<TimetableWebCookie>,
    ): PocketResult<TimetableIndex> = pocketResult {
        requests.withLock {
            state.withLock { checkAttempt(login) }
            if (!login.isLandingPage(landingUrl)) fail(PocketError.INVALID_INPUT)
            val candidates = TimetableCookies.fromWeb(cookies, now())
            val index = try {
                readIndex(candidates)
            } catch (failure: PocketFailure) {
                state.withLock { checkAttempt(login) }
                throw failure
            }
            state.withLock {
                checkAttempt(login)
                withContext(NonCancellable) {
                    if (cacheBlocked) fail(PocketError.STORAGE)
                    cache.replace(TimetableSnapshot(index.value))
                    cacheBlocked = false
                    session = Session(index.cookies)
                    pendingLogin = null
                }
            }
            index.value
        }
    }

    /** A nil result indicates that the local session and its cached data were cleared. */
    suspend fun signOut(): PocketError? = state.withLock {
        withContext(NonCancellable) {
            session = null
            pendingLogin = null
            cacheBlocked = true
            try {
                cache.clear()
                cacheBlocked = false
                null
            } catch (failure: PocketFailure) {
                failure.error
            }
        }
    }

    suspend fun cachedIndex(): PocketResult<TimetableIndex> = pocketResult {
        state.withLock { readCache().index }
    }

    suspend fun cachedWeek(year: String, term: String, week: Int): PocketResult<TimetableWeek> = pocketResult {
        validateWeekRequest(year, term, week)
        state.withLock {
            readCache().weeks.firstOrNull { it.term.year == year && it.term.term == term && it.week == week }
                ?: fail(PocketError.CACHE_MISSING)
        }
    }

    /** Reads a complete cached week covering the campus date without opening a session. */
    suspend fun cachedWeekForDate(date: String): PocketResult<TimetableWeek> = pocketResult {
        val campusDate = schoolDate(date)?.toString() ?: fail(PocketError.INVALID_INPUT)
        state.withLock {
            readCache().weeks.asSequence().filter { campusDate in it.dates }
                .maxByOrNull(TimetableWeek::fetchedAtEpochMillis) ?: fail(PocketError.CACHE_MISSING)
        }
    }

    suspend fun refreshIndex(): PocketResult<TimetableIndex> = pocketResult {
        useSession { active ->
            val index = readIndex(active.cookies)
            state.withLock {
                checkSession(active)
                val terms = index.value.terms.toSet()
                val compatible = cache.read()?.weeks.orEmpty().filter { it.term in terms }
                withContext(NonCancellable) {
                    cache.replace(TimetableSnapshot(index.value, compatible))
                    active.cookies = index.cookies
                }
            }
            index.value
        }
    }

    suspend fun syncWeek(year: String, term: String, week: Int): PocketResult<TimetableWeek> = pocketResult {
        validateWeekRequest(year, term, week)
        useSession { active ->
            val before = state.withLock {
                checkSession(active)
                readCache()
            }
            val selected = before.index.terms.firstOrNull { it.year == year && it.term == term }
                ?: fail(PocketError.INVALID_INPUT)
            if (week !in 1..selected.totalWeeks) fail(PocketError.INVALID_INPUT)

            val form = parameters {
                append("year", selected.year)
                append("term", selected.term)
                append("week", week.toString())
                append("type", "2")
            }
            val endpoint = SchoolEndpoint.TIMETABLE_WEEK
            val response = http.request(endpoint, form, active.cookies.headerFor(endpoint.path, now()))
            val result = TimetableProtocol.week(response.document, selected, week, now())
            val remaining = before.weeks.filterNot { it.term == selected && it.week == week }
            state.withLock {
                checkSession(active)
                withContext(NonCancellable) {
                    cache.replace(before.copy(weeks = remaining + result))
                    active.cookies = active.cookies.applyResponse(response.setCookies, endpoint.path, now())
                }
            }
            result
        }
    }

    private suspend fun readCache(): TimetableSnapshot {
        if (pendingLogin != null) fail(PocketError.LOGIN_IN_PROGRESS)
        if (cacheBlocked) fail(PocketError.STORAGE)
        return cache.read() ?: fail(PocketError.CACHE_MISSING)
    }

    private suspend fun readIndex(cookies: TimetableCookies): IndexResponse {
        val endpoint = SchoolEndpoint.TIMETABLE_INDEX
        val response = http.request(endpoint, cookieHeader = cookies.headerFor(endpoint.path, now()))
        val updated = cookies.applyResponse(response.setCookies, endpoint.path, now())
        return IndexResponse(TimetableProtocol.index(response.document, now()), updated)
    }

    private suspend fun <T> useSession(block: suspend (Session) -> T): T {
        val active = state.withLock {
            if (pendingLogin != null) fail(PocketError.LOGIN_IN_PROGRESS)
            session ?: fail(PocketError.AUTH_REQUIRED)
        }
        return requests.withLock {
            state.withLock { checkSession(active) }
            try {
                block(active)
            } catch (failure: PocketFailure) {
                state.withLock {
                    checkSession(active)
                    if (failure.error == PocketError.AUTH_REQUIRED) session = null
                }
                throw failure
            }
        }
    }

    private fun checkAttempt(login: TimetableLogin) {
        if (pendingLogin !== login) fail(PocketError.SUPERSEDED)
    }

    private fun checkSession(active: Session) {
        if (session !== active) fail(PocketError.SUPERSEDED)
    }

    private fun validateWeekRequest(year: String, term: String, week: Int) {
        if (year.isBlank() || year.length > 40 || term.isBlank() || term.length > 20 || week !in 1..MAX_TEACHING_WEEKS) {
            fail(PocketError.INVALID_INPUT)
        }
    }

    private fun now(): Long = clock.now().toEpochMilliseconds()

    private class Session(var cookies: TimetableCookies)

    private class IndexResponse(val value: TimetableIndex, val cookies: TimetableCookies)
}
