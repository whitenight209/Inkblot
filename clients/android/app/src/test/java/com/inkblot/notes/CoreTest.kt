package com.inkblot.notes

import androidx.compose.ui.text.input.TextFieldValue
import com.google.gson.JsonParser
import org.junit.Assert.*
import org.junit.Test
import uniffi.inkcore.*

class CoreTest {
    @Test fun reopenAndSync() {
        val file = java.io.File.createTempFile("ink", ".db")
        try {
            val db = library()
            val body = "# 한글 🌿\n- [ ] 회의록\n| A | B |\n| --- | --- |\n| 1 | 2 |"
            db.getAsJsonArray("notes").add(note(db.folders.first().id, body))
            saveLibrary(file.path, db.toString(), null)
            assertEquals(db, JsonParser.parseString(loadLibrary(file.path)))
            assertEquals(db.notes.map { it.id }, searchNotes(file.path, "회의록"))
            assertEquals(body, documentMarkdown(markdownDocument(body)))
            assertFalse(db.notes.first().has("body"))
            assertTrue(markdownDocument(body).contains("\"type\":\"table\""))
            TreeEditor(db.notes.first().document).use { editor ->
                val first = editor.snapshot()
                assertTrue(first.text.startsWith("한글"))
                val styled = editor.command("bold", 0u, 2u, "")
                assertTrue(styled.document.contains("bold"))
                assertEquals(first.document, editor.command("undo", 0u, 0u, "").document)
            }
        } finally { file.delete() }
    }
}

class BatchTest {
    @Test fun moveDeleteAndRestore() {
        var db = library()
        val home = db.folders.first().id
        val nested = folder("하위").apply { addProperty("parent", home) }
        db.getAsJsonArray("folders").add(nested)
        repeat(3) { db.getAsJsonArray("notes").add(note(home, "메모 $it")) }
        val ids = db.notes.take(2).map { it.id }
        fun apply(trash: Boolean, target: String?) {
            db = JsonParser.parseString(editSelection(db.toString(), ids, trash, target)).asJsonObject.checked()
        }
        apply(false, nested.id)
        assertEquals(listOf(nested.id, nested.id, home), db.notes.map { it.text("folder") })
        apply(false, null)
        assertEquals(2, db.notes.count { it.deleted })
        apply(true, home)
        assertFalse(db.notes.any { it.deleted || it.text("folder") != home })
        apply(false, null)
        apply(true, null)
        assertEquals("메모 2", db.notes.single().plain)
    }
}
