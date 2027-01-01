package com.inkblot.notes

import com.google.gson.JsonArray
import com.google.gson.JsonObject
import com.google.gson.JsonParser
import java.time.LocalDate
import org.junit.Assert.*
import org.junit.Test
import uniffi.inkcore.applyDelta
import uniffi.inkcore.makeDelta

class SmartFolderTest {
    private val first = SmartFolder(uuid(), "업무", "#업무", emptyList(), false)
    private val date = LocalDate.now()

    @Test fun requiresNameAndRealFilter() {
        assertFalse(first.copy(name = "  ").valid)
        assertFalse(first.copy(query = "  ").valid)
        assertFalse(first.copy(conditions = listOf("unknown")).valid)
        for (condition in smartConditions) {
            val rule = first.copy(query = "", conditions = listOf(condition), any = true)
            assertTrue(rule.valid)
            assertEquals(rule, SmartFolder(rule.json()))
        }
    }

    @Test fun assignedTagsBodyAndAttachments() {
        val item = note(uuid(), "회의 #Work").apply {
            add("assignedTags", JsonArray().apply { add("업무") })
            getAsJsonArray("attachments").add(JsonObject().apply {
                addProperty("name", "자료.png")
                addProperty("recognized", "도면")
                add("strokes", JsonArray())
            })
        }
        val n = SmartNote(item, date)
        assertTrue(first.copy(query = "#업무 #work 도면 자료 회의", conditions = listOf("첨부 파일", "스케치", "태그")).matches(n))
        assertFalse(first.copy(query = "#업").matches(n))
        assertFalse(first.copy(query = "#work", conditions = listOf("고정됨")).matches(n))
        assertTrue(first.copy(query = "#work", conditions = listOf("고정됨"), any = true).matches(n))
        item.addProperty("deleted", now())
        assertFalse(first.matches(SmartNote(item, date)))
    }

    @Test fun documentAndDates() {
        val item = note(uuid(), "- [ ] 할 일\n- [x] 마침\n| A | B |\n| --- | --- |\n| 1 | 2 |")
        val conditions = listOf("미완료 항목", "완료 항목", "표", "오늘 수정")
        assertTrue(first.copy(query = "", conditions = conditions).matches(SmartNote(item, date)))
        val later = SmartNote(item, date.plusDays(7))
        assertFalse(later.accepts("지난 7일 수정"))
        assertTrue(later.accepts("지난 30일 수정"))
        assertFalse(SmartNote(item, date.plusDays(30)).accepts("지난 30일 수정"))
    }

    @Test fun deltaAndLegacyMembership() {
        val db = library()
        val parent = db.folders.first().id
        val old = folder("기존").apply { addProperty("parent", parent) }
        db.getAsJsonArray("folders").add(old)
        val hit = note(old.id, "#업무")
        db.getAsJsonArray("notes").add(hit)
        db.getAsJsonArray("notes").add(note(parent, "#업무용"))
        val after = db.deepCopy()
        after.getAsJsonArray("smart").add(first.json())
        val patch = makeDelta(after.toString(), db.toString())
        val reopened = JsonParser.parseString(applyDelta(patch, db.toString())).asJsonObject.checked()
        assertEquals(db.folders, reopened.folders)
        assertEquals(db.notes, reopened.notes)
        assertEquals(setOf(hit.id), reopened.smartMembership(date)[first.id])
    }
}
