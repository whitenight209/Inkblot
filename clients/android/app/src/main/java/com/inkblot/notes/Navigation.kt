package com.inkblot.notes

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.google.gson.JsonObject
import java.time.LocalDate
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

private val groupShape = RoundedCornerShape(13.dp)
private val colors @Composable get() = MaterialTheme.colorScheme

@Composable
fun ActionIcon(icon: ImageVector, label: String, click: () -> Unit) {
    IconButton(click) { Icon(icon, label, tint = colors.primary) }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun Workspace(book: Notebook) {
    var folders by rememberSaveable { mutableStateOf(true) }
    var settings by remember { mutableStateOf(false) }
    var dialogRule by remember { mutableStateOf<SmartFolder?>(null) }
    var editingRule by remember { mutableStateOf(false) }
    val current = book.db.notes.find { it.id == book.selected }
    val scroll = rememberLazyListState()
    if (settings) {
        Settings(book) { settings = false }
        return
    }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val wide = maxWidth >= 900.dp
        val showFolders = wide || (folders && current == null)
        val showList = wide || (!folders && current == null)
        BackHandler(!wide && current == null && !folders) { folders = true }
        val db = book.db
        val today = LocalDate.now()
        val membership by produceState<Map<String, Set<String>>>(emptyMap(), db, today, showFolders, showList, book.scope) {
            if (showFolders || (showList && db.smartFolders.any { it.id == book.scope })) {
                value = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) { db.smartMembership(today) }
            }
        }
        val active = book.db.smartFolders.firstOrNull { it.id == book.scope }
        Row(Modifier.fillMaxSize()) {
            if (showFolders) {
                Column(if (wide) Modifier.fillMaxHeight().width(220.dp) else Modifier.fillMaxSize()) {
                    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                        ActionIcon(Icons.Outlined.Settings, "동기화 설정") { if (book.selected != null) book.closeNote(); settings = true }
                        if (book.selected == null) ImportDocument(book)
                        Spacer(Modifier.weight(1f))
                        if (book.enabled && !book.busy && current == null)
                            ActionIcon(Icons.Outlined.Refresh, "지금 동기화") { book.sync() }
                    }
                    Heading("폴더")
                    FolderList(book, wide, membership) {
                        book.selected = null
                        book.scope = it
                        book.query = ""
                        folders = false
                        book.sync()
                    }
                    Bar(book.status, Icons.Outlined.CreateNewFolder, "새 스마트 폴더") {
                        editingRule = false
                        dialogRule = SmartFolder(uuid(), "", "", emptyList(), false)
                    }
                }
                if (wide) VerticalDivider()
            }
            if (showList) {
                Column(if (wide) Modifier.fillMaxHeight().width(294.dp) else Modifier.fillMaxSize()) {
                    var selecting by remember(book.scope, book.query) { mutableStateOf(false) }
                    var chosen by remember(book.scope, book.query) { mutableStateOf(emptySet<String>()) }
                    var dialog by remember(book.scope, book.query) { mutableStateOf("") }
                    fun finish() { dialog = ""; chosen = emptySet(); selecting = false }
                    fun start(ids: Set<String>) {
                        if (current != null) book.closeNote()
                        chosen = ids
                        selecting = true
                    }
                    BackHandler(selecting) { finish() }
                    val indexed by produceState(emptySet<String>(), book.query, book.db) {
                        value = emptySet()
                        value = book.search(book.query)
                    }
                    val rows = remember(book.db, book.scope, book.query, indexed, membership) {
                        book.db.notes.filter {
                            it.deleted == (book.scope == "trash") &&
                                (book.scope in listOf("", "trash") || it.text("folder") == book.scope ||
                                    (active != null && it.id in membership[book.scope].orEmpty())) &&
                                (it.id in indexed || it.plain.contains(book.query.trim(), true))
                        }.sortedByDescending { stamp(it) }
                    }
                    val visible = remember(rows) { rows.map { it.id }.toSet() }
                    val selected = chosen.intersect(visible)
                    val trash = book.scope == "trash"
                    if (selecting) {
                        Row(Modifier.fillMaxWidth().height(48.dp), verticalAlignment = Alignment.CenterVertically) {
                            TextButton({ chosen = if (selected == visible) emptySet() else visible }) {
                                Text(if (selected == visible) "선택 해제" else "전체 선택")
                            }
                            Spacer(Modifier.weight(1f))
                            Text("${selected.size}개 선택")
                            Spacer(Modifier.weight(1f))
                            TextButton({ finish() }) { Text("취소") }
                        }
                    } else {
                        Row(Modifier.fillMaxWidth().height(48.dp), verticalAlignment = Alignment.CenterVertically) {
                            if (!wide) TextButton({ folders = true }) {
                                Icon(Icons.Outlined.ChevronLeft, null)
                                Text("폴더", fontSize = 17.sp)
                            }
                            Spacer(Modifier.weight(1f))
                            if (active != null) ActionIcon(Icons.Outlined.Tune, "스마트 폴더 편집") {
                                editingRule = true
                                dialogRule = SmartFolder(active)
                            }
                            TextButton({ start(emptySet()) }, enabled = rows.isNotEmpty()) { Text("선택") }
                            if (book.enabled && !book.busy && current == null)
                                ActionIcon(Icons.Outlined.Refresh, "지금 동기화") { book.sync() }
                            if (!wide) ActionIcon(Icons.Outlined.Settings, "동기화 설정") { if (book.selected != null) book.closeNote(); settings = true }
                        }
                    }
                    Heading(when (book.scope) {
                        "" -> "모든 메모"
                        "trash" -> "최근 삭제된 항목"
                        else -> active?.text("name") ?: book.db.folders.find { it.id == book.scope }?.text("name") ?: "메모"
                    })
                    if (!selecting) Search(book)
                    if (dialog == "move") {
                        val foldersByID = book.db.folders.associateBy { it.id }
                        val sources = rows.filter { it.id in selected }.map { it.text("folder") }.toSet()
                        AlertDialog(onDismissRequest = { dialog = "" },
                            title = { Text("${selected.size}개 메모 이동") },
                            text = { LazyColumn(Modifier.heightIn(max = 420.dp)) {
                                for (dest in foldersByID.values) item(key = dest.id) {
                                    val path = generateSequence(dest) { foldersByID[it.text("parent")] }
                                        .map { it.text("name") }.toList().asReversed().joinToString(" › ")
                                    TextButton({
                                        book.applySelection(selected, dest.id)
                                        finish()
                                    }, enabled = selected.isNotEmpty() && (trash || sources != setOf(dest.id)),
                                        modifier = Modifier.fillMaxWidth()) {
                                        Text(path, Modifier.fillMaxWidth())
                                    }
                                }
                            } }, confirmButton = { TextButton({ dialog = "" }) { Text("취소") } })
                    } else if (dialog == "delete") {
                        AlertDialog(onDismissRequest = { dialog = "" },
                            title = { Text("메모 ${selected.size}개를 " + if (trash) "영구 삭제할까요?" else "삭제할까요?") },
                            text = { Text(if (trash) "영구 삭제한 메모는 복구할 수 없습니다." else "최근 삭제된 항목으로 이동합니다.") },
                            confirmButton = { TextButton({
                                book.applySelection(selected, null)
                                finish()
                            }, enabled = selected.isNotEmpty()) { Text(if (trash) "영구 삭제" else "삭제", color = colors.error) } },
                            dismissButton = { TextButton({ dialog = "" }) { Text("취소") } })
                    }
                    val today = LocalDate.now()
                    val grouped = rows.groupBy { section(it, today) }.toSortedMap(compareBy { sections.indexOf(it) })
                    LaunchedEffect(book.query, book.scope) { scroll.scrollToItem(0) }
                    if (rows.isEmpty()) Empty(Modifier.weight(1f).fillMaxWidth(),
                        if (book.query.isBlank()) "메모 없음" else "검색 결과 없음")
                    else LazyColumn(Modifier.weight(1f).padding(horizontal = 14.dp), state = scroll,
                        contentPadding = PaddingValues(bottom = 16.dp)) {
                        grouped.forEach { (title, entries) ->
                            item { Label(title) }
                            itemsIndexed(entries, key = { _, n -> n.id }) { index, n ->
                                val top = if (index == 0) 13.dp else 0.dp
                                val bottom = if (index == entries.lastIndex) 13.dp else 0.dp
                                val active = if (selecting) n.id in selected else book.selected == n.id
                                Column(Modifier.clip(RoundedCornerShape(top, top, bottom, bottom))
                                    .background(if (active) colors.secondaryContainer else colors.surface)
                                    .combinedClickable(
                                        onLongClick = { if (!selecting) start(setOf(n.id)) },
                                        onClick = {
                                            if (!selecting) book.selected = n.id
                                            else chosen = if (active) selected - n.id else selected + n.id
                                        }).padding(start = 16.dp)) {
                                    Row(verticalAlignment = Alignment.CenterVertically) {
                                        if (selecting) Checkbox(active, null, Modifier.padding(end = 12.dp))
                                        NoteRow(n, today)
                                    }
                                    if (index < entries.lastIndex) HorizontalDivider(thickness = 0.5.dp)
                                }
                            }
                        }
                    }
                    if (selecting) Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp),
                        horizontalArrangement = Arrangement.SpaceBetween) {
                        TextButton({ dialog = "move" }, enabled = selected.isNotEmpty()) {
                            Icon(Icons.Outlined.Folder, null)
                            Text(" 이동")
                        }
                        TextButton({ dialog = "delete" }, enabled = selected.isNotEmpty()) {
                            Icon(Icons.Outlined.Delete, null)
                            Text(if (trash) " 영구 삭제" else " 삭제")
                        }
                    } else Bar("메모 ${rows.size}개", if (book.scope == "trash") null else Icons.Outlined.EditNote,
                        "새 메모") { book.create() }
                }
                if (wide) VerticalDivider()
            }
            if (wide || current != null) {
                Column(Modifier.weight(1f).fillMaxHeight().background(colors.surface)) {
                    if (current == null) Empty(Modifier.fillMaxSize(), "메모를 선택하세요")
                    else key(current.id) { Editor(book, current) }
                }
            }
        }
    }
    dialogRule?.let { rule ->
        SmartFolderDialog(book.db, rule, editingRule, dismiss = { dialogRule = null },
            save = {
                if (book.selected != null) book.closeNote()
                book.saveSmart(it, editingRule)
                folders = false
                dialogRule = null
            }, remove = {
                book.removeSmart(rule.id)
                dialogRule = null
                folders = true
            })
    }
}

