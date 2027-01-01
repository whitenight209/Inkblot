package com.inkblot.notes

import android.app.Application
import androidx.compose.runtime.*
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.google.gson.JsonArray
import com.google.gson.JsonObject
import com.google.gson.JsonParser
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.io.File

class Notebook(app: Application) : AndroidViewModel(app) {
    private val database = File(app.noBackupFilesDir, "inkblot-v2.db")
    private val previous = listOf("inkblot.db", "inkblot.db-wal", "inkblot.db-shm", "inkblot.db-journal",
        "notebook.json", "notebook.json.bak", "notebook.json.new", "InkblotBlobs").map { File(app.noBackupFilesDir, it) }
    var needsReset by mutableStateOf(!database.exists() && previous.any { it.exists() })
        private set
    private val settings = app.getSharedPreferences("sync", 0)
    private val writes = Mutex()
    private var saveJob: Job? = null
    private var revision = 0L
    private var base: Snapshot? = null
    var db by mutableStateOf(library())
        private set
    var ready by mutableStateOf(false)
    var failure by mutableStateOf("")
    var selected by mutableStateOf<String?>(null)
    var scope by mutableStateOf("")
    var query by mutableStateOf("")
    var endpoint by mutableStateOf(settings.getString("endpoint", "").orEmpty())
    var token = settings.getString("token", "").orEmpty()
    var enabled by mutableStateOf(settings.getBoolean("enabled", false))
    var lastSuccess by mutableLongStateOf(settings.getLong("lastSuccess", 0))
        private set
    var busy by mutableStateOf(false)
    var status by mutableStateOf(if (enabled) "연결 대기" else "이 기기에 저장")
    var problem by mutableStateOf("")

    init { if (!needsReset) open(false) }

    fun reset() {
        if (!needsReset) return
        needsReset = false
        open(true)
    }

    private fun open(reset: Boolean) {
        viewModelScope.launch {
            try {
                val state = withContext(Dispatchers.IO) {
                    if (reset) {
                        check(!database.exists())
                        for (item in previous) if (item.exists()) check(item.deleteRecursively())
                        check(settings.edit().remove("lastSuccess").commit())
                    }
                    if (database.exists()) {
                        val sync = uniffi.inkcore.loadSync(database.path)
                        val state = sync?.let { JsonParser.parseString(it).asJsonObject } ?: JsonObject()
                        state.add("local", JsonParser.parseString(uniffi.inkcore.loadLibrary(database.path)))
                        state
                    } else null
                }
                if (reset) lastSuccess = 0
                if (state != null) {
                    db = state.getAsJsonObject("local").checked()
                    if (state.has("remote")) {
                        base = Snapshot(state.getAsJsonObject("remote").checked(), state.text("tag"))
                        require(state.text("endpoint") == endpoint)
                    }
                }
                if (state == null) persist()
                ready = true
            } catch (_: Exception) {
                failure = "보관함을 열 수 없습니다. 저장 공간과 파일 권한을 확인하세요."
            }
        }
    }

    // Revisions are immutable after publication. A save never races a later edit.
    private suspend fun persist() = writes.withLock {
        val local = db
        val state = JsonObject().apply {
            base?.let {
                add("remote", it.library)
                addProperty("tag", it.tag)
                addProperty("endpoint", endpoint)
            }
        }
        withContext(Dispatchers.IO + NonCancellable) {
            val json = local.toString()
            if (database.exists()) {
                uniffi.inkcore.saveLibrary(database.path, json, state.toString())
            } else {
                val temp = File.createTempFile("migration", ".db", database.parentFile)
                try {
                    uniffi.inkcore.saveLibrary(temp.path, json, state.toString())
                    check(JsonParser.parseString(uniffi.inkcore.loadLibrary(temp.path)) == local)
                    check(temp.renameTo(database))
                } finally { temp.delete() }
            }
        }
        problem = ""
    }

    suspend fun saveBeforeUpdate() {
        check(ready && selected == null && !busy)
        saveJob?.cancelAndJoin()
        persist()
    }

    fun save(delayMs: Long = 0) {
        if (!ready) return
        saveJob?.cancel()
        saveJob = viewModelScope.launch {
            delay(delayMs)
            try { persist() }
            catch (e: CancellationException) { throw e }
            catch (_: Exception) { problem = "저장 실패 · 저장 공간을 확인하세요." }
        }
    }

    private fun replace(next: JsonObject) {
        db = next
        revision++
        if (enabled) status = "동기화 대기"
        save(300)
    }

    internal fun saveSmart(rule: SmartFolder, editing: Boolean) {
        val index = db.smartFolders.indexOfFirst { it.id == rule.id }
        if (!rule.valid || editing != (index >= 0) ||
            (db.folders + db.smartFolders).any { it.id != rule.id && it.text("name") == rule.name.trim() }) return
        val next = db.deepCopy()
        val rules = next.getAsJsonArray("smart")
        if (editing) rules.set(index, rule.json()) else rules.add(rule.json())
        replace(next)
        scope = rule.id
        query = ""
    }

