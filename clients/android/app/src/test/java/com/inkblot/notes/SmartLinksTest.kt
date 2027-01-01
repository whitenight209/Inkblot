package com.inkblot.notes

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import org.junit.Assert.*
import org.junit.Test
import uniffi.inkcore.TreeEditor
import uniffi.inkcore.TreeFrame
import uniffi.inkcore.markdownDocument
import uniffi.inkcore.documentMarkdown

class SmartLinksTest {
    private val url = "https://example.org/안녕?a=1&b=2#hello"
    private val id = "M7lc1UVf-VE"

    private fun TreeFrame.insert(at: Int = text.length, value: String = url, end: Int = at): WebLink? =
        pastedLink(TextFieldValue(text, TextRange(at, end)),
            TextFieldValue(text.replaceRange(at, end, value), TextRange(at + value.length)))

    @Test fun blankParagraphAndHistory() {
        TreeEditor(markdownDocument("안녕 🌱\n\n")).use { e ->
            val frame = e.snapshot()
            val paste = frame.insert()!!
            assertEquals(LinkMode.CARD, paste.mode)
            val offset = frame.text.length.toUInt()
            val card = e.command("pasteLink", offset, offset, paste.spec(paste.mode))
            assertEquals(frame.text + "\uFFFC", card.text)
            assertEquals(frame.text + url, e.command("undo", 0u, 0u, "").text)
            assertEquals(frame.document, e.command("undo", 0u, 0u, "").document)
            repeat(2) { e.command("redo", 0u, 0u, "") }
            assertEquals(card.document, e.snapshot().document)
            TreeEditor(card.document).use { reopened ->
                assertEquals(url, reopened.snapshot().webLinks().single().href)
                assertTrue(documentMarkdown(reopened.snapshot().document).contains(url))
            }
        }
    }

    @Test fun contextAndSelection() {
        for (source in listOf("문장 🌱 ", "- [ ] 할 일", "# 제목", "| A | B |\n| --- | --- |\n| C | D |")) {
            TreeEditor(markdownDocument(source)).use { e ->
                val frame = e.snapshot()
                val paste = frame.insert()!!
                assertEquals(LinkMode.INLINE, paste.mode)
                assertEquals(source.startsWith('|'), paste.table)
                assertNull(frame.insert(value = "주소 " + url))
                assertNull(frame.insert(value = url + "\n"))
            }
        }
        TreeEditor(markdownDocument("한글 🌱")).use { e ->
            assertEquals(LinkMode.INLINE, e.snapshot().insert(0, url, 2)!!.mode)
        }
    }

    @Test fun literalCode() {
        for (source in listOf("```rust\nlet url =\n```", "`abc`")) {
            TreeEditor(markdownDocument(source)).use { assertNull(it.snapshot().insert(1)) }
        }
    }

    @Test fun noUntrustedSchemesOrCredentials() {
        for (raw in listOf("file:///x", "javascript:alert(1)", "https://u:p@test.org", "https://", "https://a b",
            "data:text/plain,hello", "https://bad%40host/x")) assertNull(raw, webUri(raw))
        assertNotNull(webUri("http://example.org"))
        assertNotNull(webUri(url))
    }

    @Test fun youtubeVariantsAndTime() {
        for (href in listOf("youtu.be/$id", "youtube.com/watch?v=$id", "www.youtube.com/shorts/$id",
            "www.youtube-nocookie.com/embed/$id", "m.youtube.com/live/$id", "music.youtube.com/watch?v=$id")) {
            val video = youtube(webUri("https://" + href + (if ('?' in href) "&" else "?") + "t=1h2m3s")!!)!!
            assertEquals(id, video.id)
            assertTrue(video.embed.endsWith("&start=3723"))
        }
        assertEquals(42, youtube(webUri("https://youtu.be/$id?start=42")!!)!!.start)
        assertNull(youtube(webUri("https://youtu.be/$id?t=oops")!!)!!.start)
        for (href in listOf("youtu.be/bad", "youtube.com.fake.org/watch?v=$id", "example.com/embed/$id",
            "youtube.com/watch?v=abc", "youtube.com/channel/$id")) assertNull(youtube(webUri("https://$href")!!))
    }

    @Test fun metadataPriorityAndResolution() {
        val html = """<title>fallback</title><meta property="og:title" content="A &amp; B">
            <meta property="og:image" content="/thumbnail.png"><link rel="shortcut icon" href="icon.png">"""
        assertEquals(PageInfo("A & B", "https://site.org/thumbnail.png", "https://site.org/doc/icon.png"),
            pageInfo(html, "https://site.org/doc/page"))
        assertEquals(PageInfo("제목", null, null), pageInfo("<title>제목</title><meta property='og:image' content='file:///x'>", url))
        assertEquals(PageInfo(null,null,null), pageInfo("",url))
    }

    @Test fun displayCopyAndDeleteWithAdjacentCards() {
        TreeEditor(markdownDocument("가🌱")).use { e ->
            val paste = e.snapshot().insert()!!
            e.command("pasteLink", 3u, 3u, paste.spec(LinkMode.CARD))
            val other = e.command("pasteLink", 4u, 4u, paste.spec(LinkMode.INLINE))
            assertEquals("가🌱" + url + url, copyLinks(other.text, TextRange(5, 0), other.webLinks()))
            val visual = projectTree(other, Color.Blue, other.webLinks(), mapOf(url to "제목 🌱"))
            assertTrue(visual.text.text.contains("제목 🌱"))
            assertFalse(visual.text.text.contains('\uFFFC'))
            val map = visual.offsetMapping
            for (i in 0..other.text.length) assertEquals(i, map.transformedToOriginal(map.originalToTransformed(i)))
            for (i in 1..visual.text.length) assertTrue(map.transformedToOriginal(i) >= map.transformedToOriginal(i - 1))
            val raw = e.command("displayLink", 3u, 4u, paste.spec(LinkMode.URL))
            assertEquals("가🌱" + url + "\uFFFC", raw.text)
            assertEquals("가🌱\uFFFC", e.command("removeLink", 3u, (3 + url.length).toUInt(), "").text)
        }
    }
}
