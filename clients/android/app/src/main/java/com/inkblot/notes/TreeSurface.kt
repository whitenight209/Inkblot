package com.inkblot.notes

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.ClipboardManager
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import kotlin.math.roundToInt
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.Alignment
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.*
import androidx.compose.ui.text.font.*
import androidx.compose.ui.text.input.*
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.*
import com.google.gson.JsonObject
import com.google.gson.JsonParser
import uniffi.inkcore.TreeEditor
import uniffi.inkcore.TreeFrame

// Visual prefixes never enter IME text or the document.
internal fun projectTree(frame: TreeFrame, accent: Color, links: List<WebLink> = frame.webLinks(),
                         titles: Map<String, String?> = emptyMap()): TransformedText {
    val embeds = links.filter { it.mode != LinkMode.URL }.associateBy { it.from }
    val prefixes = frame.runs.filter { it.style in setOf("taskList","orderedList","bulletList","blockquote","horizontalRule") }
        .associate { it.start.toInt() to (it.value + "  ") }
    val forward = IntArray(frame.text.length + 1)
    val reverse = ArrayList<Int>()
    val styled = buildAnnotatedString {
        for (i in 0..frame.text.length) {
            prefixes[i]?.let { label ->
                repeat(label.length) { reverse.add(i) }
                withStyle(SpanStyle(color = accent)) { append(label) }
            }
            forward[i] = length
            val link = embeds[i]
            if (link == null) {
                reverse.add(i)
                if (i < frame.text.length) append(frame.text[i])
            } else {
                // Three lines reserve space for the overlay. IME and core see a single character.
                if (link.mode == LinkMode.CARD) {
                    if (i > 0 && frame.text[i - 1] != '\n') append('\n')
                    append("\u200b\n\u200b\n\u200b")
                    if (i + 1 < frame.text.length && frame.text[i + 1] != '\n') append('\n')
                } else {
                    val label = (titles[link.href] ?: link.fallback).replace(Regex("\\s+"), " ")
                    val short = if (label.codePointCount(0, label.length) > 26)
                        label.substring(0, label.offsetByCodePoints(0, 25)) + "…" else label
                    withStyle(SpanStyle(color = accent, background = accent.copy(alpha = .11f),
                        fontSize = 16.sp, fontWeight = FontWeight.Medium)) {
                        append(if (link.video == null) " ↗ " else " ▶ ")
                        append(short)
                        append(' ')
                    }
                }
                val count = length - forward[i]
                repeat(count) { reverse.add(if (it * 2 < count) i else i + 1) }
            }
        }
        for (run in frame.runs) {
            val style = when (run.style) {
                "heading" -> SpanStyle(fontSize = when (run.value) { "1" -> 28.sp; "2" -> 23.sp; else -> 20.sp }, fontWeight = FontWeight.Bold)
                "bold" -> SpanStyle(fontWeight = FontWeight.Bold)
                "italic" -> SpanStyle(fontStyle = FontStyle.Italic)
                "link" -> SpanStyle(color = accent, textDecoration = TextDecoration.Underline)
                "underline" -> SpanStyle(textDecoration = TextDecoration.Underline)
                "strike" -> SpanStyle(textDecoration = TextDecoration.LineThrough)
                "highlight" -> SpanStyle(background = accent.copy(alpha = 0.3f))
                "code", "codeBlock", "table" -> SpanStyle(fontFamily = FontFamily.Monospace, background = accent.copy(alpha = 0.09f))
                else -> continue
            }
            addStyle(style, forward[run.start.toInt()], forward[run.end.toInt()])
        }
    }
    return TransformedText(styled, object : OffsetMapping {
        override fun originalToTransformed(offset: Int) = forward[offset]
        override fun transformedToOriginal(offset: Int) = reverse[offset]
    })
}

