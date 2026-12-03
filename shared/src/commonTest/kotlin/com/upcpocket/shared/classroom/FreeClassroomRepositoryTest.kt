package com.upcpocket.shared.classroom

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.testClock
import com.upcpocket.shared.withSchoolMock
import io.ktor.client.engine.mock.respond
import io.ktor.http.ContentType
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpMethod
import io.ktor.http.content.OutgoingContent
import io.ktor.http.headersOf
import io.ktor.http.parseQueryString
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class FreeClassroomRepositoryTest {
    private val query = FreeClassroomQuery(Campus.GUZHENKOU, "2026-09-07", "示例楼", listOf(13, 1, 1))

    @Test
    fun publicFormAndIntersectionFollowTheSchoolProtocol() = runTest {
        withSchoolMock(handler = { request ->
            assertEquals(HttpMethod.Post, request.method)
            assertEquals("https://app.upc.edu.cn/freeclass/wap/default/search-all", request.url.toString())
            assertNull(request.headers[HttpHeaders.Cookie])
            val body = request.body as OutgoingContent.ByteArrayContent
            assertEquals(ContentType.Application.FormUrlEncoded, body.contentType?.withoutParameters())
            val form = parseQueryString(body.bytes().decodeToString())
            assertEquals("古镇口校区", form["xq"])
            assertEquals("2026-09-07", form["date"])
            assertEquals("示例楼", form["lh"])
            assertEquals(listOf("1", "13"), form.getAll("jc[]"))
            respond(classrooms)
        }) { http ->
            val result = assertNotNull(FreeClassroomRepository(http, testClock).query(query).value)
            assertEquals(listOf("全部", "示例楼"), result.buildings)
            assertEquals(2, result.rooms.size)
            assertEquals(listOf("demo-101"), result.availableRooms.map(Classroom::code))
            assertEquals(48, result.availableRooms.single().capacity)
            assertEquals(listOf(1, 13), result.query.periods)
        }
    }

    @Test
    fun missingFreeListAndInconsistentBuildingsAreErrorsAndValidEmptyIsSuccess() = runTest {
        var reply = classrooms.replace("\"js\":$free,", "")
        withSchoolMock(handler = { respond(reply) }) { http ->
            val repo = FreeClassroomRepository(http, testClock)
            assertEquals(PocketError.PROTOCOL, repo.query(query).error)
            reply = classrooms.replace("\"js\":$free,", "\"js\":{\"其他楼\":[{\"code\":\"demo-101\"}]},")
            assertEquals(PocketError.PROTOCOL, repo.query(query).error)
            reply = classrooms.replace(free, """{"示例楼":[{"code":"demo-101","jxlm":"其他楼"}]}""")
            assertEquals(PocketError.PROTOCOL, repo.query(query).error)
            reply = """{"e":0,"d":{"all":[],"js":[],"listLh":[]}}"""
            assertTrue(assertNotNull(repo.query(query).value).availableRooms.isEmpty())
        }
    }

    @Test
    fun invalidQueryIsRejectedBeforeNetworkAndLargeResponseIsBounded() = runTest {
        var calls = 0
        withSchoolMock(handler = {
            calls++
            respond("x".repeat(2 * 1024 * 1024 + 1), headers = headersOf(HttpHeaders.ContentType, "text/plain"))
        }) { http ->
            val repo = FreeClassroomRepository(http, testClock)
            assertEquals(PocketError.INVALID_INPUT, repo.query(FreeClassroomQuery(query.campus, "2026-02-30", "全部", listOf(1))).error)
            assertEquals(PocketError.INVALID_INPUT, repo.query(FreeClassroomQuery(query.campus, query.date, "全部", listOf(14))).error)
            assertEquals(0, calls)
            assertEquals(PocketError.RESPONSE_TOO_LARGE, repo.query(query).error)
            assertEquals(1, calls)
        }
    }

    private companion object {
        const val free = """{"示例楼":[{"code":"demo-101"}]}"""
        val classrooms = """{
            "e":0,
            "d": {
                "js":$free,
                "listLh":[{"id":"示例楼"}],
                "all":{"示例楼":[
                    {"code":"demo-101","name":"示例 101","jxlm":"示例楼","xqm":"古镇口校区","num":"48"},
                    {"code":"demo-102","name":"示例 102","jxlm":"示例楼","xqm":"古镇口校区","num":""}
                ]}
            }
        }"""
    }
}
