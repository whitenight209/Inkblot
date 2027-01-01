package com.inkblot.notes

import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import com.google.gson.JsonObject
import uniffi.inkcore.TreeFrame
import java.net.URI

internal enum class LinkMode(val key: String, val label: String) {
    URL("url", "URL"), INLINE("inline", "인라인"), CARD("card", "카드")
}

internal data class WebLink(val from: Int, val to: Int, val href: String, val mode: LinkMode, val table: Boolean) {
    val uri = URI(href)
    val domain = uri.host ?: uri.authority
    val video = youtube(uri)
    val fallback = if (video != null) "YouTube" else uri.path.orEmpty().trimEnd('/').substringAfterLast('/').ifBlank { domain }

    fun spec(display: LinkMode, title: String? = null) = JsonObject().apply {
        addProperty("href", href)
        addProperty("display", display.key)
        if (title != null) addProperty("title", title)
    }.toString()
}

internal fun webUri(text: String): URI? {
    if (!text.startsWith("https://", true) && !text.startsWith("http://", true)) return null
    if (text.any { it.isWhitespace() || it.isISOControl() }) return null
    val uri = runCatching { URI(text) }.getOrNull() ?: return null
    val authority = uri.authority ?: return null
    if (authority.isBlank() || authority.any { it in "@/\\?#" || it.isWhitespace() }) return null
    if (uri.host == null && runCatching { java.net.IDN.toASCII(authority, java.net.IDN.USE_STD3_ASCII_RULES) }.isFailure) return null
    return uri
}

internal data class Video(val id: String, val start: Int?) {
    val embed get() = "https://www.youtube-nocookie.com/embed/$id?autoplay=1&playsinline=1" +
        (start?.let { "&start=$it" } ?: "")
}

private val time = Regex("""(?:(\d{1,4})h)?(?:(\d{1,6})m)?(?:(\d{1,8})s?)?""")
private val videoId = Regex("[A-Za-z0-9_-]{11}")
internal fun youtube(uri: URI): Video? {
    val parts = uri.path.orEmpty().trim('/').split('/')
    val args = uri.rawQuery.orEmpty().split('&')
    val id = when (uri.host?.lowercase()) {
        "youtu.be", "www.youtu.be" -> parts.first()
        "youtube.com", "m.youtube.com", "www.youtube.com", "music.youtube.com",
        "youtube-nocookie.com", "www.youtube-nocookie.com" -> when (parts.first()) {
            "watch" -> args.firstOrNull { it.startsWith("v=") }?.drop(2)
            "live", "shorts", "embed" -> parts.getOrNull(1)
            else -> null
        }
        else -> null
    } ?: return null
    if (!videoId.matches(id)) return null
    val t = args.firstOrNull { it.startsWith("t=") || it.startsWith("start=") }?.substringAfter('=')
    val start = t?.takeIf { it.isNotEmpty() }?.let(time::matchEntire)?.groupValues?.let {
        (it[1].toIntOrNull() ?: 0) * 3600 + (it[2].toIntOrNull() ?: 0) * 60 + (it[3].toIntOrNull() ?: 0)
    }
    return Video(id, start)
}

internal fun TreeFrame.webLinks(): List<WebLink> {
    val tables = runs.filter { it.style == "table" }
    return runs.mapNotNull { run ->
        val mode = when (run.style) {
            "link" -> LinkMode.URL
            "linkInline" -> LinkMode.INLINE
            "linkCard" -> LinkMode.CARD
            else -> return@mapNotNull null
        }
        if (webUri(run.value) == null) return@mapNotNull null
        WebLink(run.start.toInt(), run.end.toInt(), run.value, mode,
            tables.any { run.start >= it.start && run.end <= it.end })
    }
}

// Match only a single committed insertion at the previous UTF-16 selection.
// This also handles IME clipboard suggestions, which skip the system paste menu.
internal fun TreeFrame.pastedLink(previous: TextFieldValue, input: TextFieldValue): WebLink? {
    if (input.composition != null || !input.selection.collapsed || previous.text != text) return null
    val from = previous.selection.min
    val to = previous.selection.max
    val end = input.selection.end
    if (end - from < 8 || input.text.length - end != text.length - to ||
        !text.regionMatches(0, input.text, 0, from) || !text.regionMatches(to, input.text, end, text.length - to)) return null
    val href = input.text.substring(from, end)
    webUri(href) ?: return null
    val containers = runs.filter { it.start.toInt() <= from && it.end.toInt() >= to }
    if (containers.any { it.style == "codeBlock" || it.style == "code" }) return null
    val table = containers.any { it.style == "table" }
    val card = !table && from == to && containers.any { it.style == "paragraph" && it.start == it.end }
    return WebLink(from, to, href, if (card) LinkMode.CARD else LinkMode.INLINE, table)
}

internal fun copyLinks(text: String, selection: TextRange, links: List<WebLink>): String {
    val result = StringBuilder(text.substring(selection.min, selection.max))
    for (link in links.asReversed()) {
        if (link.mode != LinkMode.URL && link.from >= selection.min && link.to <= selection.max) {
            result.replace(link.from - selection.min, link.to - selection.min, link.href)
        }
    }
    return result.toString()
}
