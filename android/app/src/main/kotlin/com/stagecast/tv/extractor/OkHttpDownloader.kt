package com.stagecast.tv.extractor

import okhttp3.Headers
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.OkHttpClient
import okhttp3.RequestBody.Companion.toRequestBody
import org.schabi.newpipe.extractor.downloader.Downloader
import org.schabi.newpipe.extractor.downloader.Request
import org.schabi.newpipe.extractor.downloader.Response
import org.schabi.newpipe.extractor.exceptions.ReCaptchaException
import java.io.IOException
import java.util.concurrent.TimeUnit

/**
 * OkHttp-backed [Downloader] implementation for NewPipeExtractor.
 */
class OkHttpDownloader private constructor(
    private val client: OkHttpClient,
) : Downloader() {

    companion object {
        private const val DEFAULT_USER_AGENT =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0"

        val instance: OkHttpDownloader by lazy {
            val client = OkHttpClient.Builder()
                .connectTimeout(15, TimeUnit.SECONDS)
                .readTimeout(20, TimeUnit.SECONDS)
                .followRedirects(true)
                .followSslRedirects(true)
                .build()
            OkHttpDownloader(client)
        }
    }

    @Throws(IOException::class, ReCaptchaException::class)
    override fun execute(request: Request): Response {
        val httpMethod = request.httpMethod()
        val url = request.url()
        val headers = request.headers()
        val dataToSend = request.dataToSend()

        val headerBuilder = Headers.Builder()
        var hasUserAgent = false
        var contentType: String? = null

        for ((headerName, headerValues) in headers) {
            if (headerName.equals("User-Agent", ignoreCase = true)) {
                hasUserAgent = true
            }
            if (headerName.equals("Content-Type", ignoreCase = true)) {
                contentType = headerValues.firstOrNull()
            }
            for (headerValue in headerValues) {
                headerBuilder.add(headerName, headerValue)
            }
        }

        if (!hasUserAgent) {
            headerBuilder.add("User-Agent", DEFAULT_USER_AGENT)
        }

        val requestBody = when {
            dataToSend != null -> dataToSend.toRequestBody(contentType?.toMediaTypeOrNull())
            httpMethod.equals("POST", ignoreCase = true) ||
                httpMethod.equals("PUT", ignoreCase = true) ||
                httpMethod.equals("PATCH", ignoreCase = true) -> {
                ByteArray(0).toRequestBody(contentType?.toMediaTypeOrNull())
            }
            else -> null
        }

        val okRequest = okhttp3.Request.Builder()
            .url(url)
            .headers(headerBuilder.build())
            .method(httpMethod, requestBody)
            .build()

        client.newCall(okRequest).execute().use { response ->
            if (response.code == 429) {
                throw ReCaptchaException("YouTube requested a reCaptcha check (HTTP 429).", url)
            }

            val bodyString = response.body?.string().orEmpty()
            val latestUrl = response.request.url.toString()
            return Response(
                response.code,
                response.message,
                response.headers.toMultimap(),
                bodyString,
                latestUrl,
            )
        }
    }
}
