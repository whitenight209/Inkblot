package com.inkblot.notes

import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.FileOpen
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.*

@Composable
fun ImportDocument(book: Notebook) {
    val context = LocalContext.current
    val resolver = context.contentResolver
    val scope = rememberCoroutineScope()
    val open = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) scope.launch {
            try {
                val body = withContext(Dispatchers.IO) {
                    val html = resolver.getType(uri) == "text/html" ||
                        uri.lastPathSegment.orEmpty().lowercase().endsWith(".html")
                    val text = requireNotNull(resolver.openInputStream(uri)).bufferedReader().use { input ->
                        val buffer = CharArray(8192)
                        val out = StringBuilder()
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            require(out.length + count <= 4_000_000)
                            out.append(buffer, 0, count)
                        }
                        out.toString()
                    }
                    if (html) uniffi.inkcore.htmlMarkdown(text) else text
                }
                book.create(body.replace("\r\n", "\n"))
            } catch (_: Exception) {
                Toast.makeText(context, "문서를 가져올 수 없습니다.", Toast.LENGTH_LONG).show()
            }
        }
    }
    ActionIcon(Icons.Outlined.FileOpen, "Markdown 또는 HTML 가져오기") {
        open.launch(arrayOf("text/*", "application/markdown"))
    }
}

@Composable
fun exportDocument(body: String, html: Boolean): () -> Unit {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val mime = if (html) "text/html" else "text/markdown"
    val save = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument(mime)) { uri ->
        if (uri != null) scope.launch {
            try {
                withContext(Dispatchers.IO) {
                    val data = if (html) "<!doctype html><meta charset=utf-8>" +
                        uniffi.inkcore.markdownHtml(body) else body
                    requireNotNull(context.contentResolver.openOutputStream(uri)).bufferedWriter().use { it.write(data) }
                }
            } catch (_: Exception) {
                Toast.makeText(context, "내보내기 실패", Toast.LENGTH_LONG).show()
            }
        }
    }
    return { save.launch(if (html) "Inkblot.html" else "Inkblot.md") }
}

data class GridEdit(val start: Int, val end: Int, val cells: List<List<String>>)
fun TextFieldValue.grid(): GridEdit? {
    val rows = text.split('\n')
    val current = text.take(selection.start).count { it == '\n' }
    fun isRow(index: Int) = rows.getOrNull(index)?.let { it.startsWith("|") && it.endsWith("|") && it.length >= 3 } == true
    if (!isRow(current)) return null
    var first = current
    var last = current
    while (isRow(first - 1)) first--
    while (isRow(last + 1)) last++
    val grid = rows.subList(first,last+1).map { it.drop(1).dropLast(1).split('|').map(String::trim) }
    if (grid.size < 2 || grid[1].any { it != "---" } || grid.any { it.size != grid[0].size } ||
        grid.size > 50 || grid[0].size > 12 || rows.subList(first,last+1).any { it.contains("\\|") }) return null
    val start = rows.take(first).sumOf { it.length + 1 }
    return GridEdit(start, start + rows.subList(first,last+1).joinToString("\n").length,
        grid.filterIndexed { i,_ -> i != 1 })
}

@Composable
fun GridDialog(value: TextFieldValue, grid: GridEdit, close: () -> Unit, apply: (TextFieldValue) -> Unit) {
    var cells by remember { mutableStateOf(grid.cells) }
    AlertDialog(onDismissRequest = close, title = { Text("표 편집") }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()).horizontalScroll(rememberScrollState())) {
            cells.forEachIndexed { row, entries ->
                Row {
                    entries.forEachIndexed { col, text ->
                        OutlinedTextField(text, { input ->
                            if (input.none { it == '|' || it == '\n' || it == '\r' })
                                cells = cells.mapIndexed { i, r -> if (row != i) r else
                                    r.mapIndexed { j, old -> if (j == col) input else old } }
                        }, Modifier.width(128.dp), singleLine = true)
                    }
                }
            }
            Row {
                TextButton({ cells = cells + listOf(List(cells.first().size) { "" }) },
                    enabled = cells.size < 49) { Text("행 추가") }
                TextButton({ cells = cells.map { it + "" } }, enabled = cells.first().size < 12) { Text("열 추가") }
            }
        }
    }, confirmButton = {
        TextButton({
            val lines = cells.toMutableList()
            lines.add(1, List(cells.first().size) { "---" })
            val source = lines.joinToString("\n") { it.joinToString(" | ", "| ", " |") }
            apply(TextFieldValue(value.text.replaceRange(grid.start, grid.end, source), TextRange(grid.start + 2)))
            close()
        }) { Text("완료") }
    }, dismissButton = { TextButton(close) { Text("취소") } })
}
