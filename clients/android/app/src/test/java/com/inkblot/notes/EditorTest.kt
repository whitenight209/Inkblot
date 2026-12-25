package com.inkblot.notes

import androidx.compose.ui.graphics.Color
import uniffi.inkcore.TreeEditor
import org.junit.Assert.*
import org.junit.Test
import java.time.LocalDate

class EditorTest {
    @Test fun cursorRoundTripWithTaskAndEmoji() {
        TreeEditor(note(uuid(), "- [ ] 내용 🌱").document).use { editor ->
            val frame = editor.snapshot()
            val result = projectTree(frame, Color.Blue)
            assertTrue(result.text.text.contains("☐"))
            val offsets = result.offsetMapping
            for (i in 0..frame.text.length) {
                assertEquals(i, offsets.transformedToOriginal(offsets.originalToTransformed(i)))
            }
        }
    }

    @Test fun dateSectionsUseLocalCalendarAndPinning() {
        val item = note(uuid())
        val today = LocalDate.now()
        assertEquals("오늘", section(item, today))
        assertEquals("어제", section(item, today.plusDays(1)))
        assertEquals("지난 7일", section(item, today.plusDays(7)))
        assertEquals("지난 30일", section(item, today.plusDays(8)))
        item.addProperty("pinned", true)
        assertEquals("고정됨", section(item, today.plusDays(60)))
        item.addProperty("deleted", now())
        assertEquals("오늘", section(item, today))
    }
}
