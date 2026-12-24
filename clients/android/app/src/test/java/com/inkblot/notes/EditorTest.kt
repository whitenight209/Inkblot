package com.inkblot.notes

import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import org.junit.Assert.*
import org.junit.Test
import java.time.LocalDate

class EditorTest {
    @Test fun projectionKeepsEveryVisibleCursorBoundary() {
        val source = "# 제목 🌱\n**굵게**와 <u>밑줄</u>\n- [ ] 할 일\n- [x] 완료"
        val result = displayText(source)
        assertEquals("제목 🌱\n굵게와 밑줄\n○ 할 일\n☑ 완료", result.text.text)
        val map = result.offsetMapping
        for (i in 0..result.text.length) {
            assertEquals(i, map.originalToTransformed(map.transformedToOriginal(i)))
        }
        assertEquals("제목\r\n다음", displayText("# 제목\r\n**다음**").text.text)
    }

    @Test fun fencedMarkdownIsLiteral() {
        val raw = "```\n# 제목\n**원문**\n```"
        assertEquals(raw, displayText(raw).text.text)
    }

    @Test fun blockActionsAndListContinuation() {
        val value = TextFieldValue("가\n내용", TextRange(4))
        val task = value.block("- [ ] ")
        assertEquals("가\n- [ ] 내용", task.text)
        val done = task.block("- [ ] ")
        assertEquals("가\n- [x] 내용", done.text)
        val next = TextFieldValue(done.text + "\n", TextRange(done.text.length + 1))
        val continued = continueList(done, next)
        assertEquals(done.text + "\n- [ ] ", continued.text)
        assertEquals("가\n## 내용", task.block("## ").text)
        assertEquals(done.text + "\n", continueList(continued,
            TextFieldValue(continued.text + "\n", TextRange(continued.text.length + 1))).text)
    }

    @Test fun selectionFormatsWithoutChangingSurroundingText() {
        val value = TextFieldValue("첫 줄\n본문", TextRange(4, 6))
        val bold = value.wrap("**")
        assertEquals("첫 줄\n**본문**", bold.text)
        assertEquals(value, bold.wrap("**"))
        assertTrue(value.table().text.startsWith("첫 줄\n\n| 열 1 |"))
    }

    @Test fun tableStartsANewBlockAfterChecklist() {
        val line = "- [x] 검토"
        val table = TextFieldValue(line, TextRange(line.length)).table()
        assertTrue(table.text.startsWith(line + "\n\n| 열 1 |"))
        assertEquals("열 1", table.text.substring(table.selection.min, table.selection.max))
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