@Composable
fun TreeSurface(book: Notebook, item: JsonObject, locked: Boolean) {
    val engine = remember(item.id) { TreeEditor(item.document) }
    DisposableEffect(engine) { onDispose { engine.close() } }
    var frame by remember(engine) { mutableStateOf(engine.snapshot()) }
    var value by remember(engine) { mutableStateOf(TextFieldValue(frame.text)) }
    val focus = remember { FocusRequester() }
    val manager = LocalFocusManager.current
    var link by remember { mutableStateOf<String?>(null) }
    var error by remember { mutableStateOf("") }
    val cache = LocalContext.current.cacheDir
    val scope = rememberCoroutineScope()
    val previews = remember(engine) { LinkPreviews(cache, scope) }
    val links = remember(frame) { frame.webLinks() }
    LaunchedEffect(previews, links) { previews.retain(links) }
    var selected by remember(engine, locked) { mutableStateOf<WebLink?>(null) }
    var playing by remember(engine) { mutableStateOf<WebLink?>(null) }
    var layout by remember(engine) { mutableStateOf<TextLayoutResult?>(null) }
    val clipboard = LocalClipboardManager.current
    val currentCopy by rememberUpdatedState({ data: AnnotatedString ->
        val range = value.selection
        if (data.text.contains('\uFFFC') && data.text == value.text.substring(range.min, range.max))
            AnnotatedString(copyLinks(value.text, range, links)) else data
    })
    val editorClipboard = remember(clipboard) {
        object : ClipboardManager by clipboard {
            override fun setText(annotatedString: AnnotatedString) = clipboard.setText(currentCopy(annotatedString))
        }
    }
    fun accept(next: TreeFrame, input: TextFieldValue? = null) {
        if (next.document != frame.document) {
            book.change(item.id) { add("document", JsonParser.parseString(next.document)) }
        }
        selected = null
        frame = next
        value = input ?: TextFieldValue(next.text, TextRange(next.caret.toInt()))
        error = ""
    }
    fun action(op: String, arg: String = "") {
        if (locked) return
        try {
            val selection = value.selection
            val next = engine.command(op, selection.min.toUInt(), selection.max.toUInt(), arg)
            accept(next, if (next.text == value.text && op !in setOf("undo","redo","up","down"))
                TextFieldValue(next.text, selection) else null)
        } catch (_: uniffi.inkcore.Failure) { error = "선택한 위치에서는 적용할 수 없습니다." }
    }
    fun changeLink(op: String, target: WebLink, mode: LinkMode): Boolean {
        if (locked || (target.table && mode == LinkMode.CARD)) return false
        return try {
            val next = engine.command(op, target.from.toUInt(), target.to.toUInt(),
                target.spec(mode, previews.results[target.href]?.title))
            accept(next)
            if (op != "removeLink") {
                selected = next.webLinks().firstOrNull { it.from == target.from && it.href == target.href }
                if (mode != LinkMode.URL) selected?.let { previews.load(it, network = true) }
            }
            true
        } catch (_: uniffi.inkcore.Failure) { false }
    }
    val accent = MaterialTheme.colorScheme.primary
    val titles = previews.results.mapValues { it.value.title }
    val projection = remember(frame, accent, titles) { projectTree(frame, accent, links, titles) }
    val density = LocalDensity.current
    BackHandler(selected != null && playing == null) { selected = null }
    playing?.let { LinkPlayer(it) { playing = null } }
    Column(Modifier.fillMaxSize()) {
        CompositionLocalProvider(LocalClipboardManager provides editorClipboard) {
        BasicTextField(value, { input ->
            if (input.text == frame.text) {
                if (input.selection != value.selection) selected = null
                value = input
            } else if (!locked) try {
                val pasted = frame.pastedLink(value, input)
                if (pasted == null || !changeLink("pasteLink", pasted, pasted.mode)) {
                    val next = engine.input(input.text, input.selection.end.toUInt())
                    accept(next, input.takeIf { next.text == it.text })
                }
            } catch (_: uniffi.inkcore.Failure) { error = "표의 경계는 블록 메뉴에서 편집하세요." }
        }, Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(18.dp).focusRequester(focus),
            readOnly = locked,
            cursorBrush = SolidColor(accent),
            textStyle = MaterialTheme.typography.bodyLarge.copy(fontSize = 18.sp, lineHeight = 30.sp,
                color = MaterialTheme.colorScheme.onSurface),
            visualTransformation = VisualTransformation { raw ->
                if (raw.text == frame.text) projection else TransformedText(raw, OffsetMapping.Identity)
            },
            onTextLayout = { layout = it },
            decorationBox = { field ->
                val result = layout?.takeIf { it.layoutInput.text == projection.text }
                Box(Modifier.fillMaxWidth().pointerInput(result, links) {
                    if (result == null || links.isEmpty()) return@pointerInput
                    awaitEachGesture {
                        val down = awaitFirstDown(false, PointerEventPass.Initial)
                        val point = down.position
                        if (point.y >= result.size.height) return@awaitEachGesture
                        val offset = result.getOffsetForPosition(point)
                        val target = links.firstOrNull { l ->
                            if (l.mode == LinkMode.CARD) return@firstOrNull false
                            val start = projection.offsetMapping.originalToTransformed(l.from)
                            val end = projection.offsetMapping.originalToTransformed(l.to)
                            offset in start..end && listOf(offset, offset - 1).any {
                                it in start until end && result.getBoundingBox(it).contains(point)
                            }
                        } ?: return@awaitEachGesture
                        do {
                            val change = awaitPointerEvent(PointerEventPass.Initial).changes.first()
                            if ((change.position - point).getDistance() > viewConfiguration.touchSlop) break
                            if (!change.pressed) {
                                if (change.uptimeMillis - down.uptimeMillis < viewConfiguration.longPressTimeoutMillis) {
                                    change.consume()
                                    selected = target
                                }
                                break
                            }
                        } while (true)
                    }
                }) {
                    if (value.text.isEmpty() && !locked) Text("메모", color = MaterialTheme.colorScheme.outline)
                    field()
                    if (result != null) Box(Modifier.matchParentSize()) {
                        for (card in links.filter { it.mode == LinkMode.CARD }) {
                            val start = projection.offsetMapping.originalToTransformed(card.from)
                            val line = result.getLineForOffset(start + if (projection.text[start] == '\n') 1 else 0)
                            val y = result.getLineTop(line)
                            val height = result.getLineBottom(minOf(line + 2, result.lineCount - 1)) - y
                            LinkCard(card, previews.results[card.href], selected == card,
                                Modifier.offset { IntOffset(0, y.roundToInt()) }.fillMaxWidth()
                                    .height(with(density) { height.toDp() }),
                                { selected = card }, { playing = card })
                        }
                    }
                }
            })
        }
        val active = selected
        if (active != null) {
            HorizontalDivider()
            LinkControls(active, locked, previews.loading[active.href] == true,
                onMode = { if (it != active.mode) changeLink("displayLink", active, it) },
                remove = { changeLink("removeLink", active, active.mode) },
                refresh = { previews.load(active, network = true, refresh = true) },
                play = { playing = active }, close = { selected = null })
        } else if (!locked) {
            LaunchedEffect(engine) { if (frame.text.isEmpty()) focus.requestFocus() }
            if (error.isNotEmpty()) Text(error, color = MaterialTheme.colorScheme.error)
            HorizontalDivider()
            val slash = value.selection.collapsed &&
                value.text.take(value.selection.start).substringAfterLast('\n') == "/"
            Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),verticalAlignment = Alignment.CenterVertically) {
                if (!slash) {
                    IconButton({ action("undo") }, enabled = frame.canUndo) { Icon(Icons.Outlined.Undo,"실행 취소") }
                    IconButton({ action("redo") }, enabled = frame.canRedo) { Icon(Icons.Outlined.Redo,"다시 실행") }
                    ActionIcon(Icons.Outlined.Checklist,"체크리스트 전환") { action("task") }
                    ActionIcon(Icons.Outlined.FormatBold,"굵게") { action("bold") }
                    ActionIcon(Icons.Outlined.FormatItalic,"기울임") { action("italic") }
                    ActionIcon(Icons.Outlined.FormatUnderlined,"밑줄") { action("underline") }
                    ActionIcon(Icons.Outlined.Link,"선택한 텍스트에 링크 추가") { link = "https://" }
                }
                for ((label, op) in listOf("제목" to "title","머리말" to "heading","본문" to "paragraph",
                    "체크" to "task","목록" to "bullet","번호" to "number","표" to "table",
                    "행 추가" to "addRow","열 추가" to "addColumn","인용" to "quote",
                    "코드" to "codeBlock","취소선" to "strike","강조" to "highlight",
                    "블록 추가" to "insert","위로" to "up","아래로" to "down","블록 삭제" to "deleteBlock")) {
                    TextButton({
                        if (slash) {
                            val p = value.selection.start - 1
                            accept(engine.input(value.text.removeRange(p,p+1), p.toUInt()))
                        }
                        action(op)
                    }) { Text(label) }
                }
                ActionIcon(Icons.Outlined.KeyboardHide,"키보드 닫기") { manager.clearFocus() }
            }
        }
        if (active == null) Attachments(book, item, !locked)
    }
    link?.let { address ->
        AlertDialog(onDismissRequest = { link = null }, title = { Text("링크") },
            text = { OutlinedTextField(address, { link = it }, singleLine = true) },
            confirmButton = { TextButton({ action("link", address); link = null }) { Text("적용") } })
    }
}
