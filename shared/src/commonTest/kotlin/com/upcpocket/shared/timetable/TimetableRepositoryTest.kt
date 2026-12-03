package com.upcpocket.shared.timetable

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.TERM
import com.upcpocket.shared.TIMETABLE_INDEX_FIXTURE
import com.upcpocket.shared.TIMETABLE_WEEK_FIXTURE
import com.upcpocket.shared.TestTimetableCache
import com.upcpocket.shared.YEAR
import com.upcpocket.shared.testClock
import com.upcpocket.shared.withSchoolMock
import io.ktor.client.engine.mock.respond
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpMethod
import io.ktor.http.HttpStatusCode
import io.ktor.http.content.OutgoingContent
import io.ktor.http.headersOf
import io.ktor.http.parseQueryString
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class TimetableRepositoryTest {
    @Test
    fun officialLoginAndWeekSyncKeepOnlyScopedCookiesAndCompleteWeeks() = runTest {
        var requests = 0
        withSchoolMock(handler = { request ->
            requests++
            assertEquals("https", request.url.protocol.name)
            assertEquals("app.upc.edu.cn", request.url.host)
            assertEquals("XMLHttpRequest", request.headers["X-Requested-With"])
            assertEquals(landing, request.headers[HttpHeaders.Referrer])
            when (request.url.encodedPath) {
                indexPath -> {
                    assertEquals(HttpMethod.Get, request.method)
                    assertEquals("indexOnly=a; session=before", request.headers[HttpHeaders.Cookie])
                    respond(
                        TIMETABLE_INDEX_FIXTURE,
                        headers = headersOf(HttpHeaders.SetCookie, listOf(
                            "session=after; Path=/; Secure; HttpOnly",
                            "ignored=value; Domain=.upc.edu.cn; Path=/",
                        )),
                    )
                }
                weekPath -> {
                    assertEquals(HttpMethod.Post, request.method)
                    assertEquals("session=after", request.headers[HttpHeaders.Cookie])
                    val form = parseQueryString((request.body as OutgoingContent.ByteArrayContent).bytes().decodeToString())
                    assertEquals(YEAR, form["year"])
                    assertEquals(TERM, form["term"])
                    assertEquals("1", form["week"])
                    assertEquals("2", form["type"])
                    respond(TIMETABLE_WEEK_FIXTURE)
                }
                else -> error("Unexpected destination")
            }
        }) { http ->
            val cache = TestTimetableCache()
            val repo = TimetableRepository(http, cache, testClock)
            assertEquals(PocketError.CACHE_MISSING, repo.cachedIndex().error)
            assertEquals(PocketError.AUTH_REQUIRED, repo.syncWeek(YEAR, TERM, 1).error)
            assertEquals(0, requests)
            val login = repo.beginLogin()
            assertEquals(PocketError.LOGIN_IN_PROGRESS, repo.cachedIndex().error)
            assertEquals(PocketError.LOGIN_IN_PROGRESS, repo.cachedWeekForDate("2026-09-07").error)
            val cookies = listOf(
                webCookie(),
                webCookie("indexOnly", "a", ".app.upc.edu.cn", indexPath),
                webCookie("cas", "fake", "cas.upc.edu.cn"),
                webCookie("wide", "fake", ".upc.edu.cn"),
                webCookie("unrelated", "fake", path = "/freeclass/"),
                webCookie("bad", "a;injected=b"),
                webCookie("past", "fake", expires = 0),
            )
            val index = assertNotNull(repo.completeLogin(login, landing, cookies).value)
            assertEquals(1, index.terms.size)
            assertEquals("2026-09-06", index.currentTerm?.startDate)
            assertEquals(1, index.currentWeek)
            assertEquals(PocketError.CACHE_MISSING, repo.cachedWeek(YEAR, TERM, 1).error)
            val week = assertNotNull(repo.syncWeek(YEAR, TERM, 1).value)
            assertEquals(7, week.dates.size)
            assertEquals(listOf(2, 6), week.meetings.map(TimetableMeeting::startPeriod))
            assertEquals(listOf(3, 6), week.meetings.map(TimetableMeeting::endPeriod))
            assertEquals(listOf(6, 3, 2, 2), week.meetings.first().sourcePeriods)
            assertEquals(listOf(1, 2, 3, 4, 5, 7, 9), week.meetings.first().teachingWeeks)
            assertEquals(1, week.meetings.first().isoWeekday)
            assertEquals(week, repo.cachedWeek(YEAR, TERM, 1).value)

            val relaunched = TimetableRepository(http, cache, testClock)
            assertEquals(week, relaunched.cachedWeek(YEAR, TERM, 1).value)
            assertEquals(week, relaunched.cachedWeekForDate("2026-09-07").value)
            assertEquals(PocketError.CACHE_MISSING, relaunched.cachedWeekForDate("2026-09-13").error)
            assertEquals(PocketError.INVALID_INPUT, relaunched.cachedWeekForDate("2026-09-31").error)
            assertEquals(PocketError.AUTH_REQUIRED, relaunched.refreshIndex().error)
            assertEquals(2, requests)
        }
    }

    @Test
    fun validEmptyWeekSurvivesProtocolFailureAndServerExpiry() = runTest {
        var weekResponse = TIMETABLE_WEEK_FIXTURE.replace(
            Regex("\\{\"c_2\":.*?\\]\\}", RegexOption.DOT_MATCHES_ALL),
            "{}",
        )
        withSchoolMock(handler = { request ->
            respond(if (request.url.encodedPath == indexPath) TIMETABLE_INDEX_FIXTURE else weekResponse)
        }) { http ->
            val repo = TimetableRepository(http, TestTimetableCache(), testClock)
            assertNotNull(repo.completeLogin(repo.beginLogin(), landing, listOf(webCookie())).value)
            val empty = assertNotNull(repo.syncWeek(YEAR, TERM, 1).value)
            assertTrue(empty.meetings.isEmpty())
            assertEquals(empty, repo.cachedWeekForDate("2026-09-07").value)

            weekResponse = TIMETABLE_WEEK_FIXTURE.replace("2026-09-07", "2026-09-08")
            assertEquals(PocketError.PROTOCOL, repo.syncWeek(YEAR, TERM, 1).error)
            assertEquals(empty, repo.cachedWeek(YEAR, TERM, 1).value)

            weekResponse = TIMETABLE_WEEK_FIXTURE.replace("1 - 5周，7,9", "2-5周")
            assertEquals(PocketError.PROTOCOL, repo.syncWeek(YEAR, TERM, 1).error)
            assertEquals(empty, repo.cachedWeek(YEAR, TERM, 1).value)

            weekResponse = """{"e":10013}"""
            assertEquals(PocketError.AUTH_REQUIRED, repo.syncWeek(YEAR, TERM, 1).error)
            assertEquals(PocketError.AUTH_REQUIRED, repo.refreshIndex().error)
            assertEquals(empty, repo.cachedWeek(YEAR, TERM, 1).value)
        }
    }

    @Test
    fun loginReplacementPublishesOnlyAfterIndexAndCacheCommit() = runTest {
        var reply = TIMETABLE_INDEX_FIXTURE
        withSchoolMock(handler = { request ->
            respond(if (request.url.encodedPath == indexPath) reply else TIMETABLE_WEEK_FIXTURE)
        }) { http ->
            val cache = TestTimetableCache()
            val repo = TimetableRepository(http, cache, testClock)
            assertNotNull(repo.completeLogin(repo.beginLogin(), landing, listOf(webCookie())).value)
            val existing = assertNotNull(repo.syncWeek(YEAR, TERM, 1).value)
            val oldAttempt = repo.beginLogin()
            val newAttempt = repo.beginLogin()
            assertEquals(PocketError.SUPERSEDED, repo.completeLogin(oldAttempt, landing, listOf(webCookie())).error)
            assertEquals(PocketError.INVALID_INPUT, repo.completeLogin(newAttempt, newAttempt.loginUrl, listOf(webCookie())).error)

            reply = """{"e":"10013"}"""
            assertEquals(PocketError.AUTH_REQUIRED, repo.completeLogin(newAttempt, landing, listOf(webCookie())).error)
            assertEquals(PocketError.LOGIN_IN_PROGRESS, repo.cachedWeek(YEAR, TERM, 1).error)
            repo.cancelLogin(newAttempt)
            assertEquals(existing, repo.cachedWeek(YEAR, TERM, 1).value)
            assertEquals(PocketError.AUTH_REQUIRED, repo.refreshIndex().error)

            val replacement = repo.beginLogin()
            reply = TIMETABLE_INDEX_FIXTURE
            cache.failReplace = true
            assertEquals(PocketError.STORAGE, repo.completeLogin(replacement, landing, listOf(webCookie())).error)
            assertEquals(PocketError.LOGIN_IN_PROGRESS, repo.cachedIndex().error)
            cache.failReplace = false
            assertNotNull(repo.completeLogin(replacement, landing, listOf(webCookie())).value)
            assertEquals(PocketError.CACHE_MISSING, repo.cachedWeek(YEAR, TERM, 1).error)
        }
    }

    @Test
    fun signOutDiscardsLateWeekAndBlocksCacheAfterFailedClear() = runTest {
        val fetching = CompletableDeferred<Unit>()
        val resume = CompletableDeferred<Unit>()
        withSchoolMock(handler = { request ->
            if (request.url.encodedPath == indexPath) {
                respond(TIMETABLE_INDEX_FIXTURE)
            } else {
                fetching.complete(Unit)
                resume.await()
                respond(TIMETABLE_WEEK_FIXTURE)
            }
        }) { http ->
            val cache = TestTimetableCache()
            val repo = TimetableRepository(http, cache, testClock)
            assertNotNull(repo.completeLogin(repo.beginLogin(), landing, listOf(webCookie())).value)
            val week = async { repo.syncWeek(YEAR, TERM, 1) }
            fetching.await()
            cache.failClear = true
            assertEquals(PocketError.STORAGE, repo.signOut())
            resume.complete(Unit)
            assertEquals(PocketError.SUPERSEDED, week.await().error)
            assertEquals(PocketError.STORAGE, repo.cachedIndex().error)
            cache.failClear = false
            assertNull(repo.signOut())
            assertEquals(PocketError.CACHE_MISSING, repo.cachedIndex().error)
        }
    }

    @Test
    fun businessRedirectDoesNotFollowOrForwardCookies() = runTest {
        var requests = 0
        withSchoolMock(handler = {
            requests++
            respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "https://cas.upc.edu.cn/cas/login"))
        }) { http ->
            val repo = TimetableRepository(http, TestTimetableCache(), testClock)
            assertEquals(PocketError.AUTH_REQUIRED, repo.completeLogin(repo.beginLogin(), landing, listOf(webCookie())).error)
            assertEquals(1, requests)
        }
    }

    @Test
    fun refreshIndexPreservesMatchingWeeksAndDropsChangedTermDates() = runTest {
        var indexResponse = TIMETABLE_INDEX_FIXTURE
        withSchoolMock(handler = { request ->
            respond(if (request.url.encodedPath == indexPath) indexResponse else TIMETABLE_WEEK_FIXTURE)
        }) { http ->
            val repo = TimetableRepository(http, TestTimetableCache(), testClock)
            assertNotNull(repo.completeLogin(repo.beginLogin(), landing, listOf(webCookie())).value)
            val week = assertNotNull(repo.syncWeek(YEAR, TERM, 1).value)
            assertNotNull(repo.refreshIndex().value)
            assertEquals(week, repo.cachedWeek(YEAR, TERM, 1).value)

            indexResponse = indexResponse.replace("2026-9-6", "2026-9-13")
            val refreshed = assertNotNull(repo.refreshIndex().value)
            assertEquals("2026-09-13", refreshed.currentTerm?.startDate)
            assertEquals(PocketError.CACHE_MISSING, repo.cachedWeek(YEAR, TERM, 1).error)
        }
    }

    @Test
    fun webLoginUsesOnlyOfficialHttpsDocuments() {
        val login = TimetableLogin()
        assertTrue(login.allowsNavigation(login.loginUrl))
        assertTrue(login.allowsNavigation("https://cas.upc.edu.cn/cas/login-mobile.html"))
        assertTrue(login.allowsNavigation("https://app.upc.edu.cn/a_upc/api/cas/login?ticket=example"))
        assertTrue(login.isLandingPage(landing))
        assertFalse(login.isLandingPage("$landing?ticket=example"))

        listOf(
            "http://cas.upc.edu.cn/cas/login",
            "https://cas.upc.edu.cn:8443/cas/login",
            "https://cas.upc.edu.cn.evil.example/cas/login",
            "https://example-user@app.upc.edu.cn/site/weekschedule/index",
            "https://app.upc.edu.cn/a_upc/api/cas/login?redirect=https%3A%2F%2Fexample.org",
            "https://cas.upc.edu.cn/cas/%2E%2E/login",
            "https://cas.upc.edu.cn/cas/login?service=https%3A%2F%2Fexample.org",
            "https://app.upc.edu.cn/site/score/index",
        ).forEach { assertFalse(login.allowsNavigation(it), it) }
    }

    private fun webCookie(
        name: String = "session",
        value: String = "before",
        domain: String = "app.upc.edu.cn",
        path: String = "/",
        expires: Long = Long.MAX_VALUE,
    ) = TimetableWebCookie(name, value, domain, path, expires)

    private companion object {
        const val landing = "https://app.upc.edu.cn/site/weekschedule/index"
        const val indexPath = "/timetable/wap/default/get-index"
        const val weekPath = "/timetable/wap/default/get-datatmp"
    }
}
