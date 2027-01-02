package com.inkblot.notes

import com.google.gson.JsonArray
import com.google.gson.JsonObject
import com.google.gson.JsonParser
import org.junit.Assert.*
import org.junit.Test
import uniffi.inkcore.*

class FolderTest {
    @Test fun inSelectedFolder() {
        val db = library()
        val home = db.folders.first().id
        val parent = folder("업무").apply { add("defaultTags", JsonArray().apply { add("업무") }) }
        val child = folder("오늘").apply { addProperty("parent", parent.id) }
        db.getAsJsonArray("folders").apply { add(parent); add(child) }
        assertEquals(home, db.newNoteIn("").text("folder"))
        assertEquals(parent.id, db.newNoteIn(parent.id).text("folder"))
        val draft = db.newNoteIn(child.id)
        assertEquals(child.id, draft.text("folder"))
        assertEquals("업무", draft["assignedTags"].asJsonArray[0].asString)
        assertThrows(Failure::class.java) { db.newNoteIn(uuid()) }
    }

    @Test fun keepsNamesAndOriginalNotes() {
        val db = library()
        val home = db.folders.first().id
        val id = uuid()
        val original = note(home, "원본 #업무")
        db.getAsJsonArray("notes").add(original)
        db.getAsJsonArray("smart").add(JsonObject().apply {
            addProperty("id", id); addProperty("name", "업무"); addProperty("query", "#업무")
        })
        val moved = db.checked().checked()
        assertEquals(listOf(home, id), moved.folders.map { it.id })
        assertEquals(0, moved.getAsJsonArray("smart").size())
        assertEquals(original, moved.notes.single())
        val next = moved.deepCopy()
        next.getAsJsonArray("notes").add(next.newNoteIn(id))
        val patch = makeDelta(next.toString(), moved.toString())
        val restored = JsonParser.parseString(applyDelta(patch, moved.toString())).asJsonObject.checked()
        assertEquals(listOf(home, id), restored.notes.map { it.text("folder") })
    }
}
