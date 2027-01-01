package com.inkblot.notes

import android.graphics.Bitmap
import android.os.SystemClock
import android.webkit.WebView
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.platform.ClipboardManager
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.text.AnnotatedString
import androidx.test.espresso.Espresso.onView
import androidx.test.espresso.matcher.RootMatchers.isDialog
import androidx.test.espresso.matcher.ViewMatchers.isAssignableFrom
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.*
import org.junit.Assert.*
import uniffi.inkcore.TreeEditor
import java.io.File
import java.util.concurrent.atomic.AtomicReference

// Opt-in. Never insert sample notes into a user's library or replace the system clipboard.
class LinkDeviceTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private lateinit var book: Notebook
    private var locked by mutableStateOf(false)
    private var generation by mutableIntStateOf(0)
    private val clipboard = object : ClipboardManager {
        var content = AnnotatedString("")
        override fun getText() = content
        override fun setText(annotatedString: AnnotatedString) { content = annotatedString }
    }
    private fun item() = book.db.notes.single { it.id == book.selected }
    private fun frame() = ui.runOnIdle { TreeEditor(item().document).use { it.snapshot() } }

    @Before fun ready() {
        Assume.assumeTrue(ui.activity.packageName.endsWith(".testbed"))
        Assume.assumeTrue(InstrumentationRegistry.getArguments().getString("liveLinks") == "true")
        ui.runOnUiThread { book = Notebook(ui.activity.application) }
        ui.waitUntil(10000) { book.ready || book.failure.isNotEmpty() }
        assertTrue(book.failure, book.ready)
        ui.runOnIdle { book.create() }
        ui.setContent {
            MaterialTheme {
                CompositionLocalProvider(LocalClipboardManager provides clipboard) {
                    Surface(Modifier.fillMaxSize().safeDrawingPadding().imePadding()) {
                        key(generation) { TreeSurface(book, item(), locked) }
                    }
                }
            }
        }
    }

    private fun paste(url: String) {
        clipboard.content = AnnotatedString(url)
        ui.onNode(hasSetTextAction()).performSemanticsAction(SemanticsActions.PasteText)
        ui.waitForIdle()
    }

    private fun capture(name: String) {
        val bitmap = ui.onRoot().captureToImage().asAndroidBitmap()
        File(ui.activity.cacheDir, name + ".png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    private fun waitImage() {
        ui.waitUntil(30000) {
            ui.onAllNodesWithContentDescription("미리보기 이미지", useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty()
        }
    }

    @Test fun pasteAndReopen() {
        val url = "https://www.apple.com/mac/"
        paste(url)
        assertEquals(LinkMode.CARD, frame().webLinks().single().mode)
        ui.onNodeWithText("인라인").performClick()
        assertEquals(LinkMode.INLINE, frame().webLinks().single().mode)
        ui.onNodeWithText("URL").performClick()
        assertEquals(url, frame().text)
        ui.onNodeWithText("카드").performClick()
        clipboard.content = AnnotatedString("")
        ui.onNodeWithContentDescription("링크 복사").performClick()
        assertEquals(url, clipboard.content.text)
        waitImage()
        capture("apple-card")
        ui.onNodeWithContentDescription("링크 삭제").performClick()
        assertTrue(frame().text.isEmpty())
        ui.onNodeWithContentDescription("실행 취소").performClick()
        assertEquals(LinkMode.CARD, frame().webLinks().single().mode)
        ui.onNode(hasSetTextAction()).performTextInput("\n참고 자료 ")
        paste(url)
        assertEquals(listOf(LinkMode.CARD, LinkMode.INLINE), frame().webLinks().map { it.mode })
        ui.runOnIdle { locked = true; generation++ }
        waitImage()
        capture("reopened")
        ui.onNodeWithContentDescription("미리보기 이미지", useUnmergedTree = true).performTouchInput { click() }
        ui.onNodeWithContentDescription("링크 복사").assertExists()
        ui.onNodeWithContentDescription("링크 삭제").assertDoesNotExist()
    }

    @Test fun playYouTube() {
        paste("https://youtu.be/M7lc1UVf-VE?t=2s")
        assertEquals(2, frame().webLinks().single().video?.start)
        ui.onNodeWithContentDescription("재생 닫기").assertDoesNotExist()
        waitImage()
        capture("youtube-card")
        ui.onNodeWithContentDescription("동영상 재생", useUnmergedTree = true).performTouchInput { click() }
        ui.onNodeWithContentDescription("재생 닫기").assertExists()
        lateinit var web: WebView
        onView(isAssignableFrom(WebView::class.java)).inRoot(isDialog()).check { view, error ->
            if (error != null) throw error
            web = view as WebView
            assertTrue(web.width > 0 && web.height > 0)
        }
        val position = AtomicReference(-1.0)
        var first = -1.0
        val deadline = SystemClock.elapsedRealtime() + 25000
        while (SystemClock.elapsedRealtime() < deadline) {
            ui.runOnUiThread {
                web.evaluateJavascript("""(()=>{const v=document.querySelector('video');if(!v)return -1;
                  v.muted=true;return !v.paused && v.readyState>=2 && v.videoWidth>0 ? v.currentTime : -1})()""") {
                    position.set(it.toDoubleOrNull() ?: -1.0)
                }
            }
            SystemClock.sleep(300)
            if (first < 0) first = position.get()
            if (first >= 0 && position.get() > first + 1.5) break
        }
        android.util.Log.i("LinkDeviceTest", "Video time " + first + " -> " + position.get())
        ui.onNodeWithContentDescription("재생 닫기").performClick()
        ui.onNodeWithContentDescription("재생 닫기").assertDoesNotExist()
        assertTrue("Playback did not advance", first >= 0 && position.get() > first + 1.5)
    }
}
