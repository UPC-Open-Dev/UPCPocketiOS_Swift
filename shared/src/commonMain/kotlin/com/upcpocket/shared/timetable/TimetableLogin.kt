package com.upcpocket.shared.timetable

import com.upcpocket.shared.PocketError
import com.upcpocket.shared.fail
import com.upcpocket.shared.network.APP_HOST
import com.upcpocket.shared.network.SchoolEndpoint
import com.upcpocket.shared.network.TIMETABLE_LOGIN_URL
import com.upcpocket.shared.network.isTimetableLanding
import com.upcpocket.shared.network.isTimetableLoginNavigation
import com.upcpocket.shared.network.parseLoginUrl
import io.ktor.http.parseServerSetCookieHeader

/** An attempt belongs to the repository that created it. */
class TimetableLogin internal constructor() {
    val loginUrl: String get() = TIMETABLE_LOGIN_URL

    fun allowsNavigation(url: String): Boolean = parseLoginUrl(url)?.isTimetableLoginNavigation() == true

    fun isLandingPage(url: String): Boolean = parseLoginUrl(url)?.isTimetableLanding() == true
}

/** A cookie from the isolated school web session. Use Long.MAX_VALUE for a session cookie. */
class TimetableWebCookie(
    internal val name: String,
    internal val value: String,
    internal val domain: String,
    internal val path: String,
    internal val expiresAtEpochMillis: Long,
) {
    override fun toString(): String = "TimetableWebCookie([redacted])"
}

internal class TimetableCookies private constructor(private val cookies: List<TimetableWebCookie>) {
    fun headerFor(path: String, now: Long): String {
        val header = cookies.filter { it.expiresAtEpochMillis > now && path.matchesCookiePath(it.path) }
            .sortedByDescending { it.path.length }
            .joinToString("; ") { "${it.name}=${it.value}" }
        return header.takeIf { it.isNotEmpty() && it.length <= MAX_COOKIE_HEADER }
            ?: fail(PocketError.AUTH_REQUIRED)
    }

    fun applyResponse(setCookies: List<String>, path: String, now: Long): TimetableCookies {
        val updated = cookies.filter { it.expiresAtEpochMillis > now }
            .associateByTo(linkedMapOf()) { it.name to it.path }
        for (header in setCookies) {
            if (header.length > MAX_SET_COOKIE) continue
            val parsed = runCatching { parseServerSetCookieHeader(header) }.getOrNull() ?: continue
            val effectivePath = parsed.path?.takeIf { it.startsWith('/') } ?: path.substringBeforeLast('/')
            val expires = when (val age = parsed.maxAge) {
                null -> parsed.expires?.timestamp ?: Long.MAX_VALUE
                else -> now + age.toLong() * 1000
            }
            val cookie = TimetableWebCookie(parsed.name, parsed.value, parsed.domain ?: APP_HOST, effectivePath, expires)
            if (!cookie.isAllowed()) continue
            val key = cookie.name to cookie.path
            if (expires <= now) {
                updated.remove(key)
            } else {
                updated[key] = cookie
            }
        }
        return TimetableCookies(updated.values.toList())
    }

    companion object {
        private const val MAX_SET_COOKIE = 8192
        private const val MAX_COOKIE_HEADER = 16384
        private val cookieName = Regex("[!#$%&'*+.^_`|~0-9A-Za-z-]{1,256}")
        private val cookieValue = Regex("[\\x21\\x23-\\x2B\\x2D-\\x3A\\x3C-\\x5B\\x5D-\\x7E]{0,4096}")

        fun fromWeb(cookies: List<TimetableWebCookie>, now: Long): TimetableCookies = TimetableCookies(
            cookies.filter { it.isAllowed() && it.expiresAtEpochMillis > now }.distinctBy { it.name to it.path },
        )

        private fun TimetableWebCookie.isAllowed(): Boolean = domain.removePrefix(".").equals(APP_HOST, true) &&
            cookieName.matches(name) && cookieValue.matches(value) &&
            (SchoolEndpoint.TIMETABLE_INDEX.path.matchesCookiePath(path) ||
                SchoolEndpoint.TIMETABLE_WEEK.path.matchesCookiePath(path))

        private fun String.matchesCookiePath(cookiePath: String): Boolean = cookiePath.startsWith('/') &&
            (this == cookiePath || startsWith(if (cookiePath.endsWith('/')) cookiePath else "$cookiePath/"))
    }
}