@Composable
private fun Heading(text: String) {
    Text(text, Modifier.padding(start = 18.dp, end = 12.dp, bottom = 12.dp), fontWeight = FontWeight.Bold,
        fontSize = 31.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
}

@Composable
private fun Label(title: String) {
    Text(title, Modifier.padding(start = 4.dp, top = 18.dp, bottom = 9.dp),
        fontSize = 20.sp, fontWeight = FontWeight.Bold)
}

@Composable
private fun Empty(modifier: Modifier, text: String) {
    Box(modifier, contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(Icons.Outlined.Description, null, Modifier.size(48.dp), tint = colors.outline)
            Text(text, Modifier.padding(top = 12.dp), color = colors.onSurfaceVariant)
        }
    }
}

@Composable
private fun Bar(text: String, icon: ImageVector?, label: String, click: () -> Unit) {
    HorizontalDivider(thickness = 0.5.dp)
    Box(Modifier.fillMaxWidth().height(54.dp).padding(horizontal = 8.dp)) {
        Text(text, Modifier.align(Alignment.Center).padding(horizontal = 40.dp),
            fontSize = 12.sp, color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
        if (icon != null) IconButton(click, Modifier.align(Alignment.CenterEnd)) {
            Icon(icon, label, Modifier.size(29.dp), tint = colors.primary)
        }
    }
}

@Composable
private fun ColumnScope.FolderList(book: Notebook, wide: Boolean, membership: Map<String, Set<String>>, open: (String) -> Unit) {
    val groups = book.db.folders.groupBy { it.text("parent") }
    val counts = book.db.notes.filterNot { it.deleted }.groupingBy { it.text("folder") }.eachCount()
    val rows = buildList {
        val stack = ArrayDeque(groups[""].orEmpty().reversed().map { it to 0 })
        while (stack.isNotEmpty()) {
            val (folder, depth) = stack.removeLast()
            add(folder to depth)
            groups[folder.id].orEmpty().asReversed().forEach { stack.addLast(it to depth + 1) }
        }
    }
    LazyColumn(Modifier.weight(1f).padding(horizontal = 14.dp)) {
        item { Label(androidx.compose.ui.res.stringResource(R.string.app_name)) }
        item {
            Column(Modifier.clip(groupShape).background(colors.surface)) {
                @Composable fun entry(id: String, title: String, icon: ImageVector, count: Int, depth: Int = 0) {
                    Row(Modifier.fillMaxWidth().background(if (wide && id == book.scope) colors.secondaryContainer else colors.surface)
                        .clickable { open(id) }.padding(start = (13 + depth.coerceAtMost(4) * 14).dp,
                            end = 9.dp, top = 13.dp, bottom = 13.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(icon, null, tint = colors.primary, modifier = Modifier.size(24.dp))
                        Text(title, Modifier.weight(1f).padding(horizontal = 9.dp),
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(count.toString(), color = colors.onSurfaceVariant, fontSize = 14.sp)
                        if (!wide) Icon(Icons.Outlined.ChevronRight, null, tint = colors.outline)
                    }
                    if (id != "trash") HorizontalDivider(Modifier.padding(start = 46.dp), thickness = 0.5.dp)
                }
                entry("", "모든 메모", Icons.Outlined.FolderCopy, counts.values.sum())
                rows.forEach { (f, depth) ->
                    entry(f.id, f.text("name"), Icons.Outlined.Folder, counts[f.id] ?: 0, depth)
                }
                book.db.smartFolders.forEach { rule ->
                    entry(rule.id, rule.text("name"), Icons.Outlined.FolderSpecial, membership[rule.id]?.size ?: 0)
                }
                entry("trash", "최근 삭제된 항목", Icons.Outlined.Delete, book.db.notes.count { it.deleted })
            }
        }
    }
}

@Composable
private fun Search(book: Notebook) {
    Row(Modifier.padding(horizontal = 14.dp).fillMaxWidth().background(colors.onSurface.copy(alpha = .07f), groupShape)
        .height(41.dp).padding(start = 10.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Outlined.Search, null, Modifier.size(21.dp), tint = colors.outline)
        BasicTextField(book.query, { book.query = it }, Modifier.weight(1f).padding(horizontal = 6.dp),
            singleLine = true, cursorBrush = SolidColor(colors.primary),
            textStyle = MaterialTheme.typography.bodyLarge.copy(color = colors.onSurface),
            decorationBox = { field ->
                if (book.query.isEmpty()) Text("검색", color = colors.outline)
                field()
            })
        if (book.query.isNotEmpty()) ActionIcon(Icons.Outlined.Cancel, "검색 지우기") { book.query = "" }
    }
}

private val sections = listOf("고정됨", "오늘", "어제", "지난 7일", "지난 30일", "이전")
private fun stamp(n: JsonObject) = n[if (n.deleted) "deleted" else "updated"].asDouble
private fun date(n: JsonObject) = Instant.ofEpochSecond(stamp(n).toLong() + APPLE_EPOCH).atZone(ZoneId.systemDefault())
internal fun section(n: JsonObject, today: LocalDate): String {
    val days = today.toEpochDay() - date(n).toLocalDate().toEpochDay()
    return sections[when {
        !n.deleted && n["pinned"].asBoolean -> 0
        days <= 0 -> 1
        days == 1L -> 2
        days <= 7 -> 3
        days <= 30 -> 4
        else -> 5
    }]
}

@Composable
private fun NoteRow(n: JsonObject, today: LocalDate) {
    val lines = remember(n["document"]) {
        n.plain.lineSequence().filter { it.isNotBlank() }.take(2)
            .map { it.take(200) }.toList()
    }
    val time = date(n)
    val pattern = if (time.toLocalDate() == today) "HH:mm" else "yy. M. d."
    Column(Modifier.fillMaxWidth().padding(top = 11.dp, bottom = 12.dp, end = 12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(lines.firstOrNull()?.ifBlank { null } ?: "새로운 메모", Modifier.weight(1f), maxLines = 1,
                overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
            if (n.published) Icon(Icons.Outlined.CheckCircle, "게시됨", Modifier.size(16.dp), tint = colors.primary)
            if (n.getAsJsonArray("attachments").size() > 0) Icon(Icons.Outlined.AttachFile, "첨부", Modifier.size(16.dp))
        }
        Text(time.format(DateTimeFormatter.ofPattern(pattern)) + "   " + (lines.getOrNull(1) ?: "추가 텍스트 없음"),
            fontSize = 14.sp, color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}
