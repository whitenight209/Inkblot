package com.inkblot.notes

import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import org.junit.Assert.*
import org.junit.Assume
import org.junit.Rule
import org.junit.Test

class FolderDeviceTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    @Test fun createInSelectedFolder() {
        Assume.assumeTrue(ui.activity.packageName.endsWith(".testbed"))
        lateinit var book: Notebook
        ui.runOnUiThread { book = Notebook(ui.activity.application) }
        ui.waitUntil(10000) { book.ready }
        val name = "작업 " + uuid().take(6)
        val home = book.db.folders.first().id
        val count = book.db.notes.count { it.text("folder") == home }
        ui.setContent {
            MaterialTheme {
                Surface(Modifier.fillMaxSize().safeDrawingPadding().imePadding()) { Workspace(book) }
            }
        }
        ui.onNodeWithContentDescription("새 폴더").performClick()
        ui.onNode(hasSetTextAction()).performTextInput(name)
        ui.onNodeWithText("만들기").performClick()
        ui.onNodeWithContentDescription("새 메모").performClick()
        ui.runOnIdle {
            val id = book.db.folders.single { it.text("name") == name }.id
            assertEquals(id, book.scope)
            assertEquals(id, book.db.notes.single { it.id == book.selected }.text("folder"))
            assertEquals(count, book.db.notes.count { it.text("folder") == home })
        }
    }
}
