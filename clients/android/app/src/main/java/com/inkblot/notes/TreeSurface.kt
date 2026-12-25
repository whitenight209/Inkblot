package com.inkblot.notes

import androidx.compose.foundation.*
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
internal fun projectTree(frame: TreeFrame, accent: Color): TransformedText {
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
            reverse.add(i)
            if (i < frame.text.length) append(frame.text[i])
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
    fun accept(next: TreeFrame, input: TextFieldValue? = null) {
        if (next.document != frame.document) {
            book.change(item.id) { add("document", JsonParser.parseString(next.document)) }
        }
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
    val accent = MaterialTheme.colorScheme.primary
    val projection = remember(frame, accent) { projectTree(frame, accent) }
    Column(Modifier.fillMaxSize()) {
        BasicTextField(value, { input ->
            if (input.text == frame.text) value = input
            else if (!locked) try {
                accept(engine.input(input.text, input.selection.end.toUInt()), input)
            } catch (_: uniffi.inkcore.Failure) { error = "표의 경계는 블록 메뉴에서 편집하세요." }
        }, Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(18.dp).focusRequester(focus),
            readOnly = locked,
            cursorBrush = SolidColor(accent),
            textStyle = MaterialTheme.typography.bodyLarge.copy(fontSize = 18.sp, lineHeight = 30.sp,
                color = MaterialTheme.colorScheme.onSurface),
            visualTransformation = VisualTransformation { raw ->
                if (raw.text == frame.text) projection else TransformedText(raw, OffsetMapping.Identity)
            },
            decorationBox = { field ->
                Box {
                    if (value.text.isEmpty() && !locked) Text("메모", color = MaterialTheme.colorScheme.outline)
                    field()
                }
            })
        if (!locked) {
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
        Attachments(book, item, !locked)
    }
    link?.let { address ->
        AlertDialog(onDismissRequest = { link = null }, title = { Text("링크") },
            text = { OutlinedTextField(address, { link = it }, singleLine = true) },
            confirmButton = { TextButton({ action("link", address); link = null }) { Text("적용") } })
    }
}
