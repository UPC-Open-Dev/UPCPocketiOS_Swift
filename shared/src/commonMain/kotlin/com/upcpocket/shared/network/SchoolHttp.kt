package com.upcpocket.shared.network

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail
import io.ktor.client.HttpClient
import io.ktor.client.HttpClientConfig
import io.ktor.client.network.sockets.ConnectTimeoutException
import io.ktor.client.network.sockets.SocketTimeoutException
import io.ktor.client.plugins.HttpRequestTimeoutException
import io.ktor.client.plugins.HttpTimeout
import io.ktor.client.request.forms.FormDataContent
import io.ktor.client.request.header
import io.ktor.client.request.prepareRequest
import io.ktor.client.request.setBody
import io.ktor.client.statement.bodyAsChannel
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpMethod
import io.ktor.http.Parameters
import io.ktor.utils.io.readRemaining
import kotlinx.io.IOException
import kotlinx.io.readByteArray
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject

internal fun HttpClientConfig<*>.configureSchoolHttp() {
    followRedirects = false
    expectSuccess = false
    install(HttpTimeout) {
        requestTimeoutMillis = 20_000
    }
}

internal expect fun platformHttpClient(): HttpClient

internal class SchoolHttp(
    private val client: HttpClient,
    private val allows: (SchoolEndpoint) -> Boolean = { true },
    private val onRequest: () -> Unit = {},
) {
    suspend fun request(
        endpoint: SchoolEndpoint,
        form: Parameters? = null,
        cookieHeader: String? = null,
    ): SchoolResponse = try {
        if (!allows(endpoint)) fail(PocketError.CAMPUS_ACCESS_DISABLED)
        client.prepareRequest("$APP_ORIGIN${endpoint.path}") {
            method = if (form == null) HttpMethod.Get else HttpMethod.Post
            header(HttpHeaders.Accept, "application/json")
            header(HttpHeaders.CacheControl, "no-store")
            if (endpoint.requiresSession) {
                header("X-Requested-With", "XMLHttpRequest")
                header(HttpHeaders.Referrer, "$APP_ORIGIN$TIMETABLE_PAGE")
                header(HttpHeaders.Cookie, cookieHeader ?: fail(PocketError.AUTH_REQUIRED))
            }
            if (form != null) setBody(FormDataContent(form))
        }.also { onRequest() }.execute { response ->
            val status = response.status.value
            val redirect = response.headers[HttpHeaders.Location]
            val loginRedirect = status in 300..399 && redirect != null &&
                (parseLoginUrl(redirect)?.isTimetableLoginNavigation() == true ||
                    redirect == TIMETABLE_CALLBACK || redirect.startsWith("$TIMETABLE_CALLBACK?"))
            if (endpoint.requiresSession && (status == 401 || status == 403 || loginRedirect)) {
                fail(PocketError.AUTH_REQUIRED)
            }
            if (status != 200) fail(PocketError.UPSTREAM)
            if ((response.headers[HttpHeaders.ContentLength]?.toLongOrNull() ?: 0) > MAX_RESPONSE_BYTES) {
                fail(PocketError.RESPONSE_TOO_LARGE)
            }
            val bytes = response.bodyAsChannel().readRemaining(MAX_RESPONSE_BYTES + 1).use { it.readByteArray() }
            if (bytes.size > MAX_RESPONSE_BYTES) fail(PocketError.RESPONSE_TOO_LARGE)
            val body = decode(bytes)
            if (endpoint.requiresSession && looksLikeLogin(body)) fail(PocketError.AUTH_REQUIRED)
            SchoolResponse(parseObject(body), response.headers.getAll(HttpHeaders.SetCookie).orEmpty())
        }
    } catch (_: HttpRequestTimeoutException) {
        fail(PocketError.TIMEOUT)
    } catch (_: ConnectTimeoutException) {
        fail(PocketError.TIMEOUT)
    } catch (_: SocketTimeoutException) {
        fail(PocketError.TIMEOUT)
    } catch (_: IOException) {
        fail(PocketError.NETWORK)
    }

    private fun decode(bytes: ByteArray): String = try {
        bytes.decodeToString(throwOnInvalidSequence = true).trimStart('\uFEFF', '\u200B').trim()
    } catch (_: CharacterCodingException) {
        protocolError()
    }

    private fun parseObject(body: String): JsonObject = try {
        Json.parseToJsonElement(body) as? JsonObject ?: protocolError()
    } catch (_: SerializationException) {
        protocolError()
    }

    private fun looksLikeLogin(body: String): Boolean {
        if (!body.startsWith('<')) return false
        val prefix = body.take(8192)
        return prefix.contains("$CAS_HOST/cas/login", ignoreCase = true) || passwordField.containsMatchIn(prefix)
    }

    private companion object {
        const val MAX_RESPONSE_BYTES = 2L * 1024 * 1024
        val passwordField = Regex("<input\\b[^>]*type\\s*=\\s*['\"]password['\"]", RegexOption.IGNORE_CASE)
    }
}

internal class SchoolResponse(val document: JsonObject, val setCookies: List<String>)
