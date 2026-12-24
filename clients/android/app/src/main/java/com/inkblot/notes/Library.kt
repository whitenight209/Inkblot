package com.inkblot.notes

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

fun folder(name: String) = JsonObject().apply {
    addProperty("id", uuid())
    addProperty("name", name)
}

fun library() = JsonObject().apply {
    addProperty("version", 1)
    add("folders", JsonArray().apply { add(folder("메모")) })
    add("notes", JsonArray())
    add("smart", JsonArray())
}

fun note(parent: String) = JsonObject().apply {
    addProperty("id", uuid())
    addProperty("folder", parent)
    addProperty("body", "")
    addProperty("created", now())
    addProperty("updated", now())
    addProperty("pinned", false)
    addProperty("publication", "draft")
    add("attachments", JsonArray())
}

fun JsonObject.checked(): JsonObject {
    require(get("version").asInt == 1)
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
        require(n.text("folder") in parents && n.get("body").asJsonPrimitive.isString)
        require(n.get("updated").asDouble.isFinite() && n.get("created").asDouble.isFinite())
        require(n.get("attachments").isJsonArray && n.get("pinned").asJsonPrimitive.isBoolean)
    }
    return this
}

// Android adds folders but leaves folder metadata, smart rules and unknown fields intact.
fun merge(local: JsonObject, remote: JsonObject, base: JsonObject?): JsonObject {
    if (remote == base) return local
    val result = remote.deepCopy()
    val home = remote.folders.first().id
    val oldHome = local.folders.first().id
    require(base == null || home == oldHome) { "서버 보관함이 바뀌었습니다." }
    val known = (remote.folders + base?.folders.orEmpty()).map { it.id }.toSet()
    local.folders.drop(1).filter { it.id !in known }.forEach {
        result.getAsJsonArray("folders").add(it)
    }
    val folders = result.folders.map { it.id }.toSet()
    val previous = base?.notes.orEmpty().associateBy { it.id }
    val theirs = remote.notes.associateBy { it.id }
    val combined = result.notes.associateBy { it.id }.toMutableMap()
    for (item in local.notes) {
        val before = previous[item.id]
        if (item == before) continue // Also propagates permanent deletions from macOS.
        val edit = item.deepCopy()
        if (edit.text("folder") == oldHome || edit.text("folder") !in folders) {
            edit.addProperty("folder", home)
        }
        val other = theirs[item.id]
        if (other == edit) continue
        if (other != null && other != before) {
            edit.addProperty("id", uuid())
            edit.addProperty("body", "충돌 사본\n" + edit.text("body"))
        }
        combined[edit.id] = edit
    }
    result.add("notes", JsonArray().apply { combined.values.forEach { add(it) } })
    return result.checked()
}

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
