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

class SmartFolderDeviceTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()

    @Test fun smartOnlyCreationEditAndDelete() {
        Assume.assumeTrue(ui.activity.packageName.endsWith(".testbed"))
        lateinit var book: Notebook
        ui.runOnUiThread { book = Notebook(ui.activity.application) }
        ui.waitUntil(10000) { book.ready }
        val original = ui.runOnIdle { book.db.deepCopy() }
        val name = "스마트 " + uuid().take(6)
        ui.setContent {
            MaterialTheme {
                Surface(Modifier.fillMaxSize().safeDrawingPadding().imePadding()) { Workspace(book) }
            }
        }
        ui.onNodeWithContentDescription("새 폴더").assertDoesNotExist()
        ui.onNodeWithContentDescription("새 스마트 폴더").performClick()
        val fields = ui.onAllNodes(hasSetTextAction())
        fields[0].performTextInput(name)
        ui.onNodeWithText("만들기").assertIsNotEnabled()
        fields[1].performTextInput("#업무")
        ui.onNodeWithText("만들기").performClick()
        ui.runOnIdle {
            assertEquals(original.folders, book.db.folders)
            assertEquals("#업무", book.db.smartFolders.single { it.id == book.scope }.text("query"))
        }
        ui.onNodeWithContentDescription("스마트 폴더 편집").performClick()
        ui.onNodeWithText("하나 이상").performScrollTo().performClick()
        ui.onNodeWithText("저장").performClick()
        ui.runOnIdle { assertTrue(book.db.smartFolders.single { it.id == book.scope }["any"].asBoolean) }
        ui.onNodeWithContentDescription("스마트 폴더 편집").performClick()
        ui.onNodeWithText("스마트 폴더 삭제").performScrollTo().performClick()
        ui.onNodeWithText("삭제").performClick()
        ui.runOnIdle { assertEquals(original, book.db) }
    }
}