    internal fun removeSmart(id: String) {
        val index = db.smartFolders.indexOfFirst { it.id == id }
        if (index < 0) return
        replace(db.deepCopy().apply { getAsJsonArray("smart").remove(index) })
        if (scope == id) { scope = ""; query = "" }
    }

    suspend fun search(text: String): Set<String> = withContext(Dispatchers.IO) {
        if (text.isBlank() || !database.exists()) emptySet()
        else runCatching { uniffi.inkcore.searchNotes(database.path, text).toSet() }.getOrDefault(emptySet())
    }

    fun create(body: String = "") {
        if (db.smartFolders.any { it.id == scope }) scope = ""
        val item = note(scope.takeIf { id -> db.folders.any { it.id == id } } ?: db.folders.first().id, body)
        replace(db.deepCopy().apply { getAsJsonArray("notes").add(item) })
        selected = item.id
        query = ""
    }

    fun applySelection(ids: Set<String>, folder: String?) {
        try {
            val result = uniffi.inkcore.editSelection(db.toString(), ids.toList(), scope == "trash", folder)
            val next = JsonParser.parseString(result).asJsonObject.checked()
            selected = null
            replace(next)
            save()
            sync()
        } catch (_: uniffi.inkcore.Failure) {
            problem = "목록이 변경되었습니다. 다시 선택하세요."
        }
    }

    fun command(id: String, command: uniffi.inkcore.NoteCommand, folder: String? = null) {
        val current = db.notes.find { it.id == id } ?: return
        val next = try {
            JsonParser.parseString(uniffi.inkcore.changeNote(current.toString(), command, folder)).asJsonObject
        } catch (_: uniffi.inkcore.Failure) {
            status = "메모 상태를 확인하세요."
            return
        }
        change(id, false) {
            keySet().toList().forEach { remove(it) }
            next.entrySet().forEach { add(it.key, it.value) }
        }
    }

    fun change(id: String, content: Boolean = true, edit: JsonObject.() -> Unit) {
        val items = JsonArray()
        for (entry in db.getAsJsonArray("notes")) {
            if (entry.asJsonObject.id != id) items.add(entry)
            else items.add(entry.asJsonObject.deepCopy().apply {
                edit()
                if (content) addProperty("updated", now())
            })
        }
        val next = JsonObject()
        db.entrySet().forEach { (key, value) -> next.add(key, value) }
        next.add("notes", items)
        replace(next)
    }

    fun closeNote() {
        selected = null
        save()
        sync()
    }

    fun configure(url: String, key: String, active: Boolean) {
        check(!busy)
        if (active || url != endpoint || key != token) {
            Sync(url, key)
            require(base == null || url == endpoint) { "기존 보관함은 다른 서버에 연결할 수 없습니다." }
            if (url != endpoint) lastSuccess = 0
            endpoint = url
            token = key
        }
        enabled = active
        settings.edit().putString("endpoint", endpoint).putString("token", token)
            .putBoolean("enabled", enabled).putLong("lastSuccess", lastSuccess).apply()
        status = if (enabled) "연결 대기" else "이 기기에 저장"
        sync()
    }

    // Only merge on the list screen. Opening the editor invalidates an in-flight pull.
    fun sync() {
        if (!ready || !enabled || busy || selected != null) return
        busy = true
        status = "동기화 중…"
        viewModelScope.launch {
            try {
                val client = Sync(endpoint, token)
                val start = revision
                val local = db
                val prior = base
                val (remote, merged) = withContext(Dispatchers.IO) {
                    val remote = client.pull(prior)
                    remote to (remote?.let { merge(local, it.library, prior?.library) } ?: local)
                }
                if (revision != start || selected != null) {
                    status = "동기화 대기"
                    return@launch
                }
                if (remote !== prior || merged != remote?.library) {
                    db = merged
                    base = remote
                    if (scope != "trash" && (db.folders + db.smartFolders).none { it.id == scope }) scope = ""
                    persist()
                    if (merged != remote?.library) {
                        val sent = withContext(Dispatchers.IO) { client.push(merged, remote) }
                        base = sent
                        persist()
                    }
                }
                if (start == revision) {
                    lastSuccess = System.currentTimeMillis()
                    settings.edit().putLong("lastSuccess", lastSuccess).apply()
                }
                status = if (start == revision) "동기화됨" else "동기화 대기"
            } catch (e: Exception) {
                status = when (e.message) {
                    "HTTP 401" -> "인증 실패 · 토큰 확인"
                    "HTTP 412" -> "다른 기기 변경 · 재시도 대기"
                    else -> "동기화 실패 · 다시 시도"
                }
            } finally {
                busy = false
            }
        }
    }
}
