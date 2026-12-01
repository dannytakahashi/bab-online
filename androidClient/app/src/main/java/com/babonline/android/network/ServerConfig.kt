package com.babonline.android.network

import com.babonline.android.BuildConfig

object ServerConfig {
    const val PRODUCTION_URL = "https://babonline.io"

    @Volatile
    var overrideUrl: String? = null

    val baseUrl: String
        get() = overrideUrl?.takeIf { BuildConfig.DEBUG && it.isNotBlank() } ?: PRODUCTION_URL

    val userAgent: String
        get() = "BABOnlineAndroid/${BuildConfig.VERSION_NAME} (build ${BuildConfig.VERSION_CODE})"
}
