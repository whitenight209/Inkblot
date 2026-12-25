package com.inkblot.notes

import android.app.Application
import android.app.PendingIntent
import android.content.*
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings as AndroidSettings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import com.google.gson.JsonParser
import kotlinx.coroutines.*
import java.io.File
import java.net.URL
import java.security.MessageDigest
import javax.net.ssl.HttpsURLConnection

private const val REPO = "whitenight209/Inkblot"
private const val MAX_APK = 100_000_000L
private val versionPattern = Regex("""(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)""")

internal data class AndroidRelease(val version: String, val size: Long, val digest: String) {
    val url get() = "https://github.com/$REPO/releases/download/android-v$version/Inkblot-$version-Android.apk"
}

internal fun androidUpdate(json: String, installed: String): AndroidRelease? {
    fun parts(v: String) = v.split('.').map { it.toInt() }
    val order = compareBy<String>({ parts(it)[0] }, { parts(it)[1] }, { parts(it)[2] })
    val releases = JsonParser.parseString(json).asJsonArray
    val newest = releases.map { it.asJsonObject }.filter {
        val tag = it.text("tag_name")
        tag.startsWith("android-v") && versionPattern.matches(tag.removePrefix("android-v")) &&
            !it["draft"].asBoolean && !it["prerelease"].asBoolean
    }.maxWithOrNull { a, b ->
        order.compare(a.text("tag_name").drop(9), b.text("tag_name").drop(9))
    } ?: return null
    val version = newest.text("tag_name").removePrefix("android-v")
    if (order.compare(version, installed) <= 0) return null
    val asset = newest["assets"].asJsonArray.map { it.asJsonObject }
        .single { it.text("name") == "Inkblot-$version-Android.apk" }
    val size = asset["size"].asLong
    val digest = asset.text("digest")
    require(size in 1..MAX_APK && digest.matches(Regex("sha256:[a-f0-9]{64}")))
    return AndroidRelease(version, size, digest.substringAfter(':'))
}

private fun fetch(url: String, limit: Long, output: java.io.OutputStream) {
    val connection = URL(url).openConnection() as HttpsURLConnection
    try {
        connection.connectTimeout = 12000
        connection.readTimeout = 30000
        connection.setRequestProperty("User-Agent", "Inkblot-Android")
        require(connection.responseCode == 200 && connection.url.protocol == "https")
        require(connection.contentLengthLong <= limit)
        connection.inputStream.use { stream ->
            val buf = ByteArray(32768)
            var total = 0L
            while (true) {
                val n = stream.read(buf)
                if (n < 0) break
                total += n
                require(total <= limit)
                output.write(buf, 0, n)
            }
        }
    } finally { connection.disconnect() }
}

@Suppress("DEPRECATION")
private fun PackageInfo.certificates() = if (Build.VERSION.SDK_INT >= 28)
    requireNotNull(signingInfo).apkContentsSigners.toSet() else requireNotNull(signatures).toSet()

@Suppress("DEPRECATION")
private fun download(app: Application): Pair<AndroidRelease, File>? {
    val pm = app.packageManager
    val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES
    val installed = pm.getPackageInfo(app.packageName, flags)
    val metadata = java.io.ByteArrayOutputStream()
    fetch("https://api.github.com/repos/$REPO/releases?per_page=30", 2_000_000, metadata)
    val release = androidUpdate(metadata.toString("UTF-8"), requireNotNull(installed.versionName)) ?: return null
    val file = File(app.cacheDir, "inkblot-update.apk")
    fun valid(): Boolean {
        if (file.length() != release.size) return false
        val hash = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { stream ->
            val buf = ByteArray(32768)
            while (true) {
                val n = stream.read(buf)
                if (n < 0) break
                hash.update(buf, 0, n)
            }
        }
        return hash.digest().joinToString("") { "%02x".format(it) } == release.digest
    }
    if (!valid()) {
        file.outputStream().use { fetch(release.url, release.size, it) }
        require(valid())
    }
    val apk = requireNotNull(pm.getPackageArchiveInfo(file.path, flags))
    require(apk.packageName == app.packageName && apk.versionName == release.version &&
        apk.versionCode > installed.versionCode && apk.certificates().isNotEmpty() &&
        apk.certificates() == installed.certificates())
    return release to file
}

private fun install(app: Application, file: File) {
    val installer = app.packageManager.packageInstaller
    val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
        setAppPackageName(app.packageName)
        setSize(file.length())
        if (Build.VERSION.SDK_INT >= 31) setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
    }
    val id = installer.createSession(params)
    try {
        installer.openSession(id).use { session ->
            session.openWrite("base.apk", 0, file.length()).use { dest ->
                file.inputStream().use { it.copyTo(dest) }
                session.fsync(dest)
            }
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
            val result = PendingIntent.getBroadcast(app, id, Intent(app, InstallResult::class.java), flags)
            session.commit(result.intentSender)
        }
    } catch (e: Exception) {
        installer.abandonSession(id)
        throw e
    }
}

