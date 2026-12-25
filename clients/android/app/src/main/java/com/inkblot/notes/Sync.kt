package com.inkblot.notes

import com.google.gson.JsonObject
import com.google.gson.JsonParser
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URI

data class Snapshot(val library: JsonObject, val tag: String)

class Sync(private val endpoint: String, private val token: String) {
    init {
        val uri = runCatching { URI(endpoint) }.getOrNull() ?: error("서버 주소를 확인하세요.")
        require(uri.host != null && uri.userInfo == null && uri.query == null && uri.fragment == null &&
            (uri.scheme == "https" || (uri.scheme == "http" && uri.host == "127.0.0.1"))) {
            "HTTPS 서버 주소를 입력하세요."
        }
        require(token.length >= 32 && token.all { it.code in 33..126 }) { "토큰을 확인하세요." }
    }

    private fun connection(path: String, authenticated: Boolean = true): HttpURLConnection =
        (URI("$endpoint/v1/$path").toURL().openConnection() as HttpURLConnection).apply {
            instanceFollowRedirects = false
            useCaches = false
            connectTimeout = 10000
            readTimeout = 45000
            if (authenticated) setRequestProperty("Authorization", "Bearer $token")
        }

    private fun HttpURLConnection.tag() = getHeaderField("ETag") ?: throw IOException("ETag 누락")

    fun testConnection() {
        fun head(authenticated: Boolean): Int {
            val conn = connection("library", authenticated)
            try {
                conn.requestMethod = "HEAD"
                conn.readTimeout = 10000
                val code = conn.responseCode
                if (code == 200) conn.tag()
                return code
            } finally {
                conn.disconnect()
            }
        }
        when (head(true)) {
            200 -> return
            401 -> error("인증 실패 · 토큰을 확인하세요.")
            404 -> if (head(false) == 401) return
        }
        error("서버 주소를 확인하세요.")
    }

    fun download(media: Media, output: java.io.OutputStream) {
        val conn = connection(media.path)
        try {
            if (conn.responseCode != 200) throw IOException("HTTP ${conn.responseCode}")
            conn.inputStream.use { it.copyTo(output) }
        } finally {
            conn.disconnect()
        }
    }

    fun pull(base: Snapshot?): Snapshot? {
        val conn = connection("library")
        try {
            base?.let { conn.setRequestProperty("If-None-Match", it.tag) }
            when (conn.responseCode) {
                304 -> return requireNotNull(base)
                404 -> if (base == null) return null else throw IOException("서버 보관함 없음")
                200 -> {
                    val db = conn.inputStream.bufferedReader().use { JsonParser.parseReader(it) }
                    return Snapshot(db.asJsonObject.checked(), conn.tag())
                }
                else -> throw IOException("HTTP ${conn.responseCode}")
            }
        } finally {
            conn.disconnect()
        }
    }

    fun push(db: JsonObject, remote: Snapshot?): Snapshot {
        val conn = connection("library")
        try {
            conn.requestMethod = "PUT"
            conn.doOutput = true
            conn.setRequestProperty("Content-Type", "application/json")
            if (remote == null) conn.setRequestProperty("If-None-Match", "*")
            else conn.setRequestProperty("If-Match", remote.tag)
            val bytes = db.checked().toString().toByteArray()
            conn.setFixedLengthStreamingMode(bytes.size)
            conn.outputStream.use { it.write(bytes) }
            if (conn.responseCode != 204) throw IOException("HTTP ${conn.responseCode}")
            return Snapshot(db, conn.tag())
        } finally {
            conn.disconnect()
        }
    }
}
