package com.inkblot.notes

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AttachFile
import android.net.Uri
import android.provider.OpenableColumns
import android.util.Base64
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import com.google.gson.JsonObject
import kotlinx.coroutines.*

@Composable
fun Attachments(book: Notebook, item: JsonObject, editable: Boolean) {
    val context = LocalContext.current
    val resolver = context.contentResolver
    val scope = rememberCoroutineScope()
    var chosen by remember { mutableStateOf<JsonObject?>(null) }
    fun transfer(uri: Uri?, action: (Uri) -> Unit) {
        if (uri == null) return
        scope.launch {
            try {
                withContext(Dispatchers.IO) { action(uri) }
            } catch (_: Exception) {
                Toast.makeText(context, "파일 처리 실패 · 첨부 한도는 10 MiB입니다.", Toast.LENGTH_LONG).show()
            }
        }
    }
    val save = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream")) { uri ->
        val file = chosen ?: return@rememberLauncherForActivityResult
        transfer(uri) { dest ->
            requireNotNull(resolver.openOutputStream(dest)).use {
                it.write(Base64.decode(file.text("data"), Base64.DEFAULT))
            }
        }
    }
    var selectedMedia by remember { mutableStateOf<Media?>(null) }
    val download = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream")) { uri ->
        val media = selectedMedia ?: return@rememberLauncherForActivityResult
        if (uri != null && book.enabled) scope.launch {
            try {
                val client = Sync(book.endpoint, book.token)
                withContext(Dispatchers.IO) {
                    requireNotNull(resolver.openOutputStream(uri)).use { client.download(media, context.cacheDir, it) }
                }
            } catch (_: Exception) {
                Toast.makeText(context, "서버에서 파일을 받지 못했습니다.", Toast.LENGTH_LONG).show()
            }
        }
    }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) scope.launch {
            try {
                val file = withContext(Dispatchers.IO) {
                    val field = OpenableColumns.DISPLAY_NAME
                    val name = resolver.query(uri, arrayOf(field), null, null, null)?.use {
                        if (it.moveToFirst()) it.getString(0) else null
                    } ?: "첨부"
                    val limit = 10 * 1024 * 1024
                    val bytes = requireNotNull(resolver.openInputStream(uri)).use { input ->
                        val out = java.io.ByteArrayOutputStream()
                        val buffer = ByteArray(8192)
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            require(out.size() + count <= limit)
                            out.write(buffer, 0, count)
                        }
                        out.toByteArray()
                    }
                    JsonObject().apply {
                        addProperty("id", uuid())
                        addProperty("name", name)
                        addProperty("data", Base64.encodeToString(bytes, Base64.NO_WRAP))
                    }
                }
                book.change(item.id) { getAsJsonArray("attachments").add(file) }
            } catch (_: Exception) {
                Toast.makeText(context, "첨부 실패 · 파일당 최대 10 MiB입니다.", Toast.LENGTH_LONG).show()
            }
        }
    }
    Row {
        if (editable) ActionIcon(Icons.Outlined.AttachFile, "첨부 추가") { pick.launch(arrayOf("*/*")) }
        if (book.enabled) {
            val body = item.text("body")
            val media = remember(body) { mediaIn(body) }
            for (file in media) {
                TextButton({ selectedMedia = file; download.launch(file.name.substringAfterLast('/')) }) {
                    Text("↓ " + file.name)
                }
            }
        }
        for (entry in item.getAsJsonArray("attachments")) {
            val file = entry.asJsonObject
            TextButton({ chosen = file; save.launch(file.text("name").substringAfterLast('/')) }) {
                Text("↓ " + file.text("name"))
            }
        }
    }
}
