package com.inkblot.notes

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.google.gson.JsonArray
import com.google.gson.JsonObject
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.temporal.ChronoUnit
import uniffi.inkcore.documentContains

// These strings are the persisted values of macOS Criterion.
internal val smartConditions = listOf("고정됨", "첨부 파일", "미완료 항목", "완료 항목", "표",
    "태그", "스케치", "오늘 수정", "지난 7일 수정", "지난 30일 수정")
internal val JsonObject.smartFolders get() = getAsJsonArray("smart").map { it.asJsonObject }
private fun JsonObject.strings(key: String) = get(key)?.takeIf { it.isJsonArray }
    ?.asJsonArray?.map { it.asString }.orEmpty()

internal data class SmartFolder(
    val id: String, val name: String, val query: String, val conditions: List<String>, val any: Boolean
) {
    constructor(rule: JsonObject) : this(rule.id, rule.text("name"), rule.text("query"),
        rule.strings("conditions"), rule.text("any").toBoolean())

    val valid get() = name.isNotBlank() && (query.isNotBlank() || conditions.isNotEmpty()) &&
        conditions.all { it in smartConditions }

    fun json() = JsonObject().apply {
        require(valid)
        addProperty("id", this@SmartFolder.id)
        addProperty("name", name.trim())
        addProperty("query", query.trim())
        addProperty("any", any)
        add("conditions", JsonArray().apply { conditions.forEach { add(it) } })
    }

    private val terms = query.split(Regex("\\s+")).filter { it.isNotEmpty() }
    fun matches(note: SmartNote): Boolean {
        if (note.item.deleted) return false
        fun word(term: String) = if (term.startsWith('#') && term.length > 1)
            note.tags.any { it.equals(term.drop(1), true) } else note.search.contains(term, true)
        return if (any) terms.any(::word) || conditions.any(note::accepts)
            else terms.all(::word) && conditions.all(note::accepts)
    }
}

internal class SmartNote(val item: JsonObject, private val today: LocalDate) {
    private val body by lazy { item.plain }
    private val assigned by lazy { item.strings("assignedTags") }
    private val attachments = item.getAsJsonArray("attachments")
    val tags by lazy {
        assigned + body.split(Regex("\\s+")).filter { it.matches(tagPattern) }.map { it.drop(1) }
    }
    val search by lazy { buildString {
        append(body)
        assigned.forEach { append("\n#").append(it) }
        attachments.forEach { append('\n').append(it.asJsonObject.text("name")).append('\n').append(it.asJsonObject.text("recognized")) }
    } }
    private val days by lazy {
        val date = Instant.ofEpochMilli(((item["updated"].asDouble + APPLE_EPOCH) * 1000).toLong())
            .atZone(ZoneId.systemDefault()).toLocalDate()
        ChronoUnit.DAYS.between(date, today)
    }
    private val features = mutableMapOf<String, Boolean>()
    fun accepts(condition: String): Boolean = features.getOrPut(condition) {
        when (condition) {
            "고정됨" -> item["pinned"].asBoolean
            "첨부 파일" -> attachments.size() > 0
            "스케치" -> attachments.any { it.asJsonObject["strokes"]?.isJsonArray == true }
            "태그" -> tags.isNotEmpty()
            "미완료 항목" -> documentContains(item.document, "task")
            "완료 항목" -> documentContains(item.document, "done")
            "표" -> documentContains(item.document, "table")
            "오늘 수정" -> days < 1
            "지난 7일 수정" -> days < 7
            "지난 30일 수정" -> days < 30
            else -> false
        }
    }
    companion object {
        private val tagPattern = Regex("#[\\p{L}\\p{N}_-]+")
    }
}

internal fun JsonObject.smartMembership(today: LocalDate): Map<String, Set<String>> {
    val rules = smartFolders.map(::SmartFolder)
    if (rules.isEmpty()) return emptyMap()
    val matches = rules.associate { it.id to mutableSetOf<String>() }
    for (item in notes) {
        val candidate = SmartNote(item, today)
        for (rule in rules) if (rule.matches(candidate)) matches.getValue(rule.id).add(item.id)
    }
    return matches
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun SmartFolderDialog(db: JsonObject, initial: SmartFolder, editing: Boolean,
                               dismiss: () -> Unit, save: (SmartFolder) -> Unit, remove: () -> Unit) {
    var rule by remember(initial.id) { mutableStateOf(initial) }
    var deleting by remember { mutableStateOf(false) }
    if (deleting) {
        AlertDialog(onDismissRequest = { deleting = false }, title = { Text("스마트 폴더를 삭제할까요?") },
            text = { Text("메모는 그대로 유지됩니다.") },
            confirmButton = { TextButton(remove) { Text("삭제", color = MaterialTheme.colorScheme.error) } },
            dismissButton = { TextButton({ deleting = false }) { Text("취소") } })
        return
    }
    val duplicate = (db.folders + db.smartFolders).any { it.id != rule.id && it.text("name") == rule.name.trim() }
    AlertDialog(onDismissRequest = dismiss, title = { Text(if (editing) "스마트 폴더 편집" else "새 스마트 폴더") },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(rule.name, { rule = rule.copy(name = it) }, singleLine = true, label = { Text("이름") },
                    isError = duplicate)
                if (duplicate) Text("이미 사용 중인 이름입니다.", color = MaterialTheme.colorScheme.error)
                OutlinedTextField(rule.query, { rule = rule.copy(query = it) }, singleLine = true,
                    label = { Text("검색어나 #태그") })
                Text("검색어를 입력하거나 조건을 하나 이상 선택하세요.", style = MaterialTheme.typography.bodySmall)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    FilterChip(!rule.any, { rule = rule.copy(any = false) }, { Text("모두 충족") })
                    FilterChip(rule.any, { rule = rule.copy(any = true) }, { Text("하나 이상") })
                }
                HorizontalDivider()
                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    smartConditions.forEach { condition ->
                        val checked = condition in rule.conditions
                        FilterChip(checked, {
                            rule = rule.copy(conditions = if (checked) rule.conditions - condition else rule.conditions + condition)
                        }, { Text(condition) })
                    }
                }
                if (editing) TextButton({ deleting = true }) { Text("스마트 폴더 삭제", color = MaterialTheme.colorScheme.error) }
            }
        }, confirmButton = {
            TextButton({ save(rule) }, enabled = rule.valid && !duplicate) { Text(if (editing) "저장" else "만들기") }
        }, dismissButton = { TextButton(dismiss) { Text("취소") } })
}
