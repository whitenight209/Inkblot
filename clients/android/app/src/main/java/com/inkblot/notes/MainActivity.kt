package com.inkblot.notes

import uniffi.inkcore.NoteCommand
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
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.*
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import com.google.gson.JsonObject
import io.noties.markwon.Markwon
import io.noties.markwon.ext.tables.TablePlugin
import io.noties.markwon.ext.tasklist.TaskListPlugin
import io.noties.markwon.ext.strikethrough.StrikethroughPlugin
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

class MainActivity : ComponentActivity() {
    private val book by viewModels<Notebook>()
    private val updates by viewModels<Updater>()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                while (!book.ready) delay(100)
                while (true) {
                    updates.check()
                    book.sync()
                    delay(15000)
                }
            }
        }
        setContent {
            val colors = if (isSystemInDarkTheme()) darkColorScheme(
                primary = Color(0xFFFFD050), background = Color(0xFF000000),
                surface = Color(0xFF1C1C1E), secondaryContainer = Color(0xFF58400A)
            ) else lightColorScheme(
                primary = Color(0xFFB17600), background = Color(0xFFF2F2F7),
                surface = Color.White, secondaryContainer = Color(0xFFFFE7A1)
            )
            MaterialTheme(colorScheme = colors) {
                Surface(Modifier.fillMaxSize(), color = colors.background) {
                    Column(Modifier.safeDrawingPadding().imePadding()) {
                        UpdateBanner(book)
                        if (book.problem.isNotEmpty()) TextButton(onClick = { book.save() }) {
                            Text(book.problem + " 다시 저장", color = colors.error)
                        }

                        when {
                            book.failure.isNotEmpty() -> Text(book.failure, Modifier.padding(24.dp))
                            !book.ready -> CircularProgressIndicator(Modifier.padding(24.dp))
                            else -> Workspace(book)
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
fun Settings(book: Notebook, close: () -> Unit) {
    var url by remember { mutableStateOf(book.endpoint) }
    var token by remember { mutableStateOf(book.token) }
    var active by remember { mutableStateOf(book.enabled) }
    var message by remember { mutableStateOf("") }
    var testing by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val address = url.trim().trimEnd('/')
    val key = token.trim()
    val changed = address != book.endpoint || key != book.token || active != book.enabled
    val focus = LocalFocusManager.current
    BackHandler { close() }
    Column(Modifier.widthIn(max = 600.dp).fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            ActionIcon(Icons.Outlined.ChevronLeft, "설정 닫기", close)
            Text("설정", Modifier.weight(1f), fontWeight = FontWeight.Bold, fontSize = 20.sp)
            TextButton({
                focus.clearFocus()
                try {
                    book.configure(address, key, active)
                    url = address
                    token = key
                    message = "설정을 저장했습니다."
                } catch (e: Exception) { message = e.message ?: "주소와 토큰을 확인하세요." }
            }, enabled = changed && !book.busy && !testing) { Text("저장") }
        }
        Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text("개인 서버", fontWeight = FontWeight.SemiBold)
            Surface(shape = MaterialTheme.shapes.large) {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text("동기화", Modifier.weight(1f))
                        Switch(active, { active = it; message = "" })
                    }
                    Text("켜고 저장하면 휴지통과 첨부를 포함한 전체 보관함을 서버와 병합합니다.",
                        style = MaterialTheme.typography.bodySmall)
                    OutlinedTextField(url, { url = it; message = "" }, Modifier.fillMaxWidth(),
                        label = { Text("서버 주소") }, enabled = !testing,
                        placeholder = { Text("https://sync.example.com") }, singleLine = true,
                        keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(keyboardType = KeyboardType.Uri))
                    OutlinedTextField(token, { token = it; message = "" }, Modifier.fillMaxWidth(),
                        label = { Text("토큰") }, enabled = !testing,
                        keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(keyboardType = KeyboardType.Password),
                        visualTransformation = PasswordVisualTransformation(), singleLine = true)
                    Row {
                        TextButton({
                            focus.clearFocus()
                            testing = true
                            message = ""
                            scope.launch {
                                try {
                                    val client = Sync(address, key)
                                    withContext(Dispatchers.IO) { client.testConnection() }
                                    message = "연결 성공"
                                } catch (e: IllegalStateException) { message = e.message.orEmpty() }
                                catch (e: IllegalArgumentException) { message = e.message.orEmpty() }
                                catch (_: Exception) { message = "연결 실패 · 주소와 네트워크를 확인하세요." }
                                finally { testing = false }
                            }
                        }, enabled = !testing) { Text(if (testing) "확인 중…" else "연결 테스트") }
                        Spacer(Modifier.weight(1f))
                        TextButton({ message = ""; book.sync() },
                            enabled = book.enabled && !changed && !book.busy && !testing) { Text("지금 동기화") }
                    }
                    if (message.isNotEmpty()) Text(message, color = MaterialTheme.colorScheme.primary)
                    HorizontalDivider()
                    Text(book.status)
                    val last = if (book.lastSuccess == 0L) "없음" else
                        SimpleDateFormat("yyyy.MM.dd HH:mm:ss", Locale.KOREA).format(Date(book.lastSuccess))
                    Text("마지막 성공 · $last", style = MaterialTheme.typography.bodySmall)
                }
            }
            Text("앱 업데이트", fontWeight = FontWeight.SemiBold)
            Surface(shape = MaterialTheme.shapes.large) {
                Column(Modifier.padding(16.dp)) { UpdateSettings() }
            }
        }
    }
}

@Composable
fun Editor(book: Notebook, item: JsonObject) {
    BackHandler { book.closeNote() }
    var preview by rememberSaveable { mutableStateOf(item.published || item.deleted) }
    var source by rememberSaveable { mutableStateOf(false) }
    var formats by remember { mutableStateOf(false) }
    val focus = remember { FocusRequester() }
    val manager = LocalFocusManager.current
    var menu by remember { mutableStateOf(false) }
    var move by remember { mutableStateOf(false) }
    val pinned = item.get("pinned").asBoolean
    val body = item.text("body")
    val exportMd = exportDocument(body, false)
    val exportHtml = exportDocument(body, true)
    var grid by remember(item.id) { mutableStateOf<GridEdit?>(null) }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        TextButton({ book.closeNote() }) {
            Icon(Icons.Outlined.ChevronLeft, null)
            Text("메모", fontSize = 16.sp)
        }
        Spacer(Modifier.weight(1f))
        if (item.published && !item.deleted) Text("게시됨", color = MaterialTheme.colorScheme.primary)
        if (!item.deleted && !item.published) {
            ActionIcon(if (preview) Icons.Outlined.Edit else Icons.Outlined.Visibility,
                if (preview) "편집" else "미리보기") {
                preview = !preview
                formats = false
            }
        }
        if (item.deleted) TextButton({
            book.command(item.id, NoteCommand.RESTORE)
            book.closeNote()
        }) { Text("복구") }
        else Box {
            ActionIcon(Icons.Outlined.MoreHoriz, "메모 메뉴") { menu = true }
            DropdownMenu(menu, { menu = false }) {
                if (!item.published) DropdownMenuItem({ Text(if (source) "리치 편집" else "Markdown 원문") }, {
                    source = !source
                    preview = false
                    menu = false
                })
                DropdownMenuItem({ Text(if (pinned) "고정 해제" else "고정") }, {
                    book.command(item.id, NoteCommand.PIN)
                    menu = false
                })
                DropdownMenuItem({ Text(if (item.published) "편집으로 전환" else "게시") }, {
                    book.command(item.id, if (item.published) NoteCommand.DRAFT else NoteCommand.PUBLISH)
                    preview = !item.published
                    menu = false
                })
                DropdownMenuItem({ Text("Markdown 내보내기") }, { menu = false; exportMd() })
                DropdownMenuItem({ Text("HTML 내보내기") }, { menu = false; exportHtml() })
                DropdownMenuItem({ Text("폴더 이동") }, { menu = false; move = true })
                DropdownMenuItem({ Text("휴지통으로 이동", color = MaterialTheme.colorScheme.error) }, {
                    book.command(item.id, NoteCommand.TRASH)
                    book.closeNote()
                })
            }
        }
    }
    if (move) AlertDialog(onDismissRequest = { move = false }, title = { Text("폴더 이동") },
        text = { LazyColumn { items(book.db.folders) { f ->
            TextButton({
                book.command(item.id, NoteCommand.MOVE, f.id)
                move = false
            }) { Text(f.text("name")) }
        } } }, confirmButton = { TextButton({ move = false }) { Text("닫기") } })
    val stamp = Date(((item.get("updated").asDouble + APPLE_EPOCH) * 1000).toLong())
    Text(SimpleDateFormat("yyyy년 M월 d일 a h:mm", Locale.KOREA).format(stamp),
        Modifier.fillMaxWidth().padding(bottom = 10.dp), textAlign = TextAlign.Center,
        color = MaterialTheme.colorScheme.outline, fontSize = 13.sp)
    // Seed the invisible heading before the IME starts composing the first syllable.
    var value by remember(item.id) {
        val initial = if (body.isEmpty() && !source) "# " else body
        mutableStateOf(TextFieldValue(initial, TextRange(initial.length)))
    }
    fun update(next: TextFieldValue) {
        value = next
        val updated = if (next.text == "# " && !source) "" else next.text
        if (updated != item.text("body")) book.change(item.id) { addProperty("body", updated) }
    }
    grid?.let { GridDialog(value, it, { grid = null }, ::update) }
    Column(Modifier.fillMaxSize()) {
        if (preview) {
            val context = LocalContext.current
            val renderer = remember {
                Markwon.builder(context)
                    .usePlugin(StrikethroughPlugin.create())
                    .usePlugin(TablePlugin.create(context))
                    .usePlugin(TaskListPlugin.create(context))
                    .build()
            }
            val color = MaterialTheme.colorScheme.onBackground.toArgb()
            AndroidView(factory = { TextView(it).apply { textSize = 18f; setTextIsSelectable(true) } },
                modifier = Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(20.dp),
                update = { it.setTextColor(color); renderer.setMarkdown(it, body) })
        } else {
            val transform = remember { VisualTransformation { displayText(it.text) } }
            BasicTextField(value, { next ->
                val edit = when {
                    source -> next
                    else -> continueList(value, next)
                }
                update(edit)
            }, Modifier.weight(1f).fillMaxWidth().padding(horizontal = 20.dp).focusRequester(focus),
                textStyle = MaterialTheme.typography.bodyLarge.copy(fontSize = 18.sp, lineHeight = 29.sp,
                    color = MaterialTheme.colorScheme.onSurface),
                cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
                visualTransformation = if (source) VisualTransformation.None else transform,
                decorationBox = { field ->
                    Box(Modifier.fillMaxSize()) {
                        if (body.isEmpty() && (!source || value.text.isEmpty())) Text(if (source) "Markdown" else "제목",
                            color = MaterialTheme.colorScheme.outline, fontWeight = FontWeight.Bold, fontSize = 28.sp)
                        field()
                    }
                })
            LaunchedEffect(Unit) { if (body.isEmpty()) focus.requestFocus() }
        }
        if (!preview && !source && value.selection.collapsed &&
            value.text.take(value.selection.start).substringAfterLast('\n') in setOf("/", "# /")) {
            Row(Modifier.horizontalScroll(rememberScrollState())) {
                for ((label, prefix) in listOf("제목" to "# ", "체크" to "- [ ] ", "목록" to "- ",
                    "번호" to "1. ", "인용" to "> ", "표" to "|", "코드" to "```\n\n```")) {
                    TextButton({
                        val pos = value.selection.start
                        val start = value.text.lastIndexOf('\n', pos - 1) + 1
                        val plain = TextFieldValue(value.text.removeRange(start, pos), TextRange(start))
                        if (prefix == "|") { update(plain.table()); grid = value.grid() }
                        else update(TextFieldValue(plain.text.replaceRange(start, start, prefix),
                            TextRange(start + if (label == "코드") 4 else prefix.length)))
                    }) { Text(label) }
                }
            }
        }
        if (formats && !preview) {
            HorizontalDivider(thickness = 0.5.dp)
            Row(Modifier.horizontalScroll(rememberScrollState())) {
                for ((title, prefix) in listOf("제목" to "# ", "머리말" to "## ", "본문" to "", "목록" to "- ")) {
                    TextButton({ update(value.block(prefix)) }) { Text(title) }
                }
                ActionIcon(Icons.Outlined.FormatBold, "굵게") { update(value.wrap("**")) }
                ActionIcon(Icons.Outlined.FormatItalic, "기울임") { update(value.wrap("*")) }
                ActionIcon(Icons.Outlined.FormatUnderlined, "밑줄") { update(value.wrap("<u>", "</u>")) }
                ActionIcon(Icons.Outlined.FormatStrikethrough, "취소선") { update(value.wrap("~~")) }
            }
        }
        HorizontalDivider(thickness = 0.5.dp)
        Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
            verticalAlignment = Alignment.CenterVertically) {
            if (!preview) {
                TextButton({ formats = !formats }) { Text("Aa", fontSize = 21.sp, fontWeight = FontWeight.SemiBold) }
                ActionIcon(Icons.Outlined.Checklist, "체크리스트 전환") { update(value.block("- [ ] ")) }
                ActionIcon(Icons.Outlined.GridOn, "표 삽입 또는 편집") {
                    val current = value.grid()
                    if (current != null) grid = current
                    else { update(value.table()); grid = value.grid() }
                }
                ActionIcon(Icons.Outlined.Code, if (source) "리치 편집" else "Markdown 원문") { source = !source }
                ActionIcon(Icons.Outlined.KeyboardHide, "키보드 닫기") { manager.clearFocus(); formats = false }
            }
            Attachments(book, item, !preview)
        }
    }
}
