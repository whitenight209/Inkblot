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
            db.getAsJsonArray("notes").add(note(db.folders.first().id).apply { addProperty("body", body) })
            saveLibrary(file.path, db.toString(), null)
            assertEquals(db, JsonParser.parseString(loadLibrary(file.path)))
            assertEquals(db.notes.map { it.id }, searchNotes(file.path, "회의록"))
            assertEquals(body, documentMarkdown(markdownDocument(body)))
            assertEquals(db, JsonParser.parseString(decodeWire(encodeWire(db.toString()))))
            assertTrue(markdownDocument(body).contains("\"type\":\"table\""))
            val value = TextFieldValue("").table()
            assertEquals(2, value.grid()?.cells?.size)
        } finally { file.delete() }
    }
}
