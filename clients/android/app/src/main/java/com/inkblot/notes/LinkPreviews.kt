package com.inkblot.notes

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.AtomicFile
import androidx.compose.runtime.mutableStateMapOf
import com.google.gson.JsonParser
import kotlinx.coroutines.*
import okhttp3.Dns
import okhttp3.OkHttpClient
import okhttp3.Request
import org.jsoup.Jsoup
import java.io.*
import java.net.UnknownHostException
import java.security.MessageDigest
import java.util.concurrent.TimeUnit

internal data class PageInfo(val title: String?, val image: String?, val icon: String?)
internal data class Preview(val title: String?, val image: Bitmap?, val icon: Bitmap?)

internal fun pageInfo(html: String, base: String): PageInfo {
    val doc = Jsoup.parse(html, base)
    fun meta(name: String) = doc.selectFirst("meta[property=$name], meta[name=$name]")
        ?.attr("content")?.trim()?.takeIf { it.isNotEmpty() }
    fun resolve(path: String?) = path?.let { runCatching { java.net.URI(doc.baseUri()).resolve(it).toString() }.getOrNull() }
        ?.takeIf { webUri(it)?.scheme.equals("https", true) }
    val title = meta("og:title") ?: meta("twitter:title") ?: doc.title()
    val icon = doc.selectFirst("link[rel~=^(?i:apple-touch-icon|icon|shortcut icon)$]")?.attr("href")
    return PageInfo(title.replace(Regex("\\s+"), " ").trim().take(240).ifBlank { null },
        resolve(meta("og:image:secure_url") ?: meta("og:image") ?: meta("twitter:image")), resolve(icon))
}

private object WebPreviews {
    // No cookies, app credentials, cleartext redirects or local-network image requests.
    private val client by lazy {
        OkHttpClient.Builder().callTimeout(10, TimeUnit.SECONDS).followSslRedirects(false)
            .dns(object : Dns {
                override fun lookup(hostname: String) = Dns.SYSTEM.lookup(hostname).filterNot {
                    it.isLoopbackAddress || it.isSiteLocalAddress || it.isLinkLocalAddress || it.isAnyLocalAddress ||
                        it.isMulticastAddress || (it.address.size == 16 && (it.address[0].toInt() and 0xfe) == 0xfc)
                }.ifEmpty { throw UnknownHostException(hostname) }
            }).build()
    }

    private fun read(address: String, limit: Long): Pair<String, ByteArray> {
        require(webUri(address)?.scheme.equals("https", true))
        val request = Request.Builder().url(address).build()
        return client.newCall(request).execute().use { response ->
            check(response.isSuccessful)
            val source = checkNotNull(response.body).source()
            source.request(limit)
            response.request.url.toString() to source.readByteArray(minOf(source.buffer.size, limit))
        }
    }

    private fun info(link: WebLink): PageInfo {
        link.video?.let { video ->
            val endpoint = "https://www.youtube.com/oembed?format=json&url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3D" + video.id
            val data = runCatching { JsonParser.parseString(read(endpoint, 65536).second.decodeToString()).asJsonObject }.getOrNull()
            if (data != null) return PageInfo(data.text("title").take(240), data.text("thumbnail_url"), null)
        }
        val (base, bytes) = read(link.href, 768 * 1024L)
        return pageInfo(bytes.decodeToString(), base)
    }

    private fun image(address: String?, edge: Int): Bitmap? = runCatching {
        if (address == null) return null
        val bytes = read(address, 3 * 1024 * 1024L).second
        val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
        require(opts.outWidth in 1..16384 && opts.outHeight in 1..16384)
        opts.inJustDecodeBounds = false
        opts.inSampleSize = 1
        while (maxOf(opts.outWidth, opts.outHeight) / opts.inSampleSize > edge) opts.inSampleSize *= 2
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
    }.getOrNull()

    suspend fun fetch(link: WebLink): Preview? = coroutineScope {
        val metadata = info(link)
        ensureActive()
        val thumb = async { image(metadata.image, 640) }
        val icon = image(metadata.icon, 80)
        Preview(metadata.title, thumb.await(), icon).takeIf { it.image != null || it.icon != null || it.title != null }
    }
}

// Small device-only records. Each URL has one in-flight job per editor.
internal class LinkPreviews(private val cache: File, private val scope: CoroutineScope) {
    val results = mutableStateMapOf<String, Preview>()
    private val jobs = mutableMapOf<String, Job>()
    private val checked = mutableSetOf<String>()
    val loading = mutableStateMapOf<String, Boolean>()

    fun retain(links: List<WebLink>) {
        val wanted = links.filter { it.mode != LinkMode.URL }.mapTo(mutableSetOf()) { it.href }
        for (key in checked - wanted) {
            jobs.remove(key)?.cancel()
            checked.remove(key)
            results.remove(key)
            loading.remove(key)
        }
        links.filter { it.mode != LinkMode.URL }.forEach { load(it) }
    }

    fun load(link: WebLink, network: Boolean = false, refresh: Boolean = false) {
        val key = link.href
        if (!checked.add(key) && (!network || (!refresh && (results.containsKey(key) || loading[key] == true)))) return
        jobs.remove(key)?.cancel()
        loading[key] = network
        jobs[key] = scope.launch {
            val preview = withContext(Dispatchers.IO) {
                val digest = MessageDigest.getInstance("SHA-256").digest(key.toByteArray()).joinToString("") { "%02x".format(it) }
                val file = File(cache, "link-previews/$digest")
                if (!refresh) readCache(file)?.let { return@withContext it }
                if (!network) return@withContext null
                val data = runCatching { WebPreviews.fetch(link) }.getOrNull()
                ensureActive()
                if (data != null) writeCache(file, data)
                data
            }
            jobs.remove(key)
            loading.remove(key)
            if (preview != null) results[key] = preview
        }
    }

    private fun readCache(file: File) = runCatching {
        DataInputStream(file.inputStream().buffered()).use { input ->
            fun bitmap(): Bitmap? {
                val size = input.readInt()
                if (size !in 1..2_000_000) return null
                val bytes = ByteArray(size)
                input.readFully(bytes)
                return BitmapFactory.decodeByteArray(bytes, 0, size)
            }
            Preview(input.readUTF().ifEmpty { null }, bitmap(), bitmap())
        }
    }.getOrNull()

    private fun writeCache(file: File, data: Preview) = runCatching {
        val atomic = AtomicFile(file)
        val stream = atomic.startWrite()
        try {
            val output = DataOutputStream(stream)
            output.writeUTF(data.title.orEmpty())
            for (image in listOf(data.image, data.icon)) {
                val bytes = ByteArrayOutputStream()
                image?.compress(Bitmap.CompressFormat.PNG, 100, bytes)
                output.writeInt(bytes.size())
                bytes.writeTo(output)
            }
            atomic.finishWrite(stream)
        } catch (e: Exception) {
            atomic.failWrite(stream)
        }
    }
}
