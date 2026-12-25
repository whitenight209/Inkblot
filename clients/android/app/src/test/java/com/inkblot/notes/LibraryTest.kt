package com.inkblot.notes

import com.google.gson.JsonObject
import org.junit.Assert.*
import org.junit.Test

class LibraryTest {
    private val original = library().apply {
        getAsJsonArray("notes").add(note(folders.first().id, "한글 메모").apply {
            addProperty("futureKey", "preserve")
            getAsJsonArray("attachments").add(JsonObject().apply {
                addProperty("id", uuid())
                addProperty("name", "글자")
                addProperty("data", "AQI=")
                addProperty("recognized", "OCR")
            })
        })
    }

    @Test fun joinsFreshLibraryWithoutDuplicatingHome() {
        val remote = library()
        val result = merge(original, remote, null)
        assertEquals(remote.folders, result.folders)
        assertEquals(remote.folders.first().id, result.notes.first().text("folder"))
        assertEquals("preserve", result.notes.first().text("futureKey"))
        assertEquals(original.notes.first()["attachments"], result.notes.first()["attachments"])
    }

    @Test fun simultaneousEditsPreserveBothAndRetryIsStable() {
        val local = original.deepCopy()
        val remote = original.deepCopy()
        local.notes.first().add("document", note(original.folders.first().id, "Android")["document"])
        remote.notes.first().add("document", note(original.folders.first().id, "Mac")["document"])
        val merged = merge(local, remote, original)
        assertEquals(listOf("Mac", "충돌 사본\nAndroid"), merged.notes.map { it.plain })
        assertEquals(2, merged.notes.map { it.id }.distinct().size)
        assertEquals(merged, merge(merged, remote, remote))
    }

    @Test fun deletionPropagatesExceptWhenLocallyEdited() {
        val remote = original.deepCopy()
        remote.getAsJsonArray("notes").remove(0)
        assertTrue(merge(original, remote, original).notes.isEmpty())
        val edit = original.deepCopy()
        edit.notes.first().addProperty("pinned", true)
        assertEquals(edit.notes, merge(edit, remote, original).notes)
    }

    @Test fun macMediaUsesLocalIdsOnly() {
        val id = uuid()
        val markdown = """
            :::inkblot-block {"kind":"이미지","address":"$id","title":"사진.png"}
            ![영상](inkblot-video:$id.mov)
            :::inkblot-block {"kind":"파일","address":"../bad"}
            ![외부 링크](https://example.org/file.mp4)
        """.trimIndent()
        assertEquals(listOf("Assets/$id", "Videos/$id.mov"), mediaIn(markdown).map { it.path })
    }

    @Test fun rejectsUnsafeConnectionsAndCorruptData() {
        for (url in listOf("http://example.org", "https://user@host", "https://host/?token=a")) {
            assertThrows(IllegalArgumentException::class.java) { Sync(url, "0".repeat(32)) }
        }
        original.notes.first().addProperty("folder", uuid())
        assertThrows(IllegalArgumentException::class.java) { original.checked() }
    }
}