class InstallResult : BroadcastReceiver() {
    @Suppress("DEPRECATION")
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                val confirmation = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT) ?: return
                context.startActivity(confirmation.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }
            PackageInstaller.STATUS_SUCCESS -> File(context.cacheDir, "inkblot-update.apk").delete()
            else -> android.widget.Toast.makeText(context, "업데이트가 설치되지 않았습니다.", android.widget.Toast.LENGTH_LONG).show()
        }
    }
}

class Updater(private val app: Application) : AndroidViewModel(app) {
    private val prefs = app.getSharedPreferences("updates", 0)
    var automatic by mutableStateOf(prefs.getBoolean("automatic", true))
        private set
    var status by mutableStateOf("업데이트 확인")
    var busy by mutableStateOf(false)
    var installing by mutableStateOf(false)
    internal var ready by mutableStateOf<Pair<AndroidRelease, File>?>(null)
    var pending by mutableStateOf(false)
    private var last = 0L

    fun toggle(enable: Boolean) {
        automatic = enable
        prefs.edit().putBoolean("automatic", enable).apply()
        if (enable) check(true) else { pending = false; ready = null }
    }

    fun check(manual: Boolean = false) {
        val time = System.currentTimeMillis()
        if (busy || installing || (!manual && (!automatic || time - last < 6 * 3600000))) return
        last = time
        busy = true
        status = "업데이트 확인 중…"
        viewModelScope.launch {
            try {
                ready = withContext(Dispatchers.IO) { download(app) }
                status = ready?.let { "Inkblot ${it.first.version} 설치" } ?: "최신 버전입니다"
                pending = automatic && app.packageManager.canRequestPackageInstalls()
            } catch (_: Exception) {
                status = "확인 실패 · 다시 시도"
            } finally { busy = false }
        }
    }

    fun applyUpdate(book: Notebook) {
        val file = ready?.second ?: return
        if (installing || busy || !book.ready || book.busy || book.selected != null) return
        installing = true
        pending = false
        viewModelScope.launch {
            try {
                book.saveBeforeUpdate()
                withContext(Dispatchers.IO) { install(app, file) }
                status = "설치 요청 완료"
                ready = null
            } catch (_: Exception) {
                status = "설치 실패 · 다시 확인"
                ready = null
            } finally { installing = false }
        }
    }
}

@Composable
fun UpdateBanner(book: Notebook, updater: Updater = viewModel()) {
    val context = LocalContext.current
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        if (context.packageManager.canRequestPackageInstalls()) updater.applyUpdate(book)
    }
    val candidate = updater.ready
    if (candidate != null && book.ready && book.selected == null && !book.busy && !updater.busy) {
        LaunchedEffect(candidate, updater.pending) {
            if (updater.pending && context.packageManager.canRequestPackageInstalls()) updater.applyUpdate(book)
        }
        if (!updater.installing) Row(verticalAlignment = Alignment.CenterVertically) {
            TextButton({
                if (context.packageManager.canRequestPackageInstalls()) updater.applyUpdate(book)
                else permission.launch(Intent(AndroidSettings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:${context.packageName}")))
            }) { Text("Inkblot ${candidate.first.version} 업데이트 · 설치") }
            TextButton({ updater.ready = null; updater.pending = false }) { Text("나중에") }
        }
    }
    if (updater.installing) AlertDialog(onDismissRequest = {}, confirmButton = {},
        text = { Text("메모를 저장하고 업데이트를 설치합니다.") })
}

@Composable
fun UpdateSettings(updater: Updater = viewModel()) {
    val context = LocalContext.current
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text("자동 업데이트", Modifier.weight(1f))
        Switch(updater.automatic, { updater.toggle(it) }, enabled = !updater.busy)
    }
    Text("GitHub에서 서명된 새 버전을 받습니다. 설치 권한이 필요할 수 있습니다.",
        style = MaterialTheme.typography.bodySmall)
    if (updater.automatic && !context.packageManager.canRequestPackageInstalls()) {
        TextButton({
            context.startActivity(Intent(AndroidSettings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:${context.packageName}")))
        }) { Text("이 앱의 업데이트 설치 허용") }
    }
    TextButton({ updater.check(true) }, enabled = !updater.busy) {
        Text(if (updater.ready == null) updater.status else "설정을 닫고 업데이트하세요")
    }
    HorizontalDivider()
}
