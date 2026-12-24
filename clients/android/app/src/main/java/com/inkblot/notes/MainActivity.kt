package com.inkblot.notes

import android.os.Bundle
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import com.google.gson.JsonObject
import io.noties.markwon.Markwon
import io.noties.markwon.ext.strikethrough.StrikethroughPlugin
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

class MainActivity : ComponentActivity() {
    private val book by viewModels<Notebook>()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                while (!book.ready) delay(100)
                while (true) {
                    book.sync()
                    delay(15000)
                }
            }
        }
        setContent {
            val colors = if (isSystemInDarkTheme()) darkColorScheme(
                primary = Color(0xFF97DACE), background = Color(0xFF151B1A),
                surface = Color(0xFF202927), secondaryContainer = Color(0xFF284E48)
            ) else lightColorScheme(
                primary = Color(0xFF11665C), background = Color(0xFFF8F7F2),
                surface = Color.White, secondaryContainer = Color(0xFFD6EDE6)
            )
            MaterialTheme(colorScheme = colors) {
                Surface(Modifier.fillMaxSize(), color = colors.background) {
                    Column(Modifier.safeDrawingPadding().imePadding()) {
                        if (book.problem.isNotEmpty()) TextButton(onClick = { book.save() }) {
                            Text(book.problem + " 다시 저장", color = colors.error)
                        }
                        val note = book.db.notes.find { it.id == book.selected }
                        when {
                            book.failure.isNotEmpty() -> Text(book.failure, Modifier.padding(24.dp))
                            !book.ready -> CircularProgressIndicator(Modifier.padding(24.dp))
                            note != null -> key(note.id) { Editor(book, note) }
                            else -> LibraryScreen(book)
                        }
                    }
                }
            }
        }
    }

    override fun onPause() {
        if (book.selected != null) book.save()
        super.onPause()
    }
}

@Composable
private fun LibraryScreen(book: Notebook) {
    var settings by remember { mutableStateOf(false) }
    var newFolder by remember { mutableStateOf(false) }
    val folders = book.db.folders.associate { it.id to it.text("name") }
    val visible = remember(book.db, book.scope, book.query) {
        book.db.notes.filter {
            it.deleted == (book.scope == "trash") &&
                (book.scope in listOf("", "trash") || it.text("folder") == book.scope) &&
                it.text("body").contains(book.query.trim(), true)
        }.sortedWith(compareByDescending<JsonObject> { it.get("pinned").asBoolean }
            .thenByDescending { it.get("updated").asDouble })
    }
    Box(Modifier.fillMaxSize()) {
        Column {
            Row(Modifier.padding(start = 20.dp, end = 10.dp, top = 12.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text("Inkblot", fontWeight = FontWeight.Bold, fontSize = 31.sp)
                    Text(book.status, color = MaterialTheme.colorScheme.primary, fontSize = 13.sp)
                }
                if (book.enabled) IconButton(onClick = { book.sync() }, enabled = !book.busy) {
                    Icon(Icons.Default.Refresh, "지금 동기화")
                }
                IconButton(onClick = { settings = true }) { Icon(Icons.Default.Settings, "동기화 설정") }
            }
            OutlinedTextField(book.query, { book.query = it },
                Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
                leadingIcon = { Icon(Icons.Default.Search, null) },
                placeholder = { Text("메모 검색") }, singleLine = true,
                shape = RoundedCornerShape(20.dp))
            Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for ((id, name) in listOf("" to "전체", "trash" to "휴지통") + folders.toList()) {
                    FilterChip(book.scope == id, { book.scope = id }, label = { Text(name) })
                }
                AssistChip({ newFolder = true }, { Text("+ 폴더") })
            }
            Text("메모 ${visible.size}개", Modifier.padding(horizontal = 20.dp, vertical = 10.dp),
                style = MaterialTheme.typography.labelLarge)
            if (visible.isEmpty()) {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Text(when {
                        book.query.isNotEmpty() -> "검색 결과가 없습니다."
                        book.scope == "trash" -> "휴지통이 비어 있습니다."
                        else -> "＋ 버튼으로 첫 메모를 작성하세요."
                    })
                }
            }
            LazyColumn(contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 96.dp),
                verticalArrangement = Arrangement.spacedBy(9.dp)) {
                items(visible, key = { it.id }) { item ->
                    Surface(onClick = { book.selected = item.id }, shape = RoundedCornerShape(16.dp)) {
                        Column(Modifier.fillMaxWidth().padding(16.dp)) {
                            val lines = item.text("body").trim().lineSequence().take(3).toList()
                            val title = lines.first().trimStart('#', ' ').ifBlank { "새로운 메모" }
                            Text(title, fontSize = 18.sp, fontWeight = FontWeight.SemiBold,
                                maxLines = 1, overflow = TextOverflow.Ellipsis)
                            if (lines.size > 1) Text(lines.drop(1).joinToString(" "), maxLines = 2,
                                overflow = TextOverflow.Ellipsis, fontSize = 14.sp)
                            val date = Date(((item.get("updated").asDouble + APPLE_EPOCH) * 1000).toLong())
                            val stamp = SimpleDateFormat("M월 d일 HH:mm", Locale.KOREA).format(date)
                            val labels = listOfNotNull(
                                if (item.get("pinned").asBoolean) "고정" else null,
                                if (item.published) "게시됨" else null, folders[item.text("folder")], stamp)
                            Text(labels.joinToString("  ·  "), Modifier.padding(top = 9.dp),
                                fontSize = 12.sp, color = MaterialTheme.colorScheme.primary)
                        }
                    }
                }
            }
        }
        if (book.scope != "trash") FloatingActionButton({ book.create() },
            Modifier.align(Alignment.BottomEnd).padding(22.dp),
            containerColor = MaterialTheme.colorScheme.primary,
            contentColor = MaterialTheme.colorScheme.onPrimary) { Icon(Icons.Default.Add, "새 메모") }
    }
    if (settings) Settings(book) { settings = false }
    if (newFolder) {
        var name by remember { mutableStateOf("") }
        AlertDialog(onDismissRequest = { newFolder = false }, title = { Text("새 폴더") },
            text = { OutlinedTextField(name, { name = it }, singleLine = true, label = { Text("이름") }) },
            confirmButton = {
                TextButton({ book.addFolder(name.trim()); newFolder = false },
                    enabled = name.isNotBlank() && name.trim() !in folders.values) { Text("만들기") }
            }, dismissButton = { TextButton({ newFolder = false }) { Text("취소") } })
    }
}

