package com.upcpocket.shared.network

import io.ktor.client.HttpClient
import io.ktor.client.engine.cio.CIO

internal actual fun platformHttpClient(): HttpClient = HttpClient(CIO) {
    configureSchoolHttp()
    engine {
        endpoint.connectAttempts = 1
    }
}
