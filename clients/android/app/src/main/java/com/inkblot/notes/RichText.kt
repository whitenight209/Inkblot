package com.inkblot.notes

import androidx.compose.ui.text.*
import androidx.compose.ui.text.font.*
import androidx.compose.ui.text.input.*
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.sp

private val heading = Regex("^(#{1,6}) ")
private val check = Regex("""^[-*+] \[([ xX])] """)
private val inline = Regex("""(\*\*|~~|`)(.+?)\1|<u>(.+?)</u>|\*([^*]+)\*""")
private val blockPrefix = Regex("""^(?:#{1,6} |[-*+] \[[ xX]] |[-*+] |> )""")

// The text field owns the original Markdown, including the IME's composing range.
// Only the visual projection hides delimiters. All offsets are UTF-16 boundaries.
fun displayText(source: String): TransformedText {
    val hidden = BooleanArray(source.length)
    val chars = source.toCharArray()
    val spans = mutableListOf<AnnotatedString.Range<SpanStyle>>()
    var start = 0
    var fenced = false
    for (line in source.lineSequence()) {
        val end = start + line.length
        fun hide(a: Int, b: Int) { hidden.fill(true, start + a, start + b) }
        fun style(from: Int, to: Int, span: SpanStyle) {
            spans.add(AnnotatedString.Range(span, start + from, start + to))
        }
        val h = heading.find(line)
        val task = check.find(line)
        val fence = line.startsWith("```")
        when {
            fence || fenced -> style(0, line.length, SpanStyle(fontFamily = FontFamily.Monospace))
            h != null -> {
                hide(0, h.value.length)
                val size = when (h.groupValues[1].length) { 1 -> 28; 2 -> 23; else -> 20 }
                style(0, line.length, SpanStyle(fontSize = size.sp, fontWeight = FontWeight.Bold))
            }
            task != null -> {
                chars[start] = if (task.groupValues[1] == " ") '○' else '☑'
                hide(1, 5)
            }
            line.startsWith("- ") -> chars[start] = '•'
        }
        if (!fenced && !fence) {
            for (match in inline.findAll(line)) {
                val group = match.groups[2] ?: match.groups[3] ?: match.groups[4] ?: continue
                val from = group.range.first
                val to = group.range.last + 1
                hide(match.range.first, from)
                hide(to, match.range.last + 1)
                style(from, to, when (match.groupValues[1]) {
                    "**" -> SpanStyle(fontWeight = FontWeight.Bold)
                    "~~" -> SpanStyle(textDecoration = TextDecoration.LineThrough)
                    "`" -> SpanStyle(fontFamily = FontFamily.Monospace)
                    else -> if (match.groups[3] != null) SpanStyle(textDecoration = TextDecoration.Underline)
                        else SpanStyle(fontStyle = FontStyle.Italic)
                })
            }
        }
        if (fence) fenced = !fenced
        start = end + 1
        if (source.getOrNull(end) == '\r' && source.getOrNull(start) == '\n') start++
    }
    val forward = IntArray(source.length + 1)
    val reverse = IntArray(source.length + 1)
    val text = buildAnnotatedString {
        for (i in chars.indices) {
            if (!hidden[i]) append(chars[i])
            forward[i + 1] = length
            reverse[length] = i + 1
        }
        for (span in spans) addStyle(span.item, forward[span.start], forward[span.end])
    }
    return TransformedText(text, object : OffsetMapping {
        override fun originalToTransformed(offset: Int) = forward[offset]
        override fun transformedToOriginal(offset: Int) = reverse[offset]
    })
}

fun TextFieldValue.block(prefix: String): TextFieldValue {
    val start = text.substring(0, selection.min).lastIndexOf('\n') + 1
    val old = blockPrefix.find(text.substring(start))?.value.orEmpty()
    val replacement = when {
        prefix == "- [ ] " && old == "- [ ] " -> "- [x] "
        prefix == "- [ ] " && old == "- [x] " -> "- [ ] "
        old == prefix -> ""
        else -> prefix
    }
    val caret = maxOf(start + replacement.length, selection.max + replacement.length - old.length)
    return TextFieldValue(text.replaceRange(start, start + old.length, replacement), TextRange(caret))
}

fun TextFieldValue.wrap(open: String, close: String = open): TextFieldValue {
    val a = selection.min
    val b = selection.max
    val inner = text.substring(a, b)
    val unwrap = text.take(a).endsWith(open) && text.substring(b).startsWith(close)
    return if (unwrap) TextFieldValue(text.replaceRange(a - open.length, b + close.length, inner),
        TextRange(a - open.length, b - open.length))
    else TextFieldValue(text.replaceRange(a, b, open + inner + close), TextRange(a + open.length, b + open.length))
}

fun TextFieldValue.table(): TextFieldValue {
    // A table directly after a list is otherwise parsed as part of the last item.
    val before = text.take(selection.min)
    val prefix = when {
        before.isEmpty() || before.endsWith("\n\n") -> ""
        before.endsWith("\n") -> "\n"
        else -> "\n\n"
    }
    val table = prefix + "| 열 1 | 열 2 |\n| --- | --- |\n|   |   |\n\n"
    return TextFieldValue(text.replaceRange(selection.min, selection.max, table),
        TextRange(selection.min + prefix.length + 2, selection.min + prefix.length + 5))
}

fun continueList(old: TextFieldValue, next: TextFieldValue): TextFieldValue {
    val pos = old.selection.start
    if (!old.selection.collapsed || next.text.length != old.text.length + 1 ||
        next.text.getOrNull(pos) != '\n' || next.selection.start != pos + 1) return next
    val line = old.text.take(pos).substringAfterLast('\n')
    val prefix = blockPrefix.find(line)?.value ?: return next
    if (prefix.startsWith("#")) return next
    if (line == prefix) return old.block("")
    val marker = if (prefix.contains('[')) "- [ ] " else prefix
    return TextFieldValue(next.text.replaceRange(pos + 1, pos + 1, marker), TextRange(pos + 1 + marker.length))
}