@Composable
private fun Settings(book: Notebook, close: () -> Unit) {
    var url by remember { mutableStateOf(book.endpoint) }
    var token by remember { mutableStateOf(book.token) }
    var error by remember { mutableStateOf("") }
    AlertDialog(onDismissRequest = close, title = { Text("개인 서버 동기화") },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text("연결하면 휴지통과 첨부를 포함한 전체 보관함을 서버와 병합합니다.")
                OutlinedTextField(url, { url = it }, label = { Text("서버 주소") },
                    placeholder = { Text("https://sync.example.com") }, singleLine = true)
                OutlinedTextField(token, { token = it }, label = { Text("토큰") },
                    visualTransformation = PasswordVisualTransformation(), singleLine = true)
                if (error.isNotEmpty()) Text(error, color = MaterialTheme.colorScheme.error)
                if (book.enabled) TextButton({ book.configure("", "", false); close() },
                    enabled = !book.busy) { Text("동기화 끄기") }
            }
        }, confirmButton = {
            TextButton({
                try {
                    book.configure(url.trim().trimEnd('/'), token.trim(), true)
                    close()
                } catch (e: Exception) { error = e.message ?: "주소와 토큰을 확인하세요." }
            }, enabled = !book.busy) { Text("연결") }
        }, dismissButton = { TextButton(close) { Text("취소") } })
}

@Composable
private fun Editor(book: Notebook, item: JsonObject) {
    BackHandler { book.closeNote() }
    var preview by remember { mutableStateOf(item.published || item.deleted) }
    var menu by remember { mutableStateOf(false) }
    var move by remember { mutableStateOf(false) }
    val pinned = item.get("pinned").asBoolean
    val body = item.text("body")
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        IconButton({ book.closeNote() }) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "목록") }
        Text(when {
            item.deleted -> "휴지통"
            item.published -> "게시됨"
            preview -> "미리보기"
            else -> "Markdown"
        }, Modifier.weight(1f), fontWeight = FontWeight.Bold)
        if (!item.deleted && !item.published) TextButton({ preview = !preview }) {
            Text(if (preview) "편집" else "미리보기")
        }
        if (item.deleted) TextButton({
            book.change(item.id) { remove("deleted") }
            book.closeNote()
        }) { Text("복구") }
        else Box {
            IconButton({ menu = true }) { Icon(Icons.Default.MoreVert, "메모 메뉴") }
            DropdownMenu(menu, { menu = false }) {
                DropdownMenuItem({ Text(if (pinned) "고정 해제" else "고정") }, {
                    book.change(item.id) { addProperty("pinned", !pinned) }
                    menu = false
                })
                DropdownMenuItem({ Text(if (item.published) "편집으로 전환" else "게시") }, {
                    book.change(item.id) { addProperty("publication", if (item.published) "draft" else "published") }
                    preview = !item.published
                    menu = false
                })
                DropdownMenuItem({ Text("폴더 이동") }, { menu = false; move = true })
                DropdownMenuItem({ Text("휴지통으로 이동", color = MaterialTheme.colorScheme.error) }, {
                    book.change(item.id) { addProperty("deleted", now()) }
                    book.closeNote()
                })
            }
        }
    }
    if (move) AlertDialog(onDismissRequest = { move = false }, title = { Text("폴더 이동") },
        text = { LazyColumn { items(book.db.folders) { f ->
            TextButton({
                book.change(item.id) { addProperty("folder", f.id) }
                move = false
            }) { Text(f.text("name")) }
        } } }, confirmButton = { TextButton({ move = false }) { Text("닫기") } })
    Attachments(book, item)
    if (preview) {
        val context = LocalContext.current
        val renderer = remember { Markwon.builder(context).usePlugin(StrikethroughPlugin.create()).build() }
        val color = MaterialTheme.colorScheme.onBackground.toArgb()
        AndroidView(factory = { TextView(it).apply { textSize = 18f; setTextIsSelectable(true) } },
            modifier = Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(20.dp),
            update = { it.setTextColor(color); renderer.setMarkdown(it, body) })
    } else {
        TextField(body, { content -> book.change(item.id) { addProperty("body", content) } },
            Modifier.fillMaxSize(), placeholder = { Text("첫 줄에 제목을 입력하세요") },
            textStyle = MaterialTheme.typography.bodyLarge.copy(fontSize = 18.sp, lineHeight = 29.sp),
            colors = TextFieldDefaults.colors(focusedContainerColor = Color.Transparent,
                unfocusedContainerColor = Color.Transparent, focusedIndicatorColor = Color.Transparent,
                unfocusedIndicatorColor = Color.Transparent))
    }
}
