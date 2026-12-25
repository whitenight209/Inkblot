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
fun exportDocument(document: String, html: Boolean): () -> Unit {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val mime = if (html) "text/html" else "text/markdown"
    val save = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument(mime)) { uri ->
        if (uri != null) scope.launch {
            try {
                withContext(Dispatchers.IO) {
                    val body = uniffi.inkcore.documentMarkdown(document)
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
