package com.inkblot.notes

import com.google.gson.JsonParser
import com.google.gson.JsonArray
import com.google.gson.JsonObject
import java.util.UUID

fun uuid() = UUID.randomUUID().toString().uppercase()
const val APPLE_EPOCH = 978307200L
fun now() = System.currentTimeMillis() / 1000.0 - APPLE_EPOCH
fun JsonObject.text(key: String) = get(key)?.takeUnless { it.isJsonNull }?.asString.orEmpty()
val JsonObject.id get() = text("id")
val JsonObject.notes get() = getAsJsonArray("notes").map { it.asJsonObject }
val JsonObject.folders get() = getAsJsonArray("folders").map { it.asJsonObject }
val JsonObject.deleted get() = text("deleted").isNotEmpty()
val JsonObject.published get() = text("publication") == "published"

fun folder(name: String) = JsonParser.parseString(uniffi.inkcore.createFolder(name, null)).asJsonObject

fun library() = JsonObject().apply {
    addProperty("version", 2)
    add("folders", JsonArray().apply { add(folder("메모")) })
    add("notes", JsonArray())
    add("smart", JsonArray())
}

fun note(parent: String, body: String = "") =
    JsonParser.parseString(uniffi.inkcore.createNote(parent, body)).asJsonObject

val JsonObject.document get() = getAsJsonObject("document").toString()
val JsonObject.plain get() = uniffi.inkcore.documentText(document)

fun JsonObject.checked(): JsonObject {
    require(get("version").asInt == 2)
    val ids = mutableSetOf<String>()
    val parents = folders.associate { it.id to it.text("parent") }
    require(folders.first().text("parent").isEmpty())
    for (item in folders + notes + getAsJsonArray("smart").map { it.asJsonObject }) {
        require(ids.add(UUID.fromString(item.id).toString()))
    }
    for (f in folders) {
        val seen = mutableSetOf<String>()
        var cursor = f.id
        while (cursor.isNotEmpty()) {
            require(seen.add(cursor))
            cursor = parents.getValue(cursor)
        }
    }
    for (n in notes) {
        require(n.text("folder") in parents && !n.has("body") && n.getAsJsonObject("document").text("type") == "doc")
        require(n.get("updated").asDouble.isFinite() && n.get("created").asDouble.isFinite())
        require(n.get("attachments").isJsonArray && n.get("pinned").asJsonPrimitive.isBoolean)
    }
    return this
}

fun merge(local: JsonObject, remote: JsonObject, base: JsonObject?): JsonObject =
    com.google.gson.JsonParser.parseString(uniffi.inkcore.mergeLibrary(
        local.toString(), remote.toString(), base?.toString())).asJsonObject.checked()

// Only resolve local Inkblot media IDs. Never follow a URL found in Markdown.
data class Media(val name: String, val path: String)

private val video = Regex("""!\[(.*?)\]\(inkblot-video:([a-fA-F0-9-]{36})\.(mov|mp4|m4v)\)""")

fun mediaIn(body: String): List<Media> = body.lineSequence().mapNotNull { line ->
    val match = video.matchEntire(line)
    if (match != null) {
        val (title, id, ext) = match.destructured
        if (!validId(id)) return@mapNotNull null
        Media(title.takeIf { it.endsWith(".$ext") } ?: "$id.$ext", "Videos/$id.$ext")
    } else if (line.startsWith(":::inkblot-block ")) {
        runCatching {
            val block = com.google.gson.JsonParser.parseString(line.substringAfter(' ')).asJsonObject
            val id = block.text("address")
            if (block.text("kind") in setOf("파일", "이미지") && validId(id)) {
                Media(block.text("title").ifBlank { id }, "Assets/$id")
            } else null
        }.getOrNull()
    } else null
}.distinctBy { it.path }.toList()

private fun validId(id: String) = runCatching {
    UUID.fromString(id).toString().equals(id, ignoreCase = true)
}.getOrDefault(false)
