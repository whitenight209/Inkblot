package com.inkblot.notes

import android.annotation.SuppressLint
import android.content.Intent
import android.net.Uri
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Toast
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner

@Composable
internal fun LinkCard(link: WebLink, preview: Preview?, active: Boolean, modifier: Modifier,
                      select: () -> Unit, play: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val shape = RoundedCornerShape(14.dp)
    Row(modifier.padding(vertical = 4.dp).clip(shape)
        .background(colors.surfaceContainerLow)
        .border(1.dp, if (active) colors.primary else colors.outlineVariant, shape)
        .clickable(onClickLabel = "링크 옵션", onClick = select), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.fillMaxHeight().fillMaxWidth(.33f).background(colors.surfaceVariant)
            .then(if (link.video != null) Modifier.clickable(onClick = play) else Modifier), Alignment.Center) {
            when {
                preview?.image != null -> Image(preview.image.asImageBitmap(), "미리보기 이미지",
                    Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                preview?.icon != null -> Image(preview.icon.asImageBitmap(), null, Modifier.size(30.dp))
                link.video == null -> Icon(Icons.Outlined.Language, null, tint = colors.onSurfaceVariant)
            }
            if (link.video != null) Box(Modifier.size(44.dp, 30.dp).background(Color(0xffe60012), RoundedCornerShape(8.dp)),
                Alignment.Center) { Icon(Icons.Outlined.PlayArrow, "동영상 재생", tint = Color.White) }
        }
        Column(Modifier.weight(1f).padding(horizontal = 12.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(preview?.title ?: link.fallback, style = MaterialTheme.typography.titleSmall, maxLines = 2,
                overflow = TextOverflow.Ellipsis)
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (preview?.icon != null && preview.image != null) {
                    Image(preview.icon.asImageBitmap(), null, Modifier.size(14.dp))
                    Spacer(Modifier.width(5.dp))
                }
                Text(link.domain, color = colors.onSurfaceVariant, style = MaterialTheme.typography.bodySmall,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

@Composable
internal fun LinkControls(link: WebLink, locked: Boolean, loading: Boolean, onMode: (LinkMode) -> Unit,
                          remove: () -> Unit, refresh: () -> Unit, play: () -> Unit, close: () -> Unit) {
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    Surface(tonalElevation = 3.dp) {
        Column {
            Row(Modifier.fillMaxWidth().padding(start = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                if (!locked) {
                    LinkMode.entries.forEach { mode ->
                        FilterChip(link.mode == mode, { onMode(mode) }, { Text(mode.label) },
                            Modifier.padding(end = 5.dp), enabled = !link.table || mode != LinkMode.CARD)
                    }
                } else Text(link.domain, Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (!locked) Spacer(Modifier.weight(1f))
                IconButton(close) { Icon(Icons.Outlined.Close, "링크 옵션 닫기") }
            }
            Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.SpaceEvenly) {
                if (link.video != null) IconButton(play) { Icon(Icons.Outlined.PlayCircle, "YouTube 재생") }
                IconButton({
                    runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(link.href))) }
                        .onFailure { Toast.makeText(context, "링크를 열 수 없습니다.", Toast.LENGTH_SHORT).show() }
                }) { Icon(Icons.Outlined.OpenInNew, "외부에서 열기") }
                IconButton({ clipboard.setText(AnnotatedString(link.href)) }) { Icon(Icons.Outlined.ContentCopy, "링크 복사") }
                if (link.mode != LinkMode.URL) IconButton(refresh, enabled = !loading) {
                    if (loading) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                    else Icon(Icons.Outlined.Refresh, "미리보기 새로고침")
                }
                if (!locked) IconButton(remove) {
                    Icon(Icons.Outlined.DeleteOutline, "링크 삭제", tint = MaterialTheme.colorScheme.error)
                }
            }
        }
    }
}

@SuppressLint("SetJavaScriptEnabled")
@Composable
internal fun LinkPlayer(link: WebLink, close: () -> Unit) {
    val video = link.video ?: return
    Dialog(close, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        val context = LocalContext.current
        val lifecycle = LocalLifecycleOwner.current.lifecycle
        val player = remember(video) {
            WebView(context).apply {
                settings.allowFileAccess = false
                settings.allowContentAccess = false
                settings.javaScriptEnabled = true
                settings.domStorageEnabled = true
                settings.mediaPlaybackRequiresUserGesture = false
                webViewClient = object : WebViewClient() {
                    override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                        if (!request.isForMainFrame) return false
                        if (request.hasGesture() && webUri(request.url.toString()) != null) {
                            runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, request.url)) }
                        }
                        return true
                    }
                }
                loadUrl(video.embed, mapOf("Referer" to "https://" + context.packageName + "/"))
            }
        }
        DisposableEffect(player, lifecycle) {
            val observer = LifecycleEventObserver { _, event ->
                if (event == Lifecycle.Event.ON_PAUSE) {
                    player.evaluateJavascript("document.querySelector('video')?.pause()", null)
                    player.onPause()
                } else if (event == Lifecycle.Event.ON_RESUME) player.onResume()
            }
            lifecycle.addObserver(observer)
            onDispose {
                lifecycle.removeObserver(observer)
                player.stopLoading()
                player.destroy()
            }
        }
        Surface(Modifier.padding(12.dp).widthIn(max = 600.dp), shape = RoundedCornerShape(18.dp)) {
            Column {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("YouTube", Modifier.weight(1f).padding(start = 16.dp), style = MaterialTheme.typography.titleMedium)
                    IconButton({ runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(link.href))) } }) {
                        Icon(Icons.Outlined.OpenInNew, "YouTube에서 열기")
                    }
                    IconButton(close) { Icon(Icons.Outlined.Close, "재생 닫기") }
                }
                AndroidView({ player }, Modifier.fillMaxWidth().heightIn(min = 200.dp).aspectRatio(16f / 9f))
            }
        }
    }
}
