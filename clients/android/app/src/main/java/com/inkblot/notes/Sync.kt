package com.inkblot.notes

import com.google.gson.JsonObject
import com.google.gson.JsonParser
import java.io.File
import java.io.IOException
import java.util.UUID
import uniffi.inkcore.*

data class Snapshot(val library: JsonObject, val tag: String)

// Call on Dispatchers.IO. Rust owns HTTPS, ETags, deltas and legacy fallback.
class Sync(private val endpoint: String, private val token: String) {
    init {
        require(validServer(endpoint, token)) { "HTTPS 주소와 토큰을 확인하세요." }
    }

    private inline fun <T> request(work: () -> T): T = try {
        work()
    } catch (e: Failure.Http) {
        throw IOException("HTTP ${e.status}")
    }

    fun testConnection() {
        try { request { probeServer(endpoint, token) } }
        catch (e: IOException) {
            if (e.message == "HTTP 401") error("인증 실패 · 토큰을 확인하세요.")
            throw e
        }
    }

    fun download(media: Media, cache: File, output: java.io.OutputStream) {
        val temporary = File(cache, UUID.randomUUID().toString())
        try {
            request { transferMedia(endpoint, token, media.path, temporary.path, false) }
            temporary.inputStream().use { it.copyTo(output) }
        } finally { temporary.delete() }
    }

    fun pull(base: Snapshot?): Snapshot? = request {
        val reply = pullNotes(endpoint, token, base?.tag, base?.library?.toString())
        when (reply.status.toInt()) {
            304 -> requireNotNull(base)
            404 -> null
            else -> Snapshot(JsonParser.parseString(reply.data).asJsonObject.checked(), reply.etag)
        }
    }

    fun push(db: JsonObject, remote: Snapshot?): Snapshot = request {
        val tag = pushNotes(endpoint, token, db.checked().toString(), remote?.tag, remote?.library?.toString())
        Snapshot(db, tag)
    }
}
